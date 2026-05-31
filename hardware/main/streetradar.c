#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "driver/uart.h"
#include "esp_bt.h"
#include "esp_bt_main.h"
#include "esp_gap_ble_api.h"
#include "esp_gatts_api.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nvs_flash.h"

#include "xiao_esp32s3_camera_pins.h"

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
#define GATT_SVC_UUID_LEN    16
#define GATT_CHAR_UUID_LEN   16

// Service UUID:  f0debc9a-7856-3412-f0de-bc9a78563412
// UUID byte order: TimeLow(LE), TimeMid(LE), TimeHigh(LE), ClockSeq(BE), Node(BE)
static const uint8_t SR_SVC_UUID[GATT_SVC_UUID_LEN] = {
    0x9a,0xbc,0xde,0xf0, 0x56,0x78, 0x12,0x34,
    0xf0,0xde,0xbc,0x9a, 0x78,0x56,0x34,0x12};

// Characteristic UUID: 89674523-01ef-cdab-8967-452301efcdab
static const uint8_t SR_CHAR_UUID[GATT_CHAR_UUID_LEN] = {
    0x23,0x45,0x67,0x89, 0xef,0x01, 0xab,0xcd,
    0x89,0x67,0x45,0x23, 0x01,0xef,0xcd,0xab};

// ============================================================================
// LD2410C frame constants
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2410C

static const uint8_t LD2410_DATA_HDR[4] = {0xF4, 0xF3, 0xF2, 0xF1};
static const uint8_t LD2410_DATA_TLR[4] = {0xF8, 0xF7, 0xF6, 0xF5};

static const uint8_t LD2410_CMD_ENTER_CONF[] = {
    0xFD,0xFC,0xFB,0xFA, 0x04,0x00, 0xFF,0x00,0x01,0x00, 0x04,0x03,0x02,0x01};
static const uint8_t LD2410_CMD_EXIT_CONF[] = {
    0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0xFE,0x00,                0x04,0x03,0x02,0x01};
static const uint8_t LD2410_CMD_ENABLE_ENG[] = {
    0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0x62,0x00,                0x04,0x03,0x02,0x01};

#define LD2410_ENG_LEN   45
#define LD2410_ENG_TAIL  41
#define LD2410_BAS_LEN   23
#define LD2410_BAS_TAIL  19

#endif

// ============================================================================
// LD2420 frame constants
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2420

static const uint8_t LD2420_DATA_HDR[4] = {0xF4, 0xF3, 0xF2, 0xF1};
static const uint8_t LD2420_DATA_TLR[4] = {0xF8, 0xF7, 0xF6, 0xF5};

static const uint8_t LD2420_CMD_ENTER_CONF[] = {
    0xFD,0xFC,0xFB,0xFA, 0x04,0x00, 0xFF,0x00,0x01,0x00, 0x04,0x03,0x02,0x01};
static const uint8_t LD2420_CMD_EXIT_CONF[] = {
    0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0xFE,0x00,                0x04,0x03,0x02,0x01};
static const uint8_t LD2420_CMD_ENG_MODE[] = {
    0xFD,0xFC,0xFB,0xFA,
    0x08,0x00,
    0x12,0x00,
    0x00,0x00,
    0x04,0x00,0x00,0x00,
    0x04,0x03,0x02,0x01};

#define LD2420_FRAME_LEN      47
#define LD2420_TAIL_OFF       43
#define LD2420_REG_MOVE_BASE  0x0020
#define LD2420_REG_STILL_BASE 0x0030

static void ld2420_write_reg(uint16_t reg, uint16_t value);

#endif

typedef struct {
    uint8_t state;
    uint16_t moving_dist_cm;
    uint8_t moving_energy;
    uint16_t static_dist_cm;
    uint8_t static_energy;
    int64_t updated_us;
} radar_snapshot_t;

static volatile bool g_ble_connected = false;
static uint16_t g_ble_conn_id = 0;
static uint16_t g_radar_handle = 0;
static uint16_t g_radar_cccd_handle = 0;
static bool g_radar_notify_enabled = false;
static radar_snapshot_t g_radar = {0};
static esp_gatt_if_t g_gatts_if = 0;

// Forward declarations
static void ble_advertise(void);

static uint16_t g_service_handle = 0;

// ============================================================================
// BLE send radar notification
// ============================================================================
static void ble_notify_radar(const char *json, size_t len)
{
    if (!g_ble_connected || !g_radar_notify_enabled || g_radar_handle == 0) {
        return;
    }
    esp_ble_gatts_send_indicate(
        g_gatts_if, g_ble_conn_id, g_radar_handle,
        (uint16_t)len, (uint8_t *)json, false);
}

// ============================================================================
// GAP event handler
// ============================================================================
static void gap_event_handler(esp_gap_ble_cb_event_t event,
                              esp_ble_gap_cb_param_t *param)
{
    switch (event) {
    case ESP_GAP_BLE_ADV_DATA_SET_COMPLETE_EVT:
        ble_advertise();
        break;
    case ESP_GAP_BLE_ADV_START_COMPLETE_EVT:
        if (param->adv_start_cmpl.status != ESP_BT_STATUS_SUCCESS) {
            ESP_LOGE(TAG, "BLE adv start failed: %d", param->adv_start_cmpl.status);
        } else {
            ESP_LOGI(TAG, "BLE advertising started");
        }
        break;
    default:
        break;
    }
}

// ============================================================================
// GATTS event handler
// ============================================================================
static void gatts_event_handler(esp_gatts_cb_event_t event,
                                esp_gatt_if_t iface,
                                esp_ble_gatts_cb_param_t *param)
{
    switch (event) {
    case ESP_GATTS_REG_EVT:
        if (param->reg.status != ESP_GATT_OK) {
            ESP_LOGE(TAG, "GATTS reg failed: %d", param->reg.status);
            return;
        }
        g_gatts_if = iface;

        esp_ble_gap_set_device_name(BLE_DEVICE_NAME);

        static esp_ble_adv_data_t adv_data = {
            .set_scan_rsp = false,
            .include_name = true,
            .include_txpower = false,
            .appearance = 0x00,
            .manufacturer_len = 0,
            .p_manufacturer_data = NULL,
            .service_data_len = 0,
            .p_service_data = NULL,
            .service_uuid_len = GATT_SVC_UUID_LEN,
            .p_service_uuid = (uint8_t *)SR_SVC_UUID,
            .flag = (ESP_BLE_ADV_FLAG_GEN_DISC | ESP_BLE_ADV_FLAG_BREDR_NOT_SPT),
        };
        esp_ble_gap_config_adv_data(&adv_data);

        {
            esp_gatt_srvc_id_t svc_id = {
                .is_primary = true,
                .id = {.inst_id = 0},
            };
            svc_id.id.uuid.len = GATT_SVC_UUID_LEN;
            memcpy(svc_id.id.uuid.uuid.uuid128, SR_SVC_UUID, GATT_SVC_UUID_LEN);
            esp_ble_gatts_create_service(iface, &svc_id, 4);
        }
        break;

    case ESP_GATTS_CREATE_EVT:
        if (param->create.status != ESP_GATT_OK) {
            ESP_LOGE(TAG, "GATTS create svc failed: %d", param->create.status);
            return;
        }
        g_service_handle = param->create.service_handle;
        esp_ble_gatts_start_service(g_service_handle);
        {
            esp_bt_uuid_t char_uuid = {
                .len = GATT_CHAR_UUID_LEN,
            };
            memcpy(char_uuid.uuid.uuid128, SR_CHAR_UUID, GATT_CHAR_UUID_LEN);
            esp_ble_gatts_add_char(
                g_service_handle, &char_uuid,
                ESP_GATT_PERM_READ,
                ESP_GATT_CHAR_PROP_BIT_READ | ESP_GATT_CHAR_PROP_BIT_NOTIFY,
                NULL, NULL);
        }
        break;

    case ESP_GATTS_ADD_CHAR_EVT:
        if (param->add_char.status == ESP_GATT_OK) {
            g_radar_handle = param->add_char.attr_handle;
            ESP_LOGI(TAG, "Radar char handle: %d", g_radar_handle);
            esp_bt_uuid_t cccd_uuid = {
                .len = ESP_UUID_LEN_16,
                .uuid = {.uuid16 = ESP_GATT_UUID_CHAR_CLIENT_CONFIG},
            };
            esp_ble_gatts_add_char_descr(
                g_service_handle, &cccd_uuid,
                ESP_GATT_PERM_READ | ESP_GATT_PERM_WRITE,
                NULL, NULL);
        }
        break;

    case ESP_GATTS_ADD_CHAR_DESCR_EVT:
        if (param->add_char_descr.status == ESP_GATT_OK) {
            g_radar_cccd_handle = param->add_char_descr.attr_handle;
            ESP_LOGI(TAG, "CCCD handle: %d", g_radar_cccd_handle);
        }
        break;

    case ESP_GATTS_START_EVT:
        ESP_LOGI(TAG, "GATT service started");
        ble_advertise();
        break;

    case ESP_GATTS_CONNECT_EVT:
        ESP_LOGI(TAG, "BLE connected: conn_id=%d", param->connect.conn_id);
        g_ble_connected = true;
        g_ble_conn_id = param->connect.conn_id;
        break;

    case ESP_GATTS_DISCONNECT_EVT:
        ESP_LOGI(TAG, "BLE disconnected: reason=%d", param->disconnect.reason);
        g_ble_connected = false;
        g_radar_notify_enabled = false;
        g_ble_conn_id = 0;
        ble_advertise();
        break;

    case ESP_GATTS_READ_EVT:
        if (param->read.need_rsp) {
            esp_gatt_rsp_t rsp = {0};
            rsp.attr_value.handle = param->read.handle;
            rsp.attr_value.len = 0;
            esp_ble_gatts_send_response(g_gatts_if, param->read.conn_id,
                param->read.trans_id, ESP_GATT_OK, &rsp);
        }
        break;

    case ESP_GATTS_WRITE_EVT:
        if (param->write.handle == g_radar_cccd_handle &&
            param->write.len == 2) {
            uint16_t val = param->write.value[0] | (param->write.value[1] << 8);
            g_radar_notify_enabled = (val == 0x0001);
            ESP_LOGI(TAG, "Radar notify %s", g_radar_notify_enabled ? "enabled" : "disabled");
        }
        if (param->write.need_rsp) {
            esp_ble_gatts_send_response(g_gatts_if, param->write.conn_id,
                param->write.trans_id, ESP_GATT_OK, NULL);
        }
        break;

    default:
        break;
    }
}

// ============================================================================
// BLE advertise
// ============================================================================
static void ble_advertise(void)
{
    esp_ble_adv_params_t adv_params = {
        .adv_int_min = 0x20,
        .adv_int_max = 0x40,
        .adv_type = ADV_TYPE_IND,
        .own_addr_type = BLE_ADDR_TYPE_PUBLIC,
        .channel_map = ADV_CHNL_ALL,
        .adv_filter_policy = ADV_FILTER_ALLOW_SCAN_ANY_CON_ANY,
    };
    esp_ble_gap_start_advertising(&adv_params);
}

// ============================================================================
// BLE init
// ============================================================================
static void ble_init(void)
{
    ESP_LOGI(TAG, "Initializing BLE (Bluedroid)...");

    ESP_ERROR_CHECK(esp_bt_controller_mem_release(ESP_BT_MODE_CLASSIC_BT));

    esp_bt_controller_config_t bt_cfg = BT_CONTROLLER_INIT_CONFIG_DEFAULT();
    ESP_ERROR_CHECK(esp_bt_controller_init(&bt_cfg));
    ESP_ERROR_CHECK(esp_bt_controller_enable(ESP_BT_MODE_BLE));

    ESP_ERROR_CHECK(esp_bluedroid_init());
    ESP_ERROR_CHECK(esp_bluedroid_enable());

    // Disable BLE security — no pairing/bonding required
    esp_ble_auth_req_t auth_req = ESP_LE_AUTH_NO_BOND;
    esp_ble_io_cap_t iocap = ESP_IO_CAP_NONE;
    uint8_t key_size = 16;
    uint8_t init_key = ESP_BLE_ENC_KEY_MASK | ESP_BLE_ID_KEY_MASK;
    uint8_t rsp_key = ESP_BLE_ENC_KEY_MASK | ESP_BLE_ID_KEY_MASK;
    esp_ble_gap_set_security_param(ESP_BLE_SM_AUTHEN_REQ_MODE, &auth_req, sizeof(auth_req));
    esp_ble_gap_set_security_param(ESP_BLE_SM_IOCAP_MODE, &iocap, sizeof(iocap));
    esp_ble_gap_set_security_param(ESP_BLE_SM_MAX_KEY_SIZE, &key_size, sizeof(key_size));
    esp_ble_gap_set_security_param(ESP_BLE_SM_SET_INIT_KEY, &init_key, sizeof(init_key));
    esp_ble_gap_set_security_param(ESP_BLE_SM_SET_RSP_KEY, &rsp_key, sizeof(rsp_key));

    ESP_ERROR_CHECK(esp_ble_gap_register_callback(gap_event_handler));
    ESP_ERROR_CHECK(esp_ble_gatts_register_callback(gatts_event_handler));
    ESP_ERROR_CHECK(esp_ble_gatts_app_register(0));

    ESP_LOGI(TAG, "BLE initialized, device name: %s", BLE_DEVICE_NAME);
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

    ESP_LOGI(TAG, "Radar UART ready port=%d baud=%d tx=%d rx=%d sensor=%s",
             RADAR_UART_PORT, SENSOR_BAUD, RADAR_TXD, RADAR_RXD, SENSOR_NAME);
}

// ============================================================================
// LD2410C - sensor init (max sensitivity) and radar read
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2410C

static void sensor_init(void)
{
    ESP_LOGI(TAG, "Configuring LD2410C: engineering mode + max sensitivity...");

    send_cmd(LD2410_CMD_ENTER_CONF, sizeof(LD2410_CMD_ENTER_CONF));
    send_cmd(LD2410_CMD_ENABLE_ENG, sizeof(LD2410_CMD_ENABLE_ENG));

    // Max sensitivity: set all gate thresholds to minimum (5)
    uint8_t cmd[] = {
        0xFD,0xFC,0xFB,0xFA,
        0x0E,0x00,
        0x64,0x00,
        0xFF,0xFF,0x00,0x00,  // all gates
        0x05,0x00,0x00,0x00,  // moving threshold = 5 (min = max sensitivity)
        0x05,0x00,0x00,0x00,  // static threshold = 5
        0x04,0x03,0x02,0x01,
    };
    send_cmd(cmd, sizeof(cmd));

    send_cmd(LD2410_CMD_EXIT_CONF, sizeof(LD2410_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2410C configured: %d gates, max sensitivity", SENSOR_GATE_COUNT);
}

static void radar_read_task(void *arg)
{
    uint8_t rx[RADAR_RX_BUF];
    char json[BLE_MAX_PAYLOAD];
    uint32_t frames = 0;

    while (1) {
        int len = uart_read_bytes(RADAR_UART_PORT, rx, sizeof(rx) - 1, pdMS_TO_TICKS(50));
        if (len <= 0) {
            vTaskDelay(pdMS_TO_TICKS(20));
            continue;
        }

        for (int i = 0; i <= len - LD2410_BAS_LEN; i++) {
            if (memcmp(&rx[i], LD2410_DATA_HDR, 4) != 0) {
                continue;
            }

            const uint8_t type = rx[i + 6];

            if (type == 0x01 && i + LD2410_ENG_LEN <= len) {
                if (memcmp(&rx[i + LD2410_ENG_TAIL], LD2410_DATA_TLR, 4) != 0) {
                    continue;
                }

                const uint8_t state = rx[i + 8];
                const uint16_t m_dist = (uint16_t)(rx[i + 9] | (rx[i + 10] << 8));
                const uint8_t m_eng = rx[i + 11];
                const uint16_t s_dist = (uint16_t)(rx[i + 12] | (rx[i + 13] << 8));
                const uint8_t s_eng = rx[i + 14];

                g_radar.state = state;
                g_radar.moving_dist_cm = m_dist;
                g_radar.moving_energy = m_eng;
                g_radar.static_dist_cm = s_dist;
                g_radar.static_energy = s_eng;
                g_radar.updated_us = esp_timer_get_time();

                int mg[SENSOR_GATE_COUNT];
                int sg[SENSOR_GATE_COUNT];
                for (int g = 0; g < SENSOR_GATE_COUNT; g++) {
                    mg[g] = rx[i + 19 + g];
                    sg[g] = rx[i + 28 + g];
                }

                frames++;
                if (frames == 1 || frames % 50 == 0) {
                    ESP_LOGI(TAG, "ENG #%lu state=%u md=%u me=%u sd=%u se=%u",
                             (unsigned long)frames, state, m_dist, m_eng, s_dist, s_eng);
                }

                int n = snprintf(
                    json, sizeof(json),
                    "{\"t\":\"r\",\"gn\":%d,"
                    "\"mg\":[%d,%d,%d,%d,%d],"
                    "\"sg\":[%d,%d,%d,%d,%d],"
                    "\"state\":%u,\"md\":%u,\"me\":%u,\"sd\":%u,\"se\":%u}",
                    SENSOR_GATE_COUNT,
                    mg[0], mg[1], mg[2], mg[3], mg[4],
                    sg[0], sg[1], sg[2], sg[3], sg[4],
                    state, m_dist, m_eng, s_dist, s_eng);

                ble_notify_radar(json, n);
                i += LD2410_ENG_LEN - 1;

            } else if (type == 0x02 && i + LD2410_BAS_LEN <= len) {
                if (memcmp(&rx[i + LD2410_BAS_TAIL], LD2410_DATA_TLR, 4) != 0) {
                    continue;
                }

                const uint8_t state = rx[i + 8];
                const uint16_t m_dist = (uint16_t)(rx[i + 9] | (rx[i + 10] << 8));
                const uint8_t m_eng = rx[i + 11];
                const uint16_t s_dist = (uint16_t)(rx[i + 12] | (rx[i + 13] << 8));
                const uint8_t s_eng = rx[i + 14];

                g_radar.state = state;
                g_radar.moving_dist_cm = m_dist;
                g_radar.moving_energy = m_eng;
                g_radar.static_dist_cm = s_dist;
                g_radar.static_energy = s_eng;
                g_radar.updated_us = esp_timer_get_time();

                frames++;

                int n = snprintf(
                    json, sizeof(json),
                    "{\"t\":\"r\",\"gn\":%d,"
                    "\"mg\":[0,0,0,0,0],"
                    "\"sg\":[0,0,0,0,0],"
                    "\"state\":%u,\"md\":%u,\"me\":%u,\"sd\":%u,\"se\":%u}",
                    SENSOR_GATE_COUNT,
                    state, m_dist, m_eng, s_dist, s_eng);

                ble_notify_radar(json, n);
                i += LD2410_BAS_LEN - 1;
            }
        }

        vTaskDelay(pdMS_TO_TICKS(20));
    }
}

#endif

// ============================================================================
// LD2420 - sensor init (max sensitivity) and radar read
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2420

static void sensor_init(void)
{
    ESP_LOGI(TAG, "Configuring LD2420: engineering mode + max sensitivity...");

    send_cmd(LD2420_CMD_ENTER_CONF, sizeof(LD2420_CMD_ENTER_CONF));
    send_cmd(LD2420_CMD_ENG_MODE, sizeof(LD2420_CMD_ENG_MODE));

    // Max sensitivity: set all gate thresholds to minimum (10000)
    for (int g = 0; g < 16; g++) {
        ld2420_write_reg(LD2420_REG_MOVE_BASE + g, 10000);
        ld2420_write_reg(LD2420_REG_STILL_BASE + g, 10000);
    }

    send_cmd(LD2420_CMD_EXIT_CONF, sizeof(LD2420_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2420 configured: %d gates, max sensitivity", SENSOR_GATE_COUNT);
}

static void ld2420_write_reg(uint16_t reg, uint16_t value)
{
    uint8_t cmd[] = {
        0xFD,0xFC,0xFB,0xFA,
        0x0A,0x00,
        0x07,0x00,
        (uint8_t)(reg & 0xFF),
        (uint8_t)((reg >> 8) & 0xFF),
        0x00,0x00,
        (uint8_t)(value & 0xFF),
        (uint8_t)((value >> 8) & 0xFF),
        0x00,0x00,
        0x04,0x03,0x02,0x01,
    };
    send_cmd(cmd, sizeof(cmd));
}

static void radar_read_task(void *arg)
{
    uint8_t rx[RADAR_RX_BUF];
    char json[BLE_MAX_PAYLOAD];

    while (1) {
        int len = uart_read_bytes(RADAR_UART_PORT, rx, sizeof(rx) - 1, pdMS_TO_TICKS(50));
        if (len > 0) {
            for (int i = 0; i <= len - LD2420_FRAME_LEN; i++) {
                if (memcmp(&rx[i], LD2420_DATA_HDR, 4) != 0) {
                    continue;
                }
                if (memcmp(&rx[i + LD2420_TAIL_OFF], LD2420_DATA_TLR, 4) != 0) {
                    continue;
                }
                if (rx[i + 6] != 0xAA) {
                    continue;
                }

                const uint8_t state = rx[i + 7];
                const uint16_t dist = (uint16_t)(rx[i + 8] | (rx[i + 9] << 8));

                g_radar.state = state;
                g_radar.moving_dist_cm = dist;
                g_radar.moving_energy = 0;
                g_radar.static_dist_cm = 0;
                g_radar.static_energy = 0;
                g_radar.updated_us = esp_timer_get_time();

                int g[SENSOR_GATE_COUNT];
                for (int k = 0; k < SENSOR_GATE_COUNT; k++) {
                    const uint16_t raw = (uint16_t)(rx[i + 10 + k * 2] | (rx[i + 11 + k * 2] << 8));
                    g[k] = (int)(raw > 100 ? 100 : raw);
                }

                int n = snprintf(
                    json, sizeof(json),
                    "{\"t\":\"r\",\"gn\":%d,"
                    "\"mg\":[%d,%d,%d,%d,%d,%d,%d,%d],"
                    "\"sg\":[0,0,0,0,0,0,0,0],"
                    "\"state\":%u,\"md\":%u,\"me\":0,\"sd\":0,\"se\":0}",
                    SENSOR_GATE_COUNT,
                    g[0], g[1], g[2], g[3], g[4], g[5], g[6], g[7],
                    state, dist);

                ble_notify_radar(json, n);
                i += LD2420_FRAME_LEN - 1;
            }
        }

        vTaskDelay(pdMS_TO_TICKS(20));
    }
}

#endif

// ============================================================================
// app_main
// ============================================================================
void app_main(void)
{
    esp_err_t ret = nvs_flash_init();
    if (ret == ESP_ERR_NVS_NO_FREE_PAGES || ret == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        ESP_ERROR_CHECK(nvs_flash_init());
    }

    ble_init();
    radar_uart_init();
    sensor_init();

    xTaskCreate(radar_read_task, "radar", 4096, NULL, 5, NULL);

    ESP_LOGI(TAG,
             "Ready board=XIAO ESP32S3 Sense sensor=%s gates=%d ble=%s",
             SENSOR_NAME,
             SENSOR_GATE_COUNT,
             BLE_DEVICE_NAME);
}
