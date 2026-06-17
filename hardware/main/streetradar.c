#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "driver/uart.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nvs_flash.h"

// NimBLE
#include "host/ble_hs.h"
#include "host/ble_uuid.h"
#include "host/util/util.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

#include "xiao_esp32s3_camera_pins.h"

void ble_store_config_init(void);

static const char *TAG = "StreetRadar";

// ============================================================================
// Sensor selection (choose via idf.py menuconfig -> StreetRadar Configuration)
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2410C
  #define SENSOR_NAME         "HLK-LD2410C"
  #define SENSOR_BAUD         256000
  #define SENSOR_GATE_COUNT   5
  #define SENSOR_GATE_WIDTH_M "0.75"
#elif CONFIG_STREETRADAR_SENSOR_LD2420
  #define SENSOR_NAME         "HLK-LD2420"
  #define SENSOR_BAUD         115200
  #define SENSOR_GATE_COUNT   8
  #define SENSOR_GATE_WIDTH_M "0.70"
#else
  #error "No radar sensor selected. Run idf.py menuconfig -> StreetRadar Configuration."
#endif

// ============================================================================
// Radar UART
// ============================================================================
#define RADAR_UART_PORT  UART_NUM_1
#define RADAR_TXD        CONFIG_STREETRADAR_RADAR_TX_PIN
#define RADAR_RXD        CONFIG_STREETRADAR_RADAR_RX_PIN
#define RADAR_RX_BUF     512

// ============================================================================
// BLE config
// ============================================================================
#define BLE_DEVICE_NAME      "StreetRadar"
#define BLE_MAX_PAYLOAD      256

static const ble_uuid128_t g_svc_uuid =
    BLE_UUID128_INIT(0x9a,0xbc,0xde,0xf0, 0x56,0x78, 0x12,0x34,
                     0xf0,0xde,0xbc,0x9a, 0x78,0x56,0x34,0x12);

static const ble_uuid128_t g_char_uuid =
    BLE_UUID128_INIT(0x23,0x45,0x67,0x89, 0xef,0x01, 0xab,0xcd,
                     0x89,0x67,0x45,0x23, 0x01,0xef,0xcd,0xab);

// ============================================================================
// LD2410C frame constants
// ============================================================================

static const uint8_t LD2410_DATA_HDR[4] = {0xF4, 0xF3, 0xF2, 0xF1};
static const uint8_t LD2410_DATA_TLR[4] = {0xF8, 0xF7, 0xF6, 0xF5};

static const uint8_t LD2410_CMD_ENTER_CONF[] = {
    0xFD,0xFC,0xFB,0xFA, 0x04,0x00, 0xFF,0x00,0x01,0x00, 0x04,0x03,0x02,0x01};
static const uint8_t LD2410_CMD_EXIT_CONF[] = {
    0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0xFE,0x00,                0x04,0x03,0x02,0x01};
static const uint8_t LD2410_CMD_DISABLE_ENG[] = {
    0xFD,0xFC,0xFB,0xFA, 0x04,0x00, 0x62,0x00, 0x00,0x00,       0x04,0x03,0x02,0x01};

#define LD2410_BAS_LEN   23
#define LD2410_BAS_TAIL  19


typedef struct {
    uint8_t state;
    uint16_t moving_dist_cm;
    uint8_t moving_energy;
    uint16_t static_dist_cm;
    uint8_t static_energy;
    uint8_t moving_gates[SENSOR_GATE_COUNT];
    uint8_t static_gates[SENSOR_GATE_COUNT];
    int64_t updated_us;
} radar_snapshot_t;

static uint16_t g_conn_handle = BLE_HS_CONN_HANDLE_NONE;
static uint16_t g_radar_val_handle = 0;
static uint16_t g_att_mtu = 23;
static bool g_notify_subscribed = false;
static radar_snapshot_t g_radar = {0};
static uint8_t g_own_addr_type;

static int gap_event_cb(struct ble_gap_event *event, void *arg);
static void ble_advertise(void);
static void ble_notify_radar(const char *json, size_t len);
static int radar_format_json(char *buf, size_t buf_len);


// ============================================================================
// GATT access callback
// ============================================================================
static int radar_char_access(uint16_t conn_handle, uint16_t attr_handle,
                             struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    if (ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR) {
        char buf[BLE_MAX_PAYLOAD];
        int n = snprintf(buf, sizeof(buf),
                         "{\"t\":\"r\",\"state\":%u,\"md\":%u,\"sd\":%u}",
                         g_radar.state, g_radar.moving_dist_cm,
                         g_radar.static_dist_cm);
        int rc = os_mbuf_append(ctxt->om, buf, n);
        return rc == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
    }
    return BLE_ATT_ERR_UNLIKELY;
}

// ============================================================================
// GATT service definition
// ============================================================================
static const struct ble_gatt_chr_def g_radar_chrs[] = {
    {
        .uuid = &g_char_uuid.u,
        .access_cb = radar_char_access,
        .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
        .val_handle = &g_radar_val_handle,
    },
    { 0 }
};

static const struct ble_gatt_svc_def g_radar_svcs[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &g_svc_uuid.u,
        .characteristics = (struct ble_gatt_chr_def *)g_radar_chrs,
    },
    { 0 }
};

// ============================================================================
// GATT registration callback
// ============================================================================
static void gatt_register_cb(struct ble_gatt_register_ctxt *ctxt, void *arg)
{
    switch (ctxt->op) {
    case BLE_GATT_REGISTER_OP_SVC:
        ESP_LOGI(TAG, "GATT service registered, handle=%d",
                 ctxt->svc.handle);
        break;
    case BLE_GATT_REGISTER_OP_CHR:
        ESP_LOGI(TAG, "GATT char registered, def_handle=%d val_handle=%d",
                 ctxt->chr.def_handle, ctxt->chr.val_handle);
        break;
    default:
        break;
    }
}

// ============================================================================
// GAP event handler
// ============================================================================
static int gap_event_cb(struct ble_gap_event *event, void *arg)
{
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        ESP_LOGI(TAG, "BLE connect %s; status=%d",
                 event->connect.status == 0 ? "ok" : "fail",
                 event->connect.status);
        if (event->connect.status == 0) {
            g_conn_handle = event->connect.conn_handle;
        }
        return 0;

    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "BLE disconnect; reason=%d", event->disconnect.reason);
        g_conn_handle = BLE_HS_CONN_HANDLE_NONE;
        g_notify_subscribed = false;
        g_att_mtu = 23;
        ble_advertise();
        return 0;

    case BLE_GAP_EVENT_ADV_COMPLETE:
        ESP_LOGI(TAG, "BLE adv complete");
        ble_advertise();
        return 0;

    case BLE_GAP_EVENT_SUBSCRIBE:
        ESP_LOGI(TAG, "CCCD subscribe; cur_notify=%d attr_handle=%d radar_handle=%d",
                 event->subscribe.cur_notify, event->subscribe.attr_handle,
                 g_radar_val_handle);
        if (event->subscribe.attr_handle == g_radar_val_handle) {
            g_notify_subscribed = (event->subscribe.cur_notify != 0);
            if (g_notify_subscribed) {
                char buf[BLE_MAX_PAYLOAD];
                int n = radar_format_json(buf, sizeof(buf));
                ble_notify_radar(buf, (size_t)n);
            }
        }
        return 0;

    case BLE_GAP_EVENT_MTU:
        g_att_mtu = event->mtu.value;
        ESP_LOGI(TAG, "MTU update; mtu=%d", g_att_mtu);
        return 0;

    case BLE_GAP_EVENT_ENC_CHANGE:
        ESP_LOGI(TAG, "Encryption change; status=%d", event->enc_change.status);
        return 0;

    case BLE_GAP_EVENT_REPEAT_PAIRING:
        {
            struct ble_gap_conn_desc desc;
            int rc = ble_gap_conn_find(event->repeat_pairing.conn_handle, &desc);
            assert(rc == 0);
            ble_store_util_delete_peer(&desc.peer_id_addr);
        }
        return BLE_GAP_REPEAT_PAIRING_RETRY;

    default:
        return 0;
    }
}

// ============================================================================
// BLE send radar notification
// ============================================================================
static int radar_format_json(char *buf, size_t buf_len)
{
    return snprintf(
        buf, buf_len,
        "{\"t\":\"r\",\"gn\":%d,"
        "\"mg\":[%u,%u,%u,%u,%u],"
        "\"sg\":[%u,%u,%u,%u,%u],"
        "\"state\":%u,\"md\":%u,\"me\":%u,\"sd\":%u,\"se\":%u}",
        SENSOR_GATE_COUNT,
        g_radar.moving_gates[0], g_radar.moving_gates[1],
        g_radar.moving_gates[2], g_radar.moving_gates[3],
        g_radar.moving_gates[4],
        g_radar.static_gates[0], g_radar.static_gates[1],
        g_radar.static_gates[2], g_radar.static_gates[3],
        g_radar.static_gates[4],
        g_radar.state, g_radar.moving_dist_cm, g_radar.moving_energy,
        g_radar.static_dist_cm, g_radar.static_energy);
}

static void ble_notify_radar(const char *json, size_t len)
{
    if (g_conn_handle == BLE_HS_CONN_HANDLE_NONE ||
        !g_notify_subscribed ||
        g_radar_val_handle == 0 ||
        len == 0) {
        return;
    }
    const uint16_t max_pdu = (g_att_mtu > 3) ? (g_att_mtu - 3) : 20;
    if (len > max_pdu) {
        ESP_LOGW(TAG, "notify skipped: len=%u max_pdu=%u mtu=%u",
                 (unsigned)len, max_pdu, g_att_mtu);
        return;
    }
    struct os_mbuf *om = ble_hs_mbuf_from_flat((const uint8_t *)json, (uint16_t)len);
    if (om == NULL) return;
    int rc = ble_gatts_notify_custom(g_conn_handle, g_radar_val_handle, om);
    if (rc != 0) {
        ESP_LOGW(TAG, "notify failed: rc=%d len=%u", rc, (unsigned)len);
    }
}

// Push latest snapshot periodically so the app gets data even between UART frames.
static void radar_ble_task(void *arg)
{
    char json[BLE_MAX_PAYLOAD];

    while (1) {
        vTaskDelay(pdMS_TO_TICKS(500));
        if (!g_notify_subscribed || g_conn_handle == BLE_HS_CONN_HANDLE_NONE) {
            continue;
        }

        int n = radar_format_json(json, sizeof(json));
        ble_notify_radar(json, (size_t)n);
    }
}

// ============================================================================
// BLE advertise
// ============================================================================
static void ble_advertise(void)
{
    struct ble_gap_adv_params adv_params;
    struct ble_hs_adv_fields fields;
    struct ble_hs_adv_fields rsp_fields;
    int rc;

    // Advertising packet: flags + 128-bit service UUID (21 bytes; must fit in 31)
    memset(&fields, 0, sizeof(fields));
    fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    fields.uuids128 = (ble_uuid128_t *)&g_svc_uuid;
    fields.num_uuids128 = 1;
    fields.uuids128_is_complete = 1;
    rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv set fields failed: %d", rc);
        return;
    }

    // Scan response: device name (+ tx power)
    memset(&rsp_fields, 0, sizeof(rsp_fields));
    rsp_fields.name = (uint8_t *)BLE_DEVICE_NAME;
    rsp_fields.name_len = strlen(BLE_DEVICE_NAME);
    rsp_fields.name_is_complete = 1;
    rsp_fields.tx_pwr_lvl_is_present = 1;
    rsp_fields.tx_pwr_lvl = BLE_HS_ADV_TX_PWR_LVL_AUTO;
    rc = ble_gap_adv_rsp_set_fields(&rsp_fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv rsp set fields failed: %d", rc);
        return;
    }

    memset(&adv_params, 0, sizeof(adv_params));
    adv_params.conn_mode = BLE_GAP_CONN_MODE_UND;
    adv_params.disc_mode = BLE_GAP_DISC_MODE_GEN;
    rc = ble_gap_adv_start(g_own_addr_type, NULL, BLE_HS_FOREVER,
                           &adv_params, gap_event_cb, NULL);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv start failed: %d", rc);
    } else {
        ESP_LOGI(TAG, "BLE advertising started");
    }
}

// ============================================================================
// GATT server init (must run before the NimBLE host task starts)
// ============================================================================
static int radar_gatt_init(void)
{
    int rc;

#if CONFIG_BT_NIMBLE_GAP_SERVICE
    ble_svc_gap_init();
#endif
    ble_svc_gatt_init();

    rc = ble_gatts_count_cfg(g_radar_svcs);
    if (rc != 0) {
        return rc;
    }

    rc = ble_gatts_add_svcs(g_radar_svcs);
    if (rc != 0) {
        return rc;
    }

    return 0;
}

// ============================================================================
// NimBLE host callbacks
// ============================================================================
static void ble_on_sync(void)
{
    int rc;

    rc = ble_hs_util_ensure_addr(0);
    if (rc != 0) {
        ESP_LOGE(TAG, "ble_hs_util_ensure_addr failed: %d", rc);
        return;
    }

    rc = ble_hs_id_infer_auto(0, &g_own_addr_type);
    if (rc != 0) {
        ESP_LOGE(TAG, "ble_hs_id_infer_auto failed: %d", rc);
        return;
    }

    ESP_LOGI(TAG, "NimBLE synced, starting advertising");
    ble_advertise();
}

static void ble_on_reset(int reason)
{
    ESP_LOGW(TAG, "NimBLE host reset; reason=%d", reason);
}

// ============================================================================
// NimBLE host task
// ============================================================================
static void nimble_host_task(void *param)
{
    ESP_LOGI(TAG, "NimBLE host task started");
    nimble_port_run();
    nimble_port_freertos_deinit();
}

// ============================================================================
// Sensor helper: send a UART command
// ============================================================================
static void send_cmd(const uint8_t *cmd, size_t len)
{
    uart_write_bytes(RADAR_UART_PORT, cmd, len);
    vTaskDelay(pdMS_TO_TICKS(100));
}

// ============================================================================
// UART init
// ============================================================================
static void radar_uart_init(void)
{
    uart_config_t cfg = {
        .baud_rate = SENSOR_BAUD,
        .data_bits = UART_DATA_8_BITS,
        .parity = UART_PARITY_DISABLE,
        .stop_bits = UART_STOP_BITS_1,
        .flow_ctrl = UART_HW_FLOWCTRL_DISABLE,
        .source_clk = UART_SCLK_DEFAULT,
    };

    ESP_ERROR_CHECK(uart_driver_install(RADAR_UART_PORT, RADAR_RX_BUF * 2, 0, 0, NULL, 0));
    ESP_ERROR_CHECK(uart_param_config(RADAR_UART_PORT, &cfg));
    ESP_ERROR_CHECK(uart_set_pin(
        RADAR_UART_PORT,
        RADAR_TXD,
        RADAR_RXD,
        UART_PIN_NO_CHANGE,
        UART_PIN_NO_CHANGE));
    uart_flush(RADAR_UART_PORT);
    uart_flush_input(RADAR_UART_PORT);

    ESP_LOGI(TAG, "Radar UART ready port=%d baud=%d tx=%d rx=%d sensor=%s",
             RADAR_UART_PORT, SENSOR_BAUD, RADAR_TXD, RADAR_RXD, SENSOR_NAME);
}

// ============================================================================
// LD2410C - basic mode, max sensitivity
// ============================================================================
static void sensor_init(void)
{
    // Threshold 5 = highest sensitivity (range 0-100, lower = more sensitive).
    const uint8_t thr = 5;
    uint8_t sens_cmd[] = {
        0xFD,0xFC,0xFB,0xFA,
        0x14,0x00,
        0x64,0x00,
        0xFF,0xFF,0x00,0x00,
        thr, 0x00,0x00,0x00,
        thr, 0x00,0x00,0x00,
        0x04,0x03,0x02,0x01,
    };

    ESP_LOGI(TAG, "Configuring LD2410C: basic mode, max sensitivity (thr=%u)", thr);
    send_cmd(LD2410_CMD_ENTER_CONF, sizeof(LD2410_CMD_ENTER_CONF));
    send_cmd(LD2410_CMD_DISABLE_ENG, sizeof(LD2410_CMD_DISABLE_ENG));
    send_cmd(sens_cmd, sizeof(sens_cmd));
    send_cmd(LD2410_CMD_EXIT_CONF, sizeof(LD2410_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2410C ready (basic frames only)");
}

static void radar_read_task(void *arg)
{
    uint8_t chunk[128];
    uint8_t stream[RADAR_RX_BUF];
    size_t stream_len = 0;
    char json[BLE_MAX_PAYLOAD];
    uint32_t frames = 0;
    int64_t last_frame_us = 0;
    int64_t last_rx_log_us = 0;

    while (1) {
        int len = uart_read_bytes(RADAR_UART_PORT, chunk, sizeof(chunk),
                                  pdMS_TO_TICKS(50));
        if (len > 0) {
            if (stream_len + (size_t)len > sizeof(stream)) {
                stream_len = 0;
            }
            memcpy(stream + stream_len, chunk, (size_t)len);
            stream_len += (size_t)len;
        } else {
            vTaskDelay(pdMS_TO_TICKS(10));
            continue;
        }

        size_t i = 0;
        for (; i + LD2410_BAS_LEN <= stream_len; ) {
            if (memcmp(&stream[i], LD2410_DATA_HDR, 4) != 0) {
                i++;
                continue;
            }

            const uint8_t type = stream[i + 6];
            // Basic frames: [6]=0x02, [7]=0xAA, target data at [8..14].

            if (type == 0x02 && i + LD2410_BAS_LEN <= stream_len) {
                if (memcmp(&stream[i + LD2410_BAS_TAIL], LD2410_DATA_TLR, 4) != 0) {
                    i++;
                    continue;
                }

                const uint8_t state = stream[i + 8];
                const uint16_t m_dist =
                    (uint16_t)(stream[i + 9] | (stream[i + 10] << 8));
                const uint8_t m_eng = stream[i + 11];
                const uint16_t s_dist =
                    (uint16_t)(stream[i + 12] | (stream[i + 13] << 8));
                const uint8_t s_eng = stream[i + 14];

                g_radar.state = state;
                g_radar.moving_dist_cm = m_dist;
                g_radar.moving_energy = m_eng;
                g_radar.static_dist_cm = s_dist;
                g_radar.static_energy = s_eng;
                memset(g_radar.moving_gates, 0, sizeof(g_radar.moving_gates));
                memset(g_radar.static_gates, 0, sizeof(g_radar.static_gates));
                g_radar.updated_us = esp_timer_get_time();
                last_frame_us = g_radar.updated_us;

                frames++;
                if (frames == 1 || frames % 50 == 0) {
                    ESP_LOGI(TAG, "BAS #%lu state=%u md=%u me=%u sd=%u se=%u",
                             (unsigned long)frames, state, m_dist, m_eng,
                             s_dist, s_eng);
                }

                int n = radar_format_json(json, sizeof(json));
                ble_notify_radar(json, (size_t)n);
                i += LD2410_BAS_LEN;

            } else {
                i++;
            }
        }

        if (i < stream_len) {
            memmove(stream, stream + i, stream_len - i);
            stream_len -= i;
        } else {
            stream_len = 0;
        }

        const int64_t now_us = esp_timer_get_time();
        if (frames == 0 && now_us - last_rx_log_us > 5000000) {
            last_rx_log_us = now_us;
            ESP_LOGW(TAG, "No radar UART frames yet (tx=%d rx=%d baud=%d). "
                     "Check wiring: ESP TX->sensor RX, ESP RX->sensor TX.",
                     RADAR_TXD, RADAR_RXD, SENSOR_BAUD);
        } else if (frames > 0 && now_us - last_frame_us > 3000000 &&
                   now_us - last_rx_log_us > 3000000) {
            last_rx_log_us = now_us;
            ESP_LOGW(TAG, "Radar UART went quiet after %lu frames",
                     (unsigned long)frames);
        }
    }
}


// ============================================================================
// app_main — matches the proximity_sensor_prph example structure exactly
// ============================================================================
void app_main(void)
{
    int rc;
    esp_err_t ret = nvs_flash_init();
    if (ret == ESP_ERR_NVS_NO_FREE_PAGES || ret == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        ret = nvs_flash_init();
    }
    ESP_ERROR_CHECK(ret);

    ret = nimble_port_init();
    if (ret != ESP_OK) {
        ESP_LOGE(TAG, "Failed to init nimble %d", ret);
        return;
    }

    ble_hs_cfg.sync_cb           = ble_on_sync;
    ble_hs_cfg.reset_cb          = ble_on_reset;
    ble_hs_cfg.gatts_register_cb = gatt_register_cb;
    ble_hs_cfg.store_status_cb   = ble_store_util_status_rr;

    // No bonding — GATT attrs are not encrypted; bonding caused Android flakiness.
    ble_hs_cfg.sm_bonding = 0;
    ble_hs_cfg.sm_io_cap  = BLE_HS_IO_NO_INPUT_OUTPUT;
    ble_hs_cfg.sm_mitm    = 0;
    ble_hs_cfg.sm_sc      = 1;

    rc = radar_gatt_init();
    if (rc != 0) {
        ESP_LOGE(TAG, "GATT init failed: %d", rc);
        return;
    }

    rc = ble_svc_gap_device_name_set(BLE_DEVICE_NAME);
    assert(rc == 0);

    ble_store_config_init();

    nimble_port_freertos_init(nimble_host_task);

    radar_uart_init();
    sensor_init();

    xTaskCreate(radar_read_task, "radar", 4096, NULL, 5, NULL);
    xTaskCreate(radar_ble_task, "radar_ble", 3072, NULL, 4, NULL);

    ESP_LOGI(TAG,
             "Ready board=XIAO ESP32S3 Sense sensor=%s gates=%d ble=%s",
             SENSOR_NAME, SENSOR_GATE_COUNT, BLE_DEVICE_NAME);
}
