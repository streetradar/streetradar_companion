#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "driver/ledc.h"
#include "driver/uart.h"
#include "esp_camera.h"
#include "esp_event.h"
#include "esp_http_server.h"
#include "esp_log.h"
#include "esp_netif.h"
#include "esp_pm.h"
#include "esp_psram.h"
#include "esp_timer.h"
#include "esp_wifi.h"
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
  #define SENSOR_GATE_COUNT   9
  #define SENSOR_GATE_WIDTH_M "0.75"
#elif CONFIG_STREETRADAR_SENSOR_LD2420
  #define SENSOR_NAME         "HLK-LD2420"
  #define SENSOR_BAUD         115200
  #define SENSOR_GATE_COUNT   16
  #define SENSOR_GATE_WIDTH_M "0.70"
#else
  #error "No radar sensor selected. Run idf.py menuconfig -> StreetRadar Configuration."
#endif

// ============================================================================
// Wi-Fi AP config
// ============================================================================
#define AP_SSID         "StreetRadar_AP"
#define AP_PASS         ""
#define AP_CHANNEL      1
#define AP_MAX_CONN     4
#define AP_BEACON_MS    100
#define WIFI_TX_POWER   78   // 19.5 dBm in 0.25 dBm units

// ============================================================================
// WebSocket / HTTP server
// ============================================================================
#define MAX_WS_CLIENTS  4
#define HTTP_MAX_OPEN_SOCKETS  5

// ============================================================================
// XIAO ESP32S3 Sense radar UART defaults
// ============================================================================
#define RADAR_UART_PORT  UART_NUM_1
#define RADAR_TXD        CONFIG_STREETRADAR_RADAR_TX_PIN
#define RADAR_RXD        CONFIG_STREETRADAR_RADAR_RX_PIN
#define RADAR_RX_BUF     512

// ============================================================================
// Camera defaults
// ============================================================================
#define CAMERA_XCLK_HZ   20000000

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

#endif

typedef struct {
    uint8_t state;
    uint16_t moving_dist_cm;
    uint8_t moving_energy;
    uint16_t static_dist_cm;
    uint8_t static_energy;
    int64_t updated_us;
} radar_snapshot_t;

typedef struct {
    char buf[320];
    size_t len;
} bcast_t;

static httpd_handle_t server = NULL;
static volatile uint8_t g_sensitivity = 50;
static bool g_camera_ready = false;
static radar_snapshot_t g_radar = {0};

static void sensor_set_sensitivity(uint8_t level);

static bool camera_fb_has_jpeg_soi(const camera_fb_t *fb)
{
    return fb != NULL &&
           fb->len >= 2 &&
           fb->buf[0] == 0xFF &&
           fb->buf[1] == 0xD8;
}

static void update_radar_snapshot(
    uint8_t state,
    uint16_t moving_dist_cm,
    uint8_t moving_energy,
    uint16_t static_dist_cm,
    uint8_t static_energy)
{
    g_radar.state = state;
    g_radar.moving_dist_cm = moving_dist_cm;
    g_radar.moving_energy = moving_energy;
    g_radar.static_dist_cm = static_dist_cm;
    g_radar.static_energy = static_energy;
    g_radar.updated_us = esp_timer_get_time();
}

static const char *camera_frame_size_name(framesize_t size)
{
    switch (size) {
        case FRAMESIZE_QQVGA:
            return "QQVGA";
        case FRAMESIZE_QVGA:
            return "QVGA";
        case FRAMESIZE_VGA:
            return "VGA";
        default:
            return "custom";
    }
}

// ============================================================================
// Power management
// ============================================================================
static void pm_init(void)
{
    esp_pm_config_t pm = {
        .max_freq_mhz = 240,
        .min_freq_mhz = 80,
        .light_sleep_enable = false,
    };
    esp_err_t err = esp_pm_configure(&pm);
    if (err == ESP_OK) {
        ESP_LOGI(TAG, "CPU freq scaling enabled: 80-240 MHz");
    } else {
        ESP_LOGW(TAG, "CONFIG_PM_ENABLE not set; power management disabled");
    }
}

// ============================================================================
// Wi-Fi soft-AP
// ============================================================================
static void wifi_event_handler(void *arg, esp_event_base_t base, int32_t id, void *data)
{
    if (base == WIFI_EVENT && id == WIFI_EVENT_AP_STACONNECTED) {
        wifi_event_ap_staconnected_t *e = data;
        ESP_LOGI(TAG, "Client connected MAC:%02x:%02x:%02x:%02x:%02x:%02x",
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
            .ssid = AP_SSID,
            .ssid_len = strlen(AP_SSID),
            .channel = AP_CHANNEL,
            .password = AP_PASS,
            .max_connection = AP_MAX_CONN,
            .authmode = WIFI_AUTH_OPEN,
            .beacon_interval = AP_BEACON_MS,
        },
    };

    ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_AP));
    ESP_ERROR_CHECK(esp_wifi_set_config(WIFI_IF_AP, &wcfg));
    ESP_ERROR_CHECK(esp_wifi_start());
    ESP_ERROR_CHECK(esp_wifi_set_max_tx_power(WIFI_TX_POWER));

    ESP_LOGI(TAG, "AP started SSID=%s IP=192.168.4.1", AP_SSID);
}

// ============================================================================
// Camera
// ============================================================================
static void camera_init(void)
{
    const bool has_psram = esp_psram_is_initialized();
    const framesize_t frame_size = has_psram ? FRAMESIZE_VGA : FRAMESIZE_QQVGA;
    const int jpeg_quality = has_psram ? CONFIG_STREETRADAR_CAMERA_JPEG_QUALITY : 20;

    camera_config_t config = {
        .pin_pwdn = XIAO_CAM_PIN_PWDN,
        .pin_reset = XIAO_CAM_PIN_RESET,
        .pin_xclk = XIAO_CAM_PIN_XCLK,
        .pin_sccb_sda = XIAO_CAM_PIN_SIOD,
        .pin_sccb_scl = XIAO_CAM_PIN_SIOC,
        .pin_d7 = XIAO_CAM_PIN_Y9,
        .pin_d6 = XIAO_CAM_PIN_Y8,
        .pin_d5 = XIAO_CAM_PIN_Y7,
        .pin_d4 = XIAO_CAM_PIN_Y6,
        .pin_d3 = XIAO_CAM_PIN_Y5,
        .pin_d2 = XIAO_CAM_PIN_Y4,
        .pin_d1 = XIAO_CAM_PIN_Y3,
        .pin_d0 = XIAO_CAM_PIN_Y2,
        .pin_vsync = XIAO_CAM_PIN_VSYNC,
        .pin_href = XIAO_CAM_PIN_HREF,
        .pin_pclk = XIAO_CAM_PIN_PCLK,
        .xclk_freq_hz = CAMERA_XCLK_HZ,
        .ledc_timer = LEDC_TIMER_0,
        .ledc_channel = LEDC_CHANNEL_0,
        .pixel_format = PIXFORMAT_JPEG,
        .frame_size = frame_size,
        .jpeg_quality = jpeg_quality,
        .fb_count = has_psram ? 2 : 1,
        .grab_mode = has_psram ? CAMERA_GRAB_LATEST : CAMERA_GRAB_WHEN_EMPTY,
        .fb_location = has_psram ? CAMERA_FB_IN_PSRAM : CAMERA_FB_IN_DRAM,
    };

    esp_err_t err = esp_camera_init(&config);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "esp_camera_init failed: %s", esp_err_to_name(err));
        return;
    }

    sensor_t *sensor = esp_camera_sensor_get();
    if (sensor != NULL) {
        sensor->set_brightness(sensor, 0);
        sensor->set_saturation(sensor, 0);
        sensor->set_framesize(sensor, frame_size);
    }

    // Discard the first few frames after sensor startup; the OV2640 can emit
    // incomplete JPEG buffers immediately after init, especially in tight DRAM
    // fallback mode when PSRAM is unavailable.
    for (int i = 0; i < 3; i++) {
        camera_fb_t *warmup = esp_camera_fb_get();
        if (warmup != NULL) {
            esp_camera_fb_return(warmup);
        }
        vTaskDelay(pdMS_TO_TICKS(30));
    }

    g_camera_ready = true;
    ESP_LOGI(TAG, "Camera ready: frame=%s jpeg_quality=%d psram=%s",
             camera_frame_size_name(frame_size),
             jpeg_quality,
             has_psram ? "yes" : "no");
}

// ============================================================================
// WebSocket broadcast (queued into httpd task for thread safety)
// ============================================================================
static void broadcast_work(void *arg)
{
    bcast_t *ctx = arg;
    size_t n = MAX_WS_CLIENTS;
    int fds[MAX_WS_CLIENTS];
    if (httpd_get_client_list(server, &n, fds) == ESP_OK) {
        for (size_t i = 0; i < n; i++) {
            if (httpd_ws_get_fd_info(server, fds[i]) != HTTPD_WS_CLIENT_WEBSOCKET) {
                continue;
            }
            httpd_ws_frame_t fr = {
                .type = HTTPD_WS_TYPE_TEXT,
                .payload = (uint8_t *)ctx->buf,
                .len = ctx->len,
                .final = true,
            };
            httpd_ws_send_frame_async(server, fds[i], &fr);
        }
    }
    free(ctx);
}

static void ws_broadcast(const char *data, size_t len)
{
    if (!server || len == 0) {
        return;
    }

    bcast_t *ctx = malloc(sizeof(bcast_t));
    if (ctx == NULL) {
        return;
    }

    const size_t copy_len = len < sizeof(ctx->buf) - 1 ? len : sizeof(ctx->buf) - 1;
    memcpy(ctx->buf, data, copy_len);
    ctx->buf[copy_len] = '\0';
    ctx->len = copy_len;

    if (httpd_queue_work(server, broadcast_work, ctx) != ESP_OK) {
        free(ctx);
    }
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
// HTTP handlers
// ============================================================================
static esp_err_t capture_handler(httpd_req_t *req)
{
    if (!g_camera_ready) {
        httpd_resp_set_status(req, "503 Service Unavailable");
        httpd_resp_sendstr(req, "camera not ready");
        return ESP_OK;
    }

    camera_fb_t *fb = NULL;
    for (int attempt = 0; attempt < 3; attempt++) {
        fb = esp_camera_fb_get();
        if (camera_fb_has_jpeg_soi(fb)) {
            break;
        }
        if (fb != NULL) {
            ESP_LOGW(TAG, "Discarding invalid JPEG frame (attempt %d)", attempt + 1);
            esp_camera_fb_return(fb);
            fb = NULL;
        }
        vTaskDelay(pdMS_TO_TICKS(20));
    }

    if (fb == NULL) {
        httpd_resp_set_status(req, "503 Service Unavailable");
        httpd_resp_sendstr(req, "camera capture failed or invalid jpeg");
        return ESP_OK;
    }

    httpd_resp_set_type(req, "image/jpeg");
    httpd_resp_set_hdr(req, "Cache-Control", "no-store, no-cache, must-revalidate, max-age=0");
    httpd_resp_set_hdr(req, "Pragma", "no-cache");
    httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");

    const esp_err_t err = httpd_resp_send(req, (const char *)fb->buf, fb->len);
    esp_camera_fb_return(fb);
    return err;
}

static esp_err_t stream_handler(httpd_req_t *req)
{
    httpd_resp_set_type(req, "multipart/x-mixed-replace; boundary=frame");
    httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
    httpd_resp_set_hdr(req, "Cache-Control", "no-store");

    char part_hdr[64];
    esp_err_t err = ESP_OK;

    while (err == ESP_OK) {
        camera_fb_t *fb = esp_camera_fb_get();
        if (fb == NULL || !camera_fb_has_jpeg_soi(fb)) {
            if (fb) esp_camera_fb_return(fb);
            vTaskDelay(pdMS_TO_TICKS(10));
            continue;
        }

        int hlen = snprintf(part_hdr, sizeof(part_hdr),
            "Content-Type: image/jpeg\r\nContent-Length: %u\r\n\r\n", fb->len);

        err = httpd_resp_send_chunk(req, "\r\n--frame\r\n", 12);
        if (err == ESP_OK) err = httpd_resp_send_chunk(req, part_hdr, hlen);
        if (err == ESP_OK) err = httpd_resp_send_chunk(req, (const char *)fb->buf, fb->len);
        esp_camera_fb_return(fb);
    }

    return ESP_OK;
}

static esp_err_t health_handler(httpd_req_t *req)
{
    char body[256];
    const int64_t age_ms = g_radar.updated_us > 0
        ? (esp_timer_get_time() - g_radar.updated_us) / 1000
        : -1;

    const int len = snprintf(
        body,
        sizeof(body),
        "{\"board\":\"xiao-esp32s3-sense\",\"sensor\":\"%s\","
        "\"cameraReady\":%s,\"gateCount\":%d,\"gateWidthM\":%s,"
        "\"radar\":{\"state\":%u,\"movingDistCm\":%u,\"staticDistCm\":%u,\"ageMs\":%lld}}",
        SENSOR_NAME,
        g_camera_ready ? "true" : "false",
        SENSOR_GATE_COUNT,
        SENSOR_GATE_WIDTH_M,
        g_radar.state,
        g_radar.moving_dist_cm,
        g_radar.static_dist_cm,
        (long long)age_ms);

    httpd_resp_set_type(req, "application/json");
    httpd_resp_set_hdr(req, "Cache-Control", "no-store");
    return httpd_resp_send(req, body, len);
}

// ============================================================================
// WebSocket handler - receives commands from the Flutter app
// ============================================================================
static esp_err_t ws_handler(httpd_req_t *req)
{
    if (req->method == HTTP_GET) {
        ESP_LOGI(TAG, "WS handshake");
        return ESP_OK;
    }

    httpd_ws_frame_t fr = {.type = HTTPD_WS_TYPE_TEXT};

    esp_err_t err = httpd_ws_recv_frame(req, &fr, 0);
    if (err != ESP_OK || fr.len == 0) {
        return err;
    }

    uint8_t buf[128] = {0};
    if (fr.len >= sizeof(buf)) {
        return ESP_FAIL;
    }

    fr.payload = buf;
    err = httpd_ws_recv_frame(req, &fr, fr.len);
    if (err != ESP_OK) {
        return err;
    }

    buf[fr.len] = '\0';
    ESP_LOGI(TAG, "WS rx: %s", (char *)buf);

    if (strstr((char *)buf, "\"t\":\"s\"") != NULL) {
        char *vp = strstr((char *)buf, "\"v\":");
        if (vp != NULL) {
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
    httpd_config_t cfg = HTTPD_DEFAULT_CONFIG();
    cfg.max_open_sockets = HTTP_MAX_OPEN_SOCKETS;

    if (httpd_start(&server, &cfg) != ESP_OK) {
        ESP_LOGE(TAG, "Failed to start HTTP server");
        return;
    }

    httpd_uri_t ws_uri = {
        .uri = "/ws",
        .method = HTTP_GET,
        .handler = ws_handler,
        .is_websocket = true,
    };

    httpd_uri_t capture_uri = {
        .uri = "/capture.jpg",
        .method = HTTP_GET,
        .handler = capture_handler,
        .is_websocket = false,
    };

    httpd_uri_t stream_uri = {
        .uri = "/stream",
        .method = HTTP_GET,
        .handler = stream_handler,
        .is_websocket = false,
    };

    httpd_uri_t health_uri = {
        .uri = "/health",
        .method = HTTP_GET,
        .handler = health_handler,
        .is_websocket = false,
    };

    httpd_register_uri_handler(server, &ws_uri);
    httpd_register_uri_handler(server, &capture_uri);
    httpd_register_uri_handler(server, &stream_uri);
    httpd_register_uri_handler(server, &health_uri);

    ESP_LOGI(TAG, "HTTP endpoints: ws://192.168.4.1/ws  /stream  /capture.jpg");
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
// LD2410C - sensor init and sensitivity
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2410C

static void sensor_init(void)
{
    ESP_LOGI(TAG, "Enabling LD2410C engineering mode...");
    send_cmd(LD2410_CMD_ENTER_CONF, sizeof(LD2410_CMD_ENTER_CONF));
    send_cmd(LD2410_CMD_ENABLE_ENG, sizeof(LD2410_CMD_ENABLE_ENG));
    send_cmd(LD2410_CMD_EXIT_CONF, sizeof(LD2410_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2410C engineering mode enabled");
}

static void sensor_set_sensitivity(uint8_t level)
{
    const uint8_t thr = (uint8_t)(95u - (level * 90u / 100u));
    uint8_t cmd[] = {
        0xFD,0xFC,0xFB,0xFA,
        0x0E,0x00,              // 14 bytes of data follow
        0x64,0x00,              // command 0x0064: set gate sensitivity
        0xFF,0xFF,0x00,0x00,    // gate index (uint32 LE): 0xFFFF = all gates
        thr, 0x00,0x00,0x00,    // moving energy threshold (uint32 LE)
        thr, 0x00,0x00,0x00,    // static energy threshold (uint32 LE)
        0x04,0x03,0x02,0x01,
    };

    send_cmd(LD2410_CMD_ENTER_CONF, sizeof(LD2410_CMD_ENTER_CONF));
    send_cmd(cmd, sizeof(cmd));
    send_cmd(LD2410_CMD_ENABLE_ENG, sizeof(LD2410_CMD_ENABLE_ENG));
    send_cmd(LD2410_CMD_EXIT_CONF, sizeof(LD2410_CMD_EXIT_CONF));

    ESP_LOGI(TAG, "LD2410C sensitivity %u -> threshold %u", level, thr);
}

static void radar_read_task(void *arg)
{
    uint8_t rx[RADAR_RX_BUF];
    char json[320];
    uint32_t cycles = 0;
    uint32_t rx_total = 0;
    uint32_t frames = 0;

    while (1) {
        int len = uart_read_bytes(RADAR_UART_PORT, rx, sizeof(rx) - 1, pdMS_TO_TICKS(50));
        cycles++;

        if (len <= 0) {
            if (cycles % 143 == 0) {
                ESP_LOGW(TAG, "No UART data after %lu cycles - check radar TX wire to GPIO%d",
                         (unsigned long)cycles, RADAR_RXD);
            }
        } else {
            rx_total += len;
            if (rx_total == (uint32_t)len) {
                ESP_LOGI(TAG, "First UART RX %d bytes: %02x %02x %02x %02x %02x %02x %02x %02x",
                         len,
                         rx[0], rx[1], rx[2], rx[3],
                         len > 4 ? rx[4] : 0,
                         len > 5 ? rx[5] : 0,
                         len > 6 ? rx[6] : 0,
                         len > 7 ? rx[7] : 0);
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

                    uint8_t mg[9];
                    uint8_t sg[9];
                    for (int g = 0; g < 9; g++) {
                        mg[g] = rx[i + 19 + g];
                        sg[g] = rx[i + 28 + g];
                    }

                    update_radar_snapshot(state, m_dist, m_eng, s_dist, s_eng);

                    frames++;
                    if (frames == 1 || frames % 50 == 0) {
                        ESP_LOGI(TAG, "ENG #%lu state=%u md=%u me=%u sd=%u se=%u",
                                 (unsigned long)frames, state, m_dist, m_eng, s_dist, s_eng);
                    }

                    const int n = snprintf(
                        json,
                        sizeof(json),
                        "{\"t\":\"r\",\"gn\":9,"
                        "\"mg\":[%d,%d,%d,%d,%d,%d,%d,%d,%d],"
                        "\"sg\":[%d,%d,%d,%d,%d,%d,%d,%d,%d],"
                        "\"state\":%u,\"md\":%u,\"me\":%u,\"sd\":%u,\"se\":%u}",
                        mg[0], mg[1], mg[2], mg[3], mg[4], mg[5], mg[6], mg[7], mg[8],
                        sg[0], sg[1], sg[2], sg[3], sg[4], sg[5], sg[6], sg[7], sg[8],
                        state, m_dist, m_eng, s_dist, s_eng);

                    ws_broadcast(json, n);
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

                    update_radar_snapshot(state, m_dist, m_eng, s_dist, s_eng);

                    frames++;
                    if (frames == 1 || frames % 50 == 0) {
                        ESP_LOGI(TAG, "BAS #%lu state=%u md=%u me=%u sd=%u se=%u",
                                 (unsigned long)frames, state, m_dist, m_eng, s_dist, s_eng);
                    }

                    const int n = snprintf(
                        json,
                        sizeof(json),
                        "{\"t\":\"r\",\"gn\":9,"
                        "\"mg\":[0,0,0,0,0,0,0,0,0],"
                        "\"sg\":[0,0,0,0,0,0,0,0,0],"
                        "\"state\":%u,\"md\":%u,\"me\":%u,\"sd\":%u,\"se\":%u}",
                        state, m_dist, m_eng, s_dist, s_eng);

                    ws_broadcast(json, n);
                    i += LD2410_BAS_LEN - 1;
                }
            }
        }

        vTaskDelay(pdMS_TO_TICKS(20));
    }
}

#endif

// ============================================================================
// LD2420 - sensor init and sensitivity
// ============================================================================
#if CONFIG_STREETRADAR_SENSOR_LD2420

static void sensor_init(void)
{
    ESP_LOGI(TAG, "Configuring LD2420 engineering mode...");
    send_cmd(LD2420_CMD_ENTER_CONF, sizeof(LD2420_CMD_ENTER_CONF));
    send_cmd(LD2420_CMD_ENG_MODE, sizeof(LD2420_CMD_ENG_MODE));
    send_cmd(LD2420_CMD_EXIT_CONF, sizeof(LD2420_CMD_EXIT_CONF));
    ESP_LOGI(TAG, "LD2420 engineering mode enabled");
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

static void sensor_set_sensitivity(uint8_t level)
{
    const uint16_t thr = (uint16_t)(60000u - (level * 50000u / 100u));

    send_cmd(LD2420_CMD_ENTER_CONF, sizeof(LD2420_CMD_ENTER_CONF));
    for (int g = 0; g < 16; g++) {
        ld2420_write_reg(LD2420_REG_MOVE_BASE + g, thr);
        ld2420_write_reg(LD2420_REG_STILL_BASE + g, thr);
    }
    send_cmd(LD2420_CMD_EXIT_CONF, sizeof(LD2420_CMD_EXIT_CONF));

    ESP_LOGI(TAG, "LD2420 sensitivity %u -> threshold %u", level, thr);
}

static void radar_read_task(void *arg)
{
    uint8_t rx[RADAR_RX_BUF];
    char json[400];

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

                uint8_t g[16];
                for (int k = 0; k < 16; k++) {
                    const uint16_t raw = (uint16_t)(rx[i + 10 + k * 2] | (rx[i + 11 + k * 2] << 8));
                    g[k] = (uint8_t)(raw > 100 ? 100 : raw);
                }

                update_radar_snapshot(state, dist, 0, 0, 0);

                const int n = snprintf(
                    json,
                    sizeof(json),
                    "{\"t\":\"r\",\"gn\":16,"
                    "\"mg\":[%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d],"
                    "\"sg\":[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],"
                    "\"state\":%u,\"md\":%u,\"me\":0,\"sd\":0,\"se\":0}",
                    g[0], g[1], g[2], g[3], g[4], g[5], g[6], g[7],
                    g[8], g[9], g[10], g[11], g[12], g[13], g[14], g[15],
                    state, dist);

                ws_broadcast(json, n);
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

    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());

    pm_init();
    wifi_init_softap();
    camera_init();
    start_webserver();

    radar_uart_init();
    sensor_init();
    sensor_set_sensitivity(g_sensitivity);

    xTaskCreate(radar_read_task, "radar", 4096, NULL, 5, NULL);

    ESP_LOGI(TAG,
             "Ready board=XIAO ESP32S3 Sense sensor=%s ap=%s ws://192.168.4.1/ws http://192.168.4.1/capture.jpg",
             SENSOR_NAME,
             AP_SSID);
}
