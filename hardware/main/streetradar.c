#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/uart.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_wifi.h"
#include "esp_netif.h"
#include "esp_event.h"
#include "nvs_flash.h"
#include "esp_http_server.h"
#include "esp_pm.h"

static const char *TAG = "StreetRadar";

// ============================================================================
// Sensor selection  (choose via  idf.py menuconfig → StreetRadar Configuration)
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2410C
  #define SENSOR_NAME         "HLK-LD2410C"
  #define SENSOR_BAUD         256000
  #define SENSOR_GATE_COUNT   9
  #define SENSOR_GATE_WIDTH_M "0.75"
#elif CONFIG_STREETRADAR_SENSOR_LD2420
  #define SENSOR_NAME         "HLK-LD2420"
  #define SENSOR_BAUD         115200
  #define SENSOR_GATE_COUNT   16
  #define SENSOR_GATE_WIDTH_M "0.70"
#else
  #error "No radar sensor selected. Run idf.py menuconfig → StreetRadar Configuration."
#endif

// ============================================================================
// Wi-Fi AP config
// ============================================================================
#define AP_SSID         "StreetRadar_AP"
#define AP_PASS         ""
#define AP_CHANNEL      1
#define AP_MAX_CONN     4
#define AP_BEACON_MS    300   // longer interval = fewer radio wake-ups
#define WIFI_TX_POWER   40    // 0.25 dBm units → 10 dBm  (vs default ~20 dBm)

// ============================================================================
// WebSocket / HTTP server
// ============================================================================
#define MAX_WS_CLIENTS  4

// ============================================================================
// LD2410C / LD2420 shared UART pins
// ============================================================================
#define RADAR_UART_PORT  UART_NUM_2
#define RADAR_TXD        17
#define RADAR_RXD        16
#define RADAR_RX_BUF     512

// ============================================================================
// LD2410C frame constants
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2410C

static const uint8_t LD2410_DATA_HDR[4] = {0xF4, 0xF3, 0xF2, 0xF1};
static const uint8_t LD2410_DATA_TLR[4] = {0xF8, 0xF7, 0xF6, 0xF5};

// Config mode open/close
static const uint8_t LD2410_CMD_ENTER_CONF[] = {
    0xFD,0xFC,0xFB,0xFA, 0x04,0x00, 0xFF,0x00,0x01,0x00, 0x04,0x03,0x02,0x01};
static const uint8_t LD2410_CMD_EXIT_CONF[]  = {
    0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0xFE,0x00,                0x04,0x03,0x02,0x01};
// Enable engineering-mode output
static const uint8_t LD2410_CMD_ENABLE_ENG[] = {
    0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0x62,0x00,                0x04,0x03,0x02,0x01};

// Both frame types share this layout for bytes [6..16]:
//  [6]     data type  0x01=engineering  0x02=basic
//  [7]     0xAA       status-block marker (present in both types)
//  [8]     state      0=none 1=moving 2=static 3=both
//  [9..10] moving_dist cm  LE uint16
//  [11]    moving_energy
//  [12..13] static_dist cm LE uint16
//  [14]    static_energy
//  [15..16] detect_dist cm LE uint16
//
// Engineering-mode output frame is 45 bytes:
//  [0..3]  F4F3F2F1  header
//  [4..5]  0x23 0x00  data length = 35
//  [6..16] as above
//  [17]    max_moving_gate
//  [18]    max_static_gate
//  [19..27] moving gate energies (9 bytes)
//  [28..36] static gate energies (9 bytes)
//  [37]    light sensor
//  [38]    out pin
//  [39..40] reserved
//  [41..44] F8F7F6F5  tail
#define LD2410_ENG_LEN   45
#define LD2410_ENG_TAIL  41

// Basic-mode output frame is 23 bytes (sent when engineering mode is not active):
//  [0..3]  F4F3F2F1  header
//  [4..5]  0x0D 0x00  data length = 13
//  [6..16] as above
//  [17]    0x55       check mark
//  [18]    0x00       reserved
//  [19..22] F8F7F6F5  tail
#define LD2410_BAS_LEN   23
#define LD2410_BAS_TAIL  19

#endif // LD2410C

// ============================================================================
// LD2420 frame constants
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2420

static const uint8_t LD2420_DATA_HDR[4] = {0xF4, 0xF3, 0xF2, 0xF1};
static const uint8_t LD2420_DATA_TLR[4] = {0xF8, 0xF7, 0xF6, 0xF5};

// Config mode open/close  (same header/tail as LD2410 config frames)
static const uint8_t LD2420_CMD_ENTER_CONF[] = {
    0xFD,0xFC,0xFB,0xFA, 0x04,0x00, 0xFF,0x00,0x01,0x00, 0x04,0x03,0x02,0x01};
static const uint8_t LD2420_CMD_EXIT_CONF[]  = {
    0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0xFE,0x00,                0x04,0x03,0x02,0x01};
// Set work mode to engineering (register 0x0000, value 0x0000 = engineering)
// Command 0x0012: write system mode register
static const uint8_t LD2420_CMD_ENG_MODE[]   = {
    0xFD,0xFC,0xFB,0xFA,
    0x08,0x00,          // data length = 8
    0x12,0x00,          // command 0x0012: set work mode
    0x00,0x00,          // param: work mode register index
    0x04,0x00,0x00,0x00,// param: value 4 = engineering output
    0x04,0x03,0x02,0x01};

// LD2420 engineering output frame:
//  [0..3]  F4F3F2F1   header
//  [4..5]  length LE  (= 37)
//  [6]     0xAA       head marker
//  [7]     state      0=no presence, 1=presence detected
//  [8..9]  dist cm    LE uint16
//  [10..41] energies  16 gates × 2 bytes LE uint16
//  [42]    0x55       tail marker
//  [43..46] F8F7F6F5  frame tail
#define LD2420_FRAME_LEN  47
#define LD2420_TAIL_OFF   43

// Register addresses for per-gate sensitivity thresholds
// move thresholds: 0x0020 + gate  (gates 0-15)
// still thresholds: 0x0030 + gate
#define LD2420_REG_MOVE_BASE  0x0020
#define LD2420_REG_STILL_BASE 0x0030

#endif // LD2420

// ============================================================================
// Runtime state
// ============================================================================
static httpd_handle_t server          = NULL;
static volatile uint8_t g_sensitivity = 50;

// ============================================================================
// Power management
// ============================================================================
static void pm_init(void)
{
    esp_pm_config_t pm = {
        .max_freq_mhz       = 160,
        .min_freq_mhz       = 80,
        .light_sleep_enable = false,  // incompatible with Wi-Fi AP mode
    };
    esp_err_t err = esp_pm_configure(&pm);
    if (err == ESP_OK) {
        ESP_LOGI(TAG, "CPU freq scaling enabled: 80-160 MHz");
    } else {
        ESP_LOGW(TAG, "CONFIG_PM_ENABLE not set – add to sdkconfig.defaults and rebuild.");
    }
}

// ============================================================================
// Wi-Fi soft-AP
// ============================================================================
static void wifi_event_handler(void *arg, esp_event_base_t base,
                                int32_t id, void *data)
{
    if (base == WIFI_EVENT && id == WIFI_EVENT_AP_STACONNECTED) {
        wifi_event_ap_staconnected_t *e = data;
        ESP_LOGI(TAG, "Client connected  MAC:%02x:%02x:%02x:%02x:%02x:%02x",
                 e->mac[0], e->mac[1], e->mac[2], e->mac[3], e->mac[4], e->mac[5]);
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_AP_STADISCONNECTED) {
        wifi_event_ap_stadisconnected_t *e = data;
        ESP_LOGI(TAG, "Client disconnected MAC:%02x:%02x:%02x:%02x:%02x:%02x",
                 e->mac[0], e->mac[1], e->mac[2], e->mac[3], e->mac[4], e->mac[5]);
    }
}

static void wifi_init_softap(void)
{
    esp_netif_create_default_wifi_ap();

    wifi_init_config_t cfg = WIFI_INIT_CONFIG_DEFAULT();
    ESP_ERROR_CHECK(esp_wifi_init(&cfg));

    ESP_ERROR_CHECK(esp_event_handler_instance_register(
        WIFI_EVENT, ESP_EVENT_ANY_ID, wifi_event_handler, NULL, NULL));

    wifi_config_t wcfg = {
        .ap = {
            .ssid            = AP_SSID,
            .ssid_len        = strlen(AP_SSID),
            .channel         = AP_CHANNEL,
            .password        = AP_PASS,
            .max_connection  = AP_MAX_CONN,
            .authmode        = WIFI_AUTH_OPEN,
            .beacon_interval = AP_BEACON_MS,
        },
    };

    ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_AP));
    ESP_ERROR_CHECK(esp_wifi_set_config(WIFI_IF_AP, &wcfg));
    ESP_ERROR_CHECK(esp_wifi_start());

    // Must be called AFTER esp_wifi_start().
    ESP_ERROR_CHECK(esp_wifi_set_max_tx_power(WIFI_TX_POWER));

    ESP_LOGI(TAG, "AP started  SSID=%s  IP=192.168.4.1", AP_SSID);
}

// ============================================================================
// WebSocket broadcast (queued into httpd task for thread safety)
// ============================================================================
typedef struct { char buf[320]; size_t len; } bcast_t;

static void broadcast_work(void *arg)
{
    bcast_t *ctx = arg;
    size_t n = MAX_WS_CLIENTS;
    int fds[MAX_WS_CLIENTS];
    if (httpd_get_client_list(server, &n, fds) == ESP_OK) {
        for (size_t i = 0; i < n; i++) {
            if (httpd_ws_get_fd_info(server, fds[i]) != HTTPD_WS_CLIENT_WEBSOCKET)
                continue;
            httpd_ws_frame_t fr = {
                .type    = HTTPD_WS_TYPE_TEXT,
                .payload = (uint8_t *)ctx->buf,
                .len     = ctx->len,
                .final   = true,
            };
            httpd_ws_send_frame_async(server, fds[i], &fr);
        }
    }
    free(ctx);
}

static void ws_broadcast(const char *data, size_t len)
{
    if (!server || len == 0) return;
    bcast_t *ctx = malloc(sizeof(bcast_t));
    if (!ctx) return;
    size_t n = len < sizeof(ctx->buf) - 1 ? len : sizeof(ctx->buf) - 1;
    memcpy(ctx->buf, data, n);
    ctx->buf[n] = '\0';
    ctx->len = n;
    if (httpd_queue_work(server, broadcast_work, ctx) != ESP_OK) free(ctx);
}

// ============================================================================
// Sensor helper: send a UART command
// ============================================================================
static void send_cmd(const uint8_t *cmd, size_t len)
{
    uart_write_bytes(RADAR_UART_PORT, cmd, len);
    vTaskDelay(pdMS_TO_TICKS(100));   // sensor needs ~100 ms to process each command
}

// ============================================================================
// Forward declaration so ws_handler can call it
// ============================================================================
static void sensor_set_sensitivity(uint8_t level);

// ============================================================================
// WebSocket handler – receives commands from the Flutter app
// ============================================================================
static esp_err_t ws_handler(httpd_req_t *req)
{
    if (req->method == HTTP_GET) {
        ESP_LOGI(TAG, "WS handshake");
        return ESP_OK;
    }

    httpd_ws_frame_t fr = { .type = HTTPD_WS_TYPE_TEXT };

    esp_err_t err = httpd_ws_recv_frame(req, &fr, 0);
    if (err != ESP_OK || fr.len == 0) return err;

    uint8_t buf[128] = {0};
    if (fr.len >= sizeof(buf)) return ESP_FAIL;

    fr.payload = buf;
    err = httpd_ws_recv_frame(req, &fr, fr.len);
    if (err != ESP_OK) return err;

    buf[fr.len] = '\0';
    ESP_LOGI(TAG, "WS rx: %s", (char *)buf);

    // {"t":"s","v":<0-100>}  – sensitivity command
    if (strstr((char *)buf, "\"t\":\"s\"")) {
        char *vp = strstr((char *)buf, "\"v\":");
        if (vp) {
            int val = 0;
            if (sscanf(vp + 4, "%d", &val) == 1 && val >= 0 && val <= 100) {
                g_sensitivity = (uint8_t)val;
                sensor_set_sensitivity((uint8_t)val);
            }
        }
    }
    return ESP_OK;
}

static void start_webserver(void)
{
    httpd_config_t cfg   = HTTPD_DEFAULT_CONFIG();
    cfg.max_open_sockets = MAX_WS_CLIENTS + 2;

    if (httpd_start(&server, &cfg) != ESP_OK) {
        ESP_LOGE(TAG, "Failed to start HTTP server");
        return;
    }
    httpd_uri_t ws_uri = {
        .uri          = "/ws",
        .method       = HTTP_GET,
        .handler      = ws_handler,
        .is_websocket = true,
    };
    httpd_register_uri_handler(server, &ws_uri);
    ESP_LOGI(TAG, "WS server: ws://192.168.4.1/ws");
}

// ============================================================================
// UART init (shared – only baud rate differs)
// ============================================================================
static void radar_uart_init(void)
{
    uart_config_t cfg = {
        .baud_rate  = SENSOR_BAUD,
        .data_bits  = UART_DATA_8_BITS,
        .parity     = UART_PARITY_DISABLE,
        .stop_bits  = UART_STOP_BITS_1,
        .flow_ctrl  = UART_HW_FLOWCTRL_DISABLE,
        .source_clk = UART_SCLK_DEFAULT,
    };
    ESP_ERROR_CHECK(uart_driver_install(RADAR_UART_PORT,
                                        RADAR_RX_BUF * 2, 0, 0, NULL, 0));
    ESP_ERROR_CHECK(uart_param_config(RADAR_UART_PORT, &cfg));
    ESP_ERROR_CHECK(uart_set_pin(RADAR_UART_PORT,
                                  RADAR_TXD, RADAR_RXD,
                                  UART_PIN_NO_CHANGE, UART_PIN_NO_CHANGE));
    ESP_LOGI(TAG, "UART2 ready  baud=%d  sensor=%s", SENSOR_BAUD, SENSOR_NAME);
}

// ============================================================================
// LD2410C – sensor init and sensitivity
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2410C

static void sensor_init(void)
{
    ESP_LOGI(TAG, "Enabling LD2410C engineering mode…");
    send_cmd(LD2410_CMD_ENTER_CONF, sizeof(LD2410_CMD_ENTER_CONF));
    send_cmd(LD2410_CMD_ENABLE_ENG, sizeof(LD2410_CMD_ENABLE_ENG));
    send_cmd(LD2410_CMD_EXIT_CONF,  sizeof(LD2410_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2410C engineering mode enabled");
}

// level 0-100: 100% → threshold 5 (high sensitivity), 0% → threshold 95 (low).
static void sensor_set_sensitivity(uint8_t level)
{
    uint8_t thr = (uint8_t)(95u - (level * 90u / 100u));
    uint8_t cmd[] = {
        0xFD,0xFC,0xFB,0xFA,
        0x14,0x00,              // data length = 20
        0x64,0x00,              // command 0x0064: set gate sensitivity
        0xFF,0xFF,0x00,0x00,    // gate 0xFFFF = all gates
        thr, 0x00,0x00,0x00,    // moving threshold
        thr, 0x00,0x00,0x00,    // static threshold
        0x04,0x03,0x02,0x01,
    };
    send_cmd(LD2410_CMD_ENTER_CONF,  sizeof(LD2410_CMD_ENTER_CONF));
    send_cmd(cmd,                    sizeof(cmd));
    send_cmd(LD2410_CMD_ENABLE_ENG,  sizeof(LD2410_CMD_ENABLE_ENG));  // restore eng mode after config
    send_cmd(LD2410_CMD_EXIT_CONF,   sizeof(LD2410_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2410C sensitivity %d → threshold %d", level, thr);
}

// LD2410C JSON format (gn=9, separate moving and static gates):
// {"t":"r","gn":9,"mg":[...],"sg":[...],"state":N,"md":cm,"me":e,"sd":cm,"se":e}
static void radar_read_task(void *arg)
{
    uint8_t rx[RADAR_RX_BUF];
    char    json[320];
    uint32_t cycles   = 0;   // total read cycles
    uint32_t rx_total = 0;   // total bytes ever received

    uint32_t frames = 0;   // total frames parsed

    while (1) {
        int len = uart_read_bytes(RADAR_UART_PORT, rx, sizeof(rx) - 1,
                                  pdMS_TO_TICKS(50));
        cycles++;

        if (len <= 0) {
            if (cycles % 143 == 0) {
                ESP_LOGW(TAG, "No UART data after %lu cycles"
                         " – check sensor TX wire to GPIO%d",
                         (unsigned long)cycles, RADAR_RXD);
            }
        } else {
            rx_total += len;
            if (rx_total == (uint32_t)len) {   // very first bytes ever received
                ESP_LOGI(TAG, "First UART RX %d bytes: "
                         "%02x %02x %02x %02x %02x %02x %02x %02x",
                         len,
                         rx[0], rx[1], rx[2], rx[3],
                         len > 4 ? rx[4] : 0, len > 5 ? rx[5] : 0,
                         len > 6 ? rx[6] : 0, len > 7 ? rx[7] : 0);
            }

            for (int i = 0; i <= len - LD2410_BAS_LEN; i++) {
                if (memcmp(&rx[i], LD2410_DATA_HDR, 4) != 0) continue;

                uint8_t type = rx[i + 6];

                if (type == 0x01 && i + LD2410_ENG_LEN <= len) {
                    // ---- Engineering-mode frame (45 bytes) ----
                    if (memcmp(&rx[i + LD2410_ENG_TAIL], LD2410_DATA_TLR, 4) != 0) {
                        ESP_LOGW(TAG, "ENG tail mismatch at %d: "
                                 "%02x %02x %02x %02x",
                                 i,
                                 rx[i+LD2410_ENG_TAIL],   rx[i+LD2410_ENG_TAIL+1],
                                 rx[i+LD2410_ENG_TAIL+2], rx[i+LD2410_ENG_TAIL+3]);
                        continue;
                    }

                    // [7]=0xAA marker, real data starts at [8]
                    uint8_t  state  = rx[i + 8];
                    uint16_t m_dist = (uint16_t)(rx[i+9]  | (rx[i+10] << 8));
                    uint8_t  m_eng  = rx[i + 11];
                    uint16_t s_dist = (uint16_t)(rx[i+12] | (rx[i+13] << 8));
                    uint8_t  s_eng  = rx[i + 14];

                    uint8_t mg[9], sg[9];
                    for (int g = 0; g < 9; g++) {
                        mg[g] = rx[i + 19 + g];
                        sg[g] = rx[i + 28 + g];
                    }

                    frames++;
                    // Log first frame and every 50th (~5 s at 10 Hz)
                    if (frames == 1 || frames % 50 == 0) {
                        ESP_LOGI(TAG, "ENG #%lu state=%d md=%d me=%d sd=%d se=%d",
                                 (unsigned long)frames,
                                 state, m_dist, m_eng, s_dist, s_eng);
                    }

                    int n = snprintf(json, sizeof(json),
                        "{\"t\":\"r\",\"gn\":9,"
                        "\"mg\":[%d,%d,%d,%d,%d,%d,%d,%d,%d],"
                        "\"sg\":[%d,%d,%d,%d,%d,%d,%d,%d,%d],"
                        "\"state\":%d,\"md\":%d,\"me\":%d,\"sd\":%d,\"se\":%d}",
                        mg[0],mg[1],mg[2],mg[3],mg[4],mg[5],mg[6],mg[7],mg[8],
                        sg[0],sg[1],sg[2],sg[3],sg[4],sg[5],sg[6],sg[7],sg[8],
                        state, m_dist, m_eng, s_dist, s_eng);

                    ws_broadcast(json, n);
                    printf("%s\n", json);
                    i += LD2410_ENG_LEN - 1;

                } else if (type == 0x02 && i + LD2410_BAS_LEN <= len) {
                    // ---- Basic-mode frame (23 bytes) ----
                    if (memcmp(&rx[i + LD2410_BAS_TAIL], LD2410_DATA_TLR, 4) != 0) {
                        ESP_LOGW(TAG, "BAS tail mismatch at %d: "
                                 "%02x %02x %02x %02x",
                                 i,
                                 rx[i+LD2410_BAS_TAIL],   rx[i+LD2410_BAS_TAIL+1],
                                 rx[i+LD2410_BAS_TAIL+2], rx[i+LD2410_BAS_TAIL+3]);
                        continue;
                    }

                    // [7]=0xAA marker, real data starts at [8]
                    uint8_t  state  = rx[i + 8];
                    uint16_t m_dist = (uint16_t)(rx[i+9]  | (rx[i+10] << 8));
                    uint8_t  m_eng  = rx[i + 11];
                    uint16_t s_dist = (uint16_t)(rx[i+12] | (rx[i+13] << 8));
                    uint8_t  s_eng  = rx[i + 14];

                    frames++;
                    if (frames == 1 || frames % 50 == 0) {
                        ESP_LOGI(TAG, "BAS #%lu state=%d md=%d me=%d sd=%d se=%d",
                                 (unsigned long)frames,
                                 state, m_dist, m_eng, s_dist, s_eng);
                    }

                    // No per-gate energies in basic mode; send zero arrays.
                    int n = snprintf(json, sizeof(json),
                        "{\"t\":\"r\",\"gn\":9,"
                        "\"mg\":[0,0,0,0,0,0,0,0,0],"
                        "\"sg\":[0,0,0,0,0,0,0,0,0],"
                        "\"state\":%d,\"md\":%d,\"me\":%d,\"sd\":%d,\"se\":%d}",
                        state, m_dist, m_eng, s_dist, s_eng);

                    ws_broadcast(json, n);
                    printf("%s\n", json);
                    i += LD2410_BAS_LEN - 1;
                }
            }
        }
        vTaskDelay(pdMS_TO_TICKS(20));
    }
}

#endif // LD2410C

// ============================================================================
// LD2420 – sensor init and sensitivity
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2420

static void sensor_init(void)
{
    ESP_LOGI(TAG, "Configuring LD2420 engineering mode…");
    send_cmd(LD2420_CMD_ENTER_CONF, sizeof(LD2420_CMD_ENTER_CONF));
    send_cmd(LD2420_CMD_ENG_MODE,   sizeof(LD2420_CMD_ENG_MODE));
    send_cmd(LD2420_CMD_EXIT_CONF,  sizeof(LD2420_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2420 engineering mode enabled");
}

// Write a single LD2420 register (16-bit address, 16-bit value in 4-byte field).
static void ld2420_write_reg(uint16_t reg, uint16_t value)
{
    uint8_t cmd[] = {
        0xFD,0xFC,0xFB,0xFA,
        0x0A,0x00,                              // data length = 10
        0x07,0x00,                              // command 0x0007: write register
        (uint8_t)(reg & 0xFF),
        (uint8_t)((reg >> 8) & 0xFF),
        0x00,0x00,                              // address is 4 bytes total
        (uint8_t)(value & 0xFF),
        (uint8_t)((value >> 8) & 0xFF),
        0x00,0x00,                              // value is 4 bytes total
        0x04,0x03,0x02,0x01,
    };
    send_cmd(cmd, sizeof(cmd));
}

// level 0-100: maps to gate thresholds.
// LD2420 thresholds are uint16 (0-65535); higher = less sensitive.
// 100% → 10000,  0% → 60000.
static void sensor_set_sensitivity(uint8_t level)
{
    uint16_t thr = (uint16_t)(60000u - (level * 50000u / 100u));
    send_cmd(LD2420_CMD_ENTER_CONF, sizeof(LD2420_CMD_ENTER_CONF));
    for (int g = 0; g < 16; g++) {
        ld2420_write_reg(LD2420_REG_MOVE_BASE  + g, thr);
        ld2420_write_reg(LD2420_REG_STILL_BASE + g, thr);
    }
    send_cmd(LD2420_CMD_EXIT_CONF, sizeof(LD2420_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2420 sensitivity %d → threshold %d", level, thr);
}

// LD2420 JSON format (gn=16, single gate array, no separate static):
// {"t":"r","gn":16,"mg":[e0..e15],"sg":[0..0],"state":N,"md":cm,"me":0,"sd":0,"se":0}
static void radar_read_task(void *arg)
{
    uint8_t rx[RADAR_RX_BUF];
    char    json[400];

    while (1) {
        int len = uart_read_bytes(RADAR_UART_PORT, rx, sizeof(rx) - 1,
                                  pdMS_TO_TICKS(50));
        if (len > 0) {
            for (int i = 0; i <= len - LD2420_FRAME_LEN; i++) {
                if (memcmp(&rx[i], LD2420_DATA_HDR, 4) != 0) continue;
                if (memcmp(&rx[i + LD2420_TAIL_OFF], LD2420_DATA_TLR, 4) != 0) continue;
                if (rx[i + 6] != 0xAA) continue;  // head marker

                uint8_t  state  = rx[i + 7];   // 0=none, 1=presence
                uint16_t dist   = (uint16_t)(rx[i+8] | (rx[i+9] << 8));

                // 16 gate energies, 2 bytes each (LE uint16), clamped to 0-100
                uint8_t g[16];
                for (int k = 0; k < 16; k++) {
                    uint16_t raw = (uint16_t)(rx[i+10+k*2] | (rx[i+11+k*2] << 8));
                    g[k] = (uint8_t)(raw > 100 ? 100 : raw);
                }

                int n = snprintf(json, sizeof(json),
                    "{\"t\":\"r\",\"gn\":16,"
                    "\"mg\":[%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d],"
                    "\"sg\":[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],"
                    "\"state\":%d,\"md\":%d,\"me\":0,\"sd\":0,\"se\":0}",
                    g[0],g[1],g[2],g[3],g[4],g[5],g[6],g[7],
                    g[8],g[9],g[10],g[11],g[12],g[13],g[14],g[15],
                    state, dist);

                ws_broadcast(json, n);
                printf("%s\n", json);
                i += LD2420_FRAME_LEN - 1;
            }
        }
        vTaskDelay(pdMS_TO_TICKS(20));
    }
}

#endif // LD2420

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

    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());

    pm_init();
    wifi_init_softap();
    start_webserver();

    radar_uart_init();
    sensor_init();
    sensor_set_sensitivity(g_sensitivity);

    xTaskCreate(radar_read_task, "radar", 4096, NULL, 5, NULL);

    ESP_LOGI(TAG, "Ready  sensor=%s  AP=%s  ws://192.168.4.1/ws",
             SENSOR_NAME, AP_SSID);
}
