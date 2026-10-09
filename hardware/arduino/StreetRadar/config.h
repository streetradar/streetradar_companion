#pragma once
#include <Arduino.h>

// ESP32-WROOM UART2: TX -> LD2451 RX, RX <- LD2451 TX.
constexpr int RADAR_TX_PIN = 17;
constexpr int RADAR_RX_PIN = 16;
constexpr uint32_t UPDATE_INTERVAL_MS = 100;
constexpr size_t MAX_CONNECTIONS = 2;
constexpr size_t BLE_MAX_PAYLOAD = 512;
constexpr uint16_t BLE_PREFERRED_MTU = 512;
constexpr const char* DEVICE_NAME = "StreetRadar";
constexpr const char* SERVICE_UUID = "12345678-9abc-def0-3412-7856f0debc9a";
constexpr const char* CHARACTERISTIC_UUID = "abcdef01-2345-6789-cdab-01ef89674523";
