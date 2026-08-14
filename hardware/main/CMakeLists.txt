idf_component_register(
    SRCS "streetradar.c" "ld2451.c"
    INCLUDE_DIRS "."
    REQUIRES
        esp_driver_uart
        bt
        nvs_flash
        esp_timer
)
