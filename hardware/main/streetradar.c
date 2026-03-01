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

// ---- Wi-Fi AP config -------------------------------------------------------
#define AP_SSID          "StreetRadar_AP"
#define AP_PASS          ""               // Open network
#define AP_CHANNEL       1
#define AP_MAX_CONN      4
// Beacon interval in ms: longer = less radio wake-ups = less heat (default 100)
#define AP_BEACON_MS     300
// TX power in units of 0.25 dBm.  40 = 10 dBm (vs default ~80 = 20 dBm)
#define WIFI_TX_POWER    40

// ---- WebSocket -------------------------------------------------------------
#define MAX_WS_CLIENTS   4

// ---- LD2410 UART -----------------------------------------------------------
#define LD2410_UART_PORT  UART_NUM_2
#define LD2410_BAUD       256000
#define LD2410_TXD        17
#define LD2410_RXD        16
#define LD2410_RX_BUF     512

// Data-frame markers (output frames from the sensor)
static const uint8_t DATA_HDR[4] = {0xF4, 0xF3, 0xF2, 0xF1};
static const uint8_t DATA_TLR[4] = {0xF8, 0xF7, 0xF6, 0xF5};

// Configuration command frames
static const uint8_t CMD_ENTER_CONF[]  = {0xFD,0xFC,0xFB,0xFA, 0x04,0x00, 0xFF,0x00,0x01,0x00, 0x04,0x03,0x02,0x01};
static const uint8_t CMD_ENABLE_ENG[]  = {0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0x62,0x00,            0x04,0x03,0x02,0x01};
static const uint8_t CMD_EXIT_CONF[]   = {0xFD,0xFC,0xFB,0xFA, 0x02,0x00, 0xFE,0x00,            0x04,0x03,0x02,0x01};

static httpd_handle_t server          = NULL;
static volatile uint8_t g_sensitivity = 50;  // 0-100

// ============================================================================
// Power Management
// ============================================================================
static void pm_init(void)
{
    // Allow the CPU to scale between 80 and 160 MHz based on load.
    // Light sleep is disabled because it is incompatible with Wi-Fi AP mode.
    esp_pm_config_t pm = {
        .max_freq_mhz      = 160,
        .min_freq_mhz      = 80,
        .light_sleep_enable = false,
    };
    esp_err_t err = esp_pm_configure(&pm);
    if (err == ESP_OK) {
        ESP_LOGI(TAG, "CPU freq scaling: 80-160 MHz");
    } else {
        // esp_pm_configure returns ESP_ERR_NOT_SUPPORTED when CONFIG_PM_ENABLE
        // is not set in sdkconfig.  Enable it via idf.py menuconfig →
        // Component config → Power Management → Support for power management
        // (CONFIG_PM_ENABLE) or add CONFIG_PM_ENABLE=y to sdkconfig.defaults
        // and run idf.py reconfigure.
        ESP_LOGW(TAG, "Power management not compiled in (CONFIG_PM_ENABLE). "
                      "Add CONFIG_PM_ENABLE=y to sdkconfig.defaults and rebuild.");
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

    // Lower TX power to reduce heat: 10 dBm is plenty for a 10 m range.
    ESP_ERROR_CHECK(esp_wifi_set_max_tx_power(WIFI_TX_POWER));

    ESP_ERROR_CHECK(esp_wifi_start());
    ESP_LOGI(TAG, "AP started  SSID=%s  IP=192.168.4.1", AP_SSID);
}

// ============================================================================
// WebSocket server
// ============================================================================

// broadcast_work runs inside the httpd task so httpd_get_client_list is safe.
typedef struct { char buf[256]; size_t len; } bcast_t;

static void broadcast_work(void *arg)
{
    bcast_t *ctx = arg;

    size_t n = MAX_WS_CLIENTS;
    int fds[MAX_WS_CLIENTS];
    if (httpd_get_client_list(server, &n, fds) != ESP_OK) {
        free(ctx);
        return;
    }
    for (size_t i = 0; i < n; i++) {
        if (httpd_ws_get_fd_info(server, fds[i]) != HTTPD_WS_CLIENT_WEBSOCKET)
            continue;
        httpd_ws_frame_t fr = {
            .type    = HTTPD_WS_TYPE_TEXT,
            .payload = (uint8_t *)ctx->buf,
            .len     = ctx->len,
            .final   = true,
        };
        esp_err_t err = httpd_ws_send_frame_async(server, fds[i], &fr);
        if (err != ESP_OK)
            ESP_LOGD(TAG, "ws send fd=%d err=%s", fds[i], esp_err_to_name(err));
    }
    free(ctx);
}

// Called from the radar task – queues work into the httpd task.
static void ws_broadcast(const char *data, size_t len)
{
    if (!server || len == 0) return;
    bcast_t *ctx = malloc(sizeof(bcast_t));
    if (!ctx) return;
    size_t copy = len < sizeof(ctx->buf) - 1 ? len : sizeof(ctx->buf) - 1;
    memcpy(ctx->buf, data, copy);
    ctx->buf[copy] = '\0';
    ctx->len = copy;
    esp_err_t err = httpd_queue_work(server, broadcast_work, ctx);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "httpd_queue_work: %s", esp_err_to_name(err));
        free(ctx);
    }
}

// Forward-declare so ws_handler can call it.
static void ld2410_set_sensitivity(uint8_t level);

// Handle incoming WebSocket frames from Flutter.
static esp_err_t ws_handler(httpd_req_t *req)
{
    if (req->method == HTTP_GET) {
        ESP_LOGI(TAG, "WS handshake");
        return ESP_OK;
    }

    httpd_ws_frame_t fr = { .type = HTTPD_WS_TYPE_TEXT };

    // Two-pass read: first get length, then read payload.
    esp_err_t err = httpd_ws_recv_frame(req, &fr, 0);
    if (err != ESP_OK || fr.len == 0) return err;

    uint8_t buf[128] = {0};
    if (fr.len >= sizeof(buf)) return ESP_FAIL;

    fr.payload = buf;
    err = httpd_ws_recv_frame(req, &fr, fr.len);
    if (err != ESP_OK) return err;

    buf[fr.len] = '\0';
    ESP_LOGI(TAG, "WS rx: %s", buf);

    // Parse {"t":"s","v":<0-100>}
    if (strstr((char *)buf, "\"t\":\"s\"")) {
        char *vp = strstr((char *)buf, "\"v\":");
        if (vp) {
            int val = 0;
            if (sscanf(vp + 4, "%d", &val) == 1 && val >= 0 && val <= 100) {
                g_sensitivity = (uint8_t)val;
                ESP_LOGI(TAG, "Sensitivity → %d", val);
                ld2410_set_sensitivity((uint8_t)val);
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
// LD2410 sensor
// ============================================================================
static void ld2410_uart_init(void)
{
    uart_config_t cfg = {
        .baud_rate  = LD2410_BAUD,
        .data_bits  = UART_DATA_8_BITS,
        .parity     = UART_PARITY_DISABLE,
        .stop_bits  = UART_STOP_BITS_1,
        .flow_ctrl  = UART_HW_FLOWCTRL_DISABLE,
        .source_clk = UART_SCLK_DEFAULT,
    };
    ESP_ERROR_CHECK(uart_driver_install(LD2410_UART_PORT,
                                        LD2410_RX_BUF * 2, 0, 0, NULL, 0));
    ESP_ERROR_CHECK(uart_param_config(LD2410_UART_PORT, &cfg));
    ESP_ERROR_CHECK(uart_set_pin(LD2410_UART_PORT,
                                  LD2410_TXD, LD2410_RXD,
                                  UART_PIN_NO_CHANGE, UART_PIN_NO_CHANGE));
}

static void send_cmd(const uint8_t *cmd, size_t len)
{
    uart_write_bytes(LD2410_UART_PORT, cmd, len);
    vTaskDelay(pdMS_TO_TICKS(100));
}

static void ld2410_enable_engineering_mode(void)
{
    ESP_LOGI(TAG, "Enabling LD2410 engineering mode…");
    send_cmd(CMD_ENTER_CONF, sizeof(CMD_ENTER_CONF));
    send_cmd(CMD_ENABLE_ENG, sizeof(CMD_ENABLE_ENG));
    send_cmd(CMD_EXIT_CONF,  sizeof(CMD_EXIT_CONF));
    ESP_LOGI(TAG, "Engineering mode enabled");
}

// Set all gate sensitivity thresholds.
// level 0-100: higher = more sensitive (lower energy threshold).
// LD2410 threshold range 0-100; default per-gate moving threshold ≈ 40.
static void ld2410_set_sensitivity(uint8_t level)
{
    // Map: 100% → threshold 5 (very sensitive), 0% → threshold 95 (least sensitive).
    uint8_t thr = (uint8_t)(95u - (level * 90u / 100u));

    uint8_t cmd[] = {
        0xFD, 0xFC, 0xFB, 0xFA,       // header
        0x14, 0x00,                    // data length = 20
        0x64, 0x00,                    // command 0x0064
        0xFF, 0xFF, 0x00, 0x00,        // gate = 0xFFFF (all gates)
        thr,  0x00, 0x00, 0x00,        // moving sensitivity threshold
        thr,  0x00, 0x00, 0x00,        // static sensitivity threshold
        0x04, 0x03, 0x02, 0x01,        // tail
    };

    send_cmd(CMD_ENTER_CONF, sizeof(CMD_ENTER_CONF));
    send_cmd(cmd, sizeof(cmd));
    send_cmd(CMD_EXIT_CONF,  sizeof(CMD_EXIT_CONF));
    ESP_LOGI(TAG, "Sensitivity %d → threshold %d", level, thr);
}

// ---- Engineering-mode frame layout (45 bytes total) -----------------------
// [0..3]   F4 F3 F2 F1  data frame header
// [4..5]   data length (LE)
// [6]      data type: 0x01 = engineering mode
// [7]      target state: 0=none 1=moving 2=static 3=both
// [8..9]   moving target distance cm (LE uint16)
// [10]     moving target energy
// [11..12] static target distance cm (LE uint16)
// [13]     static target energy
// [14..15] detection distance cm (LE uint16)
// [16]     0xAA head byte
// [17]     max moving gate (0-8)
// [18]     max static gate
// [19..27] moving gate energies (9 bytes, gates 0-8)
// [28..36] static gate energies (9 bytes, gates 0-8)
// [37]     light sensor output
// [38]     output pin state
// [39..40] reserved / padding
// [41..44] F8 F7 F6 F5  data frame tail
// ---------------------------------------------------------------------------
#define FRAME_LEN 45
#define TAIL_OFF  41

static void ld2410_read_task(void *arg)
{
    uint8_t rx[LD2410_RX_BUF];
    char    json[300];

    while (1) {
        int len = uart_read_bytes(LD2410_UART_PORT, rx, sizeof(rx) - 1,
                                  pdMS_TO_TICKS(50));
        if (len > 0) {
            for (int i = 0; i <= len - FRAME_LEN; i++) {
                // Validate header and tail
                if (memcmp(&rx[i], DATA_HDR, 4) != 0) continue;
                if (memcmp(&rx[i + TAIL_OFF], DATA_TLR, 4) != 0) continue;
                if (rx[i + 6] != 0x01) continue;  // Must be engineering mode

                uint8_t  state   = rx[i + 7];
                uint16_t m_dist  = (uint16_t)(rx[i + 8]  | (rx[i + 9]  << 8));
                uint8_t  m_eng   = rx[i + 10];
                uint16_t s_dist  = (uint16_t)(rx[i + 11] | (rx[i + 12] << 8));
                uint8_t  s_eng   = rx[i + 13];

                uint8_t mg[9], sg[9];
                for (int g = 0; g < 9; g++) {
                    mg[g] = rx[i + 19 + g];
                    sg[g] = rx[i + 28 + g];
                }

                int n = snprintf(json, sizeof(json),
                    "{\"t\":\"r\","
                    "\"mg\":[%d,%d,%d,%d,%d,%d,%d,%d,%d],"
                    "\"sg\":[%d,%d,%d,%d,%d,%d,%d,%d,%d],"
                    "\"state\":%d,\"md\":%d,\"me\":%d,\"sd\":%d,\"se\":%d}",
                    mg[0],mg[1],mg[2],mg[3],mg[4],mg[5],mg[6],mg[7],mg[8],
                    sg[0],sg[1],sg[2],sg[3],sg[4],sg[5],sg[6],sg[7],sg[8],
                    state, m_dist, m_eng, s_dist, s_eng);

                ws_broadcast(json, n);
                i += FRAME_LEN - 1;  // -1 because loop increments i
            }
        }
        vTaskDelay(pdMS_TO_TICKS(20));
    }
}

// ============================================================================
// app_main
// ============================================================================
void app_main(void)
{
    // NVS is required by the Wi-Fi driver.
    esp_err_t ret = nvs_flash_init();
    if (ret == ESP_ERR_NVS_NO_FREE_PAGES || ret == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        ESP_ERROR_CHECK(nvs_flash_init());
    }

    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());

    pm_init();          // CPU freq scaling (requires CONFIG_PM_ENABLE)
    wifi_init_softap(); // Create AP "StreetRadar_AP" with reduced TX power
    start_webserver();  // WebSocket at ws://192.168.4.1/ws

    ld2410_uart_init();
    ld2410_enable_engineering_mode();
    ld2410_set_sensitivity(g_sensitivity);

    xTaskCreate(ld2410_read_task, "radar", 4096, NULL, 5, NULL);

    ESP_LOGI(TAG, "Ready – connect phone to \"%s\" then open ws://192.168.4.1/ws",
             AP_SSID);
}
