#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "driver/uart.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "ld2451.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "nvs_flash.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

void ble_store_config_init(void);

static const char *TAG = "StreetRadar";

#define DEVICE_NAME "StreetRadar"
#define RADAR_UART_PORT UART_NUM_2
#define RADAR_TX_GPIO CONFIG_STREETRADAR_RADAR_TX_PIN
#define RADAR_RX_GPIO CONFIG_STREETRADAR_RADAR_RX_PIN
#define RADAR_RX_BUFFER_SIZE 1024
#define BLE_MAX_PAYLOAD 256
#define BLE_PREFERRED_MTU 256
#define MAX_CONNECTIONS 2

/* Canonical UUID: 12345678-9abc-def0-3412-7856f0debc9a. */
static const ble_uuid128_t SERVICE_UUID =
    BLE_UUID128_INIT(0x9a, 0xbc, 0xde, 0xf0, 0x56, 0x78, 0x12, 0x34,
                     0xf0, 0xde, 0xbc, 0x9a, 0x78, 0x56, 0x34, 0x12);

/* Canonical UUID: abcdef01-2345-6789-cdab-01ef89674523. */
static const ble_uuid128_t CHARACTERISTIC_UUID =
    BLE_UUID128_INIT(0x23, 0x45, 0x67, 0x89, 0xef, 0x01, 0xab, 0xcd,
                     0x89, 0x67, 0x45, 0x23, 0x01, 0xef, 0xcd, 0xab);

typedef struct {
    uint16_t handle;
    uint16_t mtu;
    bool subscribed;
} radar_connection_t;

static SemaphoreHandle_t snapshot_mutex;
static ld2451_snapshot_t latest_snapshot;

/* Only the NimBLE host task reads or changes connection state. */
static radar_connection_t connections[MAX_CONNECTIONS];
static size_t connection_count;
static uint16_t radar_value_handle;
static uint8_t own_address_type;

/* The producer mutex protects the most recent JSON before host-task delivery. */
static SemaphoreHandle_t json_mutex;
static char latest_json[BLE_MAX_PAYLOAD];
static size_t latest_json_length;
static struct ble_npl_event notify_event;

static int gap_event_callback(struct ble_gap_event *event, void *arg);
static void start_advertising(void);

static radar_connection_t *find_connection(uint16_t handle)
{
    for (size_t i = 0; i < connection_count; ++i) {
        if (connections[i].handle == handle) {
            return &connections[i];
        }
    }
    return NULL;
}

static void remove_connection(uint16_t handle)
{
    for (size_t i = 0; i < connection_count; ++i) {
        if (connections[i].handle == handle) {
            connections[i] = connections[connection_count - 1];
            --connection_count;
            return;
        }
    }
}

static bool update_latest_json(void)
{
    ld2451_snapshot_t snapshot;
    xSemaphoreTake(snapshot_mutex, portMAX_DELAY);
    snapshot = latest_snapshot;
    xSemaphoreGive(snapshot_mutex);

    char json[BLE_MAX_PAYLOAD];
    int length = ld2451_format_json(&snapshot, json, sizeof(json));
    if (length < 0) {
        ESP_LOGW(TAG, "snapshot JSON exceeds %d-byte BLE buffer", BLE_MAX_PAYLOAD);
        return false;
    }

    xSemaphoreTake(json_mutex, portMAX_DELAY);
    memcpy(latest_json, json, (size_t)length + 1);
    latest_json_length = (size_t)length;
    xSemaphoreGive(json_mutex);
    return true;
}

static void notify_event_callback(struct ble_npl_event *event)
{
    (void)event;
    char json[BLE_MAX_PAYLOAD];
    size_t length;

    xSemaphoreTake(json_mutex, portMAX_DELAY);
    length = latest_json_length;
    memcpy(json, latest_json, length);
    xSemaphoreGive(json_mutex);

    for (size_t i = 0; i < connection_count; ++i) {
        radar_connection_t *connection = &connections[i];
        if (!connection->subscribed || radar_value_handle == 0) {
            continue;
        }
        uint16_t max_payload = connection->mtu > 3 ? connection->mtu - 3 : 20;
        if (length > max_payload) {
            ESP_LOGW(TAG, "notify skipped: len=%u max_pdu=%u (wait for MTU)",
                     (unsigned)length, max_payload);
            continue;
        }

        struct os_mbuf *value = ble_hs_mbuf_from_flat(json, (uint16_t)length);
        if (value == NULL) {
            ESP_LOGW(TAG, "could not allocate notification buffer");
            continue;
        }
        int rc = ble_gatts_notify_custom(connection->handle,
                                         radar_value_handle,
                                         value);
        if (rc != 0) {
            ESP_LOGW(TAG, "notify failed: conn=%u rc=%d", connection->handle, rc);
        }
    }
}

static int radar_characteristic_access(uint16_t connection_handle,
                                       uint16_t attribute_handle,
                                       struct ble_gatt_access_ctxt *context,
                                       void *arg)
{
    (void)connection_handle;
    (void)attribute_handle;
    (void)arg;
    if (context->op != BLE_GATT_ACCESS_OP_READ_CHR) {
        return BLE_ATT_ERR_UNLIKELY;
    }

    char json[BLE_MAX_PAYLOAD];
    size_t length;
    xSemaphoreTake(json_mutex, portMAX_DELAY);
    length = latest_json_length;
    memcpy(json, latest_json, length);
    xSemaphoreGive(json_mutex);

    return os_mbuf_append(context->om, json, (uint16_t)length) == 0
               ? 0
               : BLE_ATT_ERR_INSUFFICIENT_RES;
}

static const struct ble_gatt_chr_def radar_characteristics[] = {
    {
        .uuid = &CHARACTERISTIC_UUID.u,
        .access_cb = radar_characteristic_access,
        .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
        .val_handle = &radar_value_handle,
    },
    {0},
};

static const struct ble_gatt_svc_def radar_services[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &SERVICE_UUID.u,
        .characteristics = (struct ble_gatt_chr_def *)radar_characteristics,
    },
    {0},
};

static void start_advertising(void)
{
    if (connection_count >= MAX_CONNECTIONS) {
        return;
    }

    struct ble_hs_adv_fields fields = {0};
    fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    fields.uuids128 = (ble_uuid128_t *)&SERVICE_UUID;
    fields.num_uuids128 = 1;
    fields.uuids128_is_complete = 1;
    int rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "advertising fields failed: rc=%d", rc);
        return;
    }

    struct ble_hs_adv_fields scan_response = {0};
    scan_response.name = (uint8_t *)DEVICE_NAME;
    scan_response.name_len = strlen(DEVICE_NAME);
    scan_response.name_is_complete = 1;
    rc = ble_gap_adv_rsp_set_fields(&scan_response);
    if (rc != 0) {
        ESP_LOGE(TAG, "scan-response fields failed: rc=%d", rc);
        return;
    }

    struct ble_gap_adv_params parameters = {0};
    parameters.conn_mode = BLE_GAP_CONN_MODE_UND;
    parameters.disc_mode = BLE_GAP_DISC_MODE_GEN;
    rc = ble_gap_adv_start(own_address_type, NULL, BLE_HS_FOREVER,
                           &parameters, gap_event_callback, NULL);
    if (rc != 0 && rc != BLE_HS_EALREADY) {
        ESP_LOGE(TAG, "advertising start failed: rc=%d", rc);
    } else if (rc == 0) {
        ESP_LOGI(TAG, "BLE advertising as %s", DEVICE_NAME);
    }
}

static int gap_event_callback(struct ble_gap_event *event, void *arg)
{
    (void)arg;
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        if (event->connect.status != 0) {
            ESP_LOGW(TAG, "BLE connect failed: status=%d", event->connect.status);
            start_advertising();
            return 0;
        }
        if (connection_count >= MAX_CONNECTIONS) {
            ESP_LOGW(TAG, "rejecting BLE connection: connection table full");
            ble_gap_terminate(event->connect.conn_handle, BLE_ERR_REM_USER_CONN_TERM);
            return 0;
        }
        connections[connection_count++] = (radar_connection_t){
            .handle = event->connect.conn_handle,
            .mtu = 23,
            .subscribed = false,
        };
        ESP_LOGI(TAG, "BLE connect: conn=%u", event->connect.conn_handle);
        ble_gattc_exchange_mtu(event->connect.conn_handle, NULL, NULL);
        start_advertising();
        return 0;

    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "BLE disconnect: conn=%u reason=%d",
                 event->disconnect.conn.conn_handle,
                 event->disconnect.reason);
        remove_connection(event->disconnect.conn.conn_handle);
        start_advertising();
        return 0;

    case BLE_GAP_EVENT_ADV_COMPLETE:
        start_advertising();
        return 0;

    case BLE_GAP_EVENT_SUBSCRIBE: {
        radar_connection_t *connection =
            find_connection(event->subscribe.conn_handle);
        if (connection != NULL &&
            event->subscribe.attr_handle == radar_value_handle) {
            connection->subscribed = event->subscribe.cur_notify != 0;
            ESP_LOGI(TAG, "CCCD subscribe=%d conn=%u",
                     connection->subscribed, connection->handle);
        }
        return 0;
    }

    case BLE_GAP_EVENT_MTU: {
        radar_connection_t *connection = find_connection(event->mtu.conn_handle);
        if (connection != NULL) {
            connection->mtu = event->mtu.value;
            ESP_LOGI(TAG, "MTU update: conn=%u mtu=%u",
                     connection->handle, connection->mtu);
        }
        return 0;
    }

    case BLE_GAP_EVENT_REPEAT_PAIRING: {
        struct ble_gap_conn_desc description;
        int rc = ble_gap_conn_find(event->repeat_pairing.conn_handle, &description);
        if (rc == 0) {
            ble_store_util_delete_peer(&description.peer_id_addr);
        }
        return BLE_GAP_REPEAT_PAIRING_RETRY;
    }

    default:
        return 0;
    }
}

static void ble_on_sync(void)
{
    ble_att_set_preferred_mtu(BLE_PREFERRED_MTU);
    int rc = ble_hs_util_ensure_addr(0);
    if (rc == 0) {
        rc = ble_hs_id_infer_auto(0, &own_address_type);
    }
    if (rc != 0) {
        ESP_LOGE(TAG, "BLE address setup failed: rc=%d", rc);
        return;
    }
    ESP_LOGI(TAG, "NimBLE synced");
    start_advertising();
}

static void ble_on_reset(int reason)
{
    ESP_LOGW(TAG, "NimBLE host reset: reason=%d", reason);
}

static void nimble_host_task(void *arg)
{
    (void)arg;
    nimble_port_run();
    nimble_port_freertos_deinit();
}

static void send_radar_command(const uint8_t *command, size_t length)
{
    int written = uart_write_bytes(RADAR_UART_PORT, command, length);
    if (written != (int)length) {
        ESP_LOGW(TAG, "short UART command write: wrote=%d expected=%u",
                 written, (unsigned)length);
    }
    vTaskDelay(pdMS_TO_TICKS(120));
}

static void configure_radar(void)
{
    ESP_LOGI(TAG, "Configuring HLK-LD2451 (max 100 m, both dirs, min 5 km/h)");
    send_radar_command(LD2451_CMD_ENABLE_CONFIG,
                       LD2451_CMD_ENABLE_CONFIG_LEN);
    send_radar_command(LD2451_CMD_SET_DETECTION,
                       LD2451_CMD_SET_DETECTION_LEN);
    send_radar_command(LD2451_CMD_SET_SENSITIVITY,
                       LD2451_CMD_SET_SENSITIVITY_LEN);
    send_radar_command(LD2451_CMD_END_CONFIG,
                       LD2451_CMD_END_CONFIG_LEN);

    uint8_t drain[64];
    (void)uart_read_bytes(RADAR_UART_PORT, drain, sizeof(drain),
                          pdMS_TO_TICKS(50));
    ESP_LOGI(TAG, "LD2451 config session complete");
}

static void radar_uart_init(void)
{
    uart_config_t config = {
        .baud_rate = LD2451_BAUD_RATE,
        .data_bits = UART_DATA_8_BITS,
        .parity = UART_PARITY_DISABLE,
        .stop_bits = UART_STOP_BITS_1,
        .flow_ctrl = UART_HW_FLOWCTRL_DISABLE,
        .source_clk = UART_SCLK_DEFAULT,
    };
    ESP_ERROR_CHECK(uart_driver_install(RADAR_UART_PORT,
                                        RADAR_RX_BUFFER_SIZE,
                                        0, 0, NULL, 0));
    ESP_ERROR_CHECK(uart_param_config(RADAR_UART_PORT, &config));
    ESP_ERROR_CHECK(uart_set_pin(RADAR_UART_PORT,
                                 RADAR_TX_GPIO,
                                 RADAR_RX_GPIO,
                                 UART_PIN_NO_CHANGE,
                                 UART_PIN_NO_CHANGE));
    ESP_ERROR_CHECK(uart_flush_input(RADAR_UART_PORT));
    ESP_LOGI(TAG, "Radar UART2 ready: baud=%d tx=%d rx=%d",
             LD2451_BAUD_RATE, RADAR_TX_GPIO, RADAR_RX_GPIO);
}

static void radar_uart_task(void *arg)
{
    (void)arg;
    ld2451_parser_t parser;
    ld2451_parser_init(&parser);
    uint8_t chunk[128];
    uint32_t frames = 0;
    uint32_t idle_timeouts = 0;

    while (true) {
        int count = uart_read_bytes(RADAR_UART_PORT, chunk, sizeof(chunk),
                                    pdMS_TO_TICKS(100));
        if (count < 0) {
            ESP_LOGW(TAG, "UART read error: %d", count);
            vTaskDelay(pdMS_TO_TICKS(20));
            continue;
        }
        if (count == 0) {
            ++idle_timeouts;
            if (frames == 0 && idle_timeouts >= 300) {
                ESP_LOGW(TAG,
                         "No LD2451 UART data yet — check GPIO%d->RX, "
                         "GPIO%d<-TX, 5V, GND",
                         RADAR_TX_GPIO, RADAR_RX_GPIO);
                idle_timeouts = 0;
            }
            continue;
        }

        idle_timeouts = 0;
        ld2451_snapshot_t snapshots[LD2451_MAX_SNAPSHOTS_PER_PUSH];
        size_t snapshot_count = ld2451_parser_push(
            &parser, chunk, (size_t)count, snapshots,
            LD2451_MAX_SNAPSHOTS_PER_PUSH);
        for (size_t i = 0; i < snapshot_count; ++i) {
            ++frames;
            if (frames % 50 == 1) {
                ESP_LOGI(TAG, "LD2451 frame #%lu: alarm=%d n=%u",
                         (unsigned long)frames,
                         snapshots[i].alarm,
                         (unsigned)snapshots[i].target_count);
            }
            xSemaphoreTake(snapshot_mutex, portMAX_DELAY);
            latest_snapshot = snapshots[i];
            xSemaphoreGive(snapshot_mutex);
        }
    }
}

static void radar_ble_task(void *arg)
{
    (void)arg;
    while (true) {
        if (update_latest_json()) {
            ble_npl_eventq_put(nimble_port_get_dflt_eventq(), &notify_event);
        }
        vTaskDelay(pdMS_TO_TICKS(100));
    }
}

static int radar_gatt_init(void)
{
#if CONFIG_BT_NIMBLE_GAP_SERVICE
    ble_svc_gap_init();
#endif
    ble_svc_gatt_init();
    int rc = ble_gatts_count_cfg(radar_services);
    return rc == 0 ? ble_gatts_add_svcs(radar_services) : rc;
}

void app_main(void)
{
    ESP_LOGI(TAG, "StreetRadar LD2451 (ESP32-WROOM) starting");
    snapshot_mutex = xSemaphoreCreateMutex();
    json_mutex = xSemaphoreCreateMutex();
    assert(snapshot_mutex != NULL);
    assert(json_mutex != NULL);
    update_latest_json();

    esp_err_t error = nvs_flash_init();
    if (error == ESP_ERR_NVS_NO_FREE_PAGES ||
        error == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        error = nvs_flash_init();
    }
    ESP_ERROR_CHECK(error);

    radar_uart_init();
    configure_radar();
    BaseType_t created = xTaskCreate(radar_uart_task, "radar-uart", 8192,
                                     NULL, 5, NULL);
    assert(created == pdPASS);

    ESP_ERROR_CHECK(nimble_port_init());
    ble_npl_event_init(&notify_event, notify_event_callback, NULL);
    ble_hs_cfg.sync_cb = ble_on_sync;
    ble_hs_cfg.reset_cb = ble_on_reset;
    ble_hs_cfg.store_status_cb = ble_store_util_status_rr;

    int rc = radar_gatt_init();
    if (rc != 0) {
        ESP_LOGE(TAG, "GATT init failed: rc=%d", rc);
        return;
    }
    rc = ble_svc_gap_device_name_set(DEVICE_NAME);
    if (rc != 0) {
        ESP_LOGE(TAG, "BLE device name failed: rc=%d", rc);
        return;
    }
    ble_store_config_init();
    nimble_port_freertos_init(nimble_host_task);

    created = xTaskCreate(radar_ble_task, "radar-ble", 3072,
                          NULL, 4, NULL);
    assert(created == pdPASS);
    ESP_LOGI(TAG, "Ready: LD2451 UART2 GPIO%d/%d, BLE %s",
             RADAR_TX_GPIO, RADAR_RX_GPIO, DEVICE_NAME);
}
