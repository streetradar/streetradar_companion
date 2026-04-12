idf_component_register(
    SRCS "streetradar.c"
    INCLUDE_DIRS "."
    REQUIRES
        esp_driver_uart
        esp_driver_gpio
        esp_driver_ledc
        esp_wifi
        esp_http_server
        nvs_flash
        esp_netif
        esp_event
        esp_pm
        esp_psram
        esp_timer
)
