#include <Arduino.h>
#include <NimBLEDevice.h>
#include "config.h"
#include "ld2451.h"

struct Connection {
    uint16_t handle;
    uint16_t mtu;
    bool subscribed;
};

static HardwareSerial radar(2);
static ld2451_parser_t parser;
static ld2451_snapshot_t latestSnapshot;
static NimBLECharacteristic* radarCharacteristic;
static SemaphoreHandle_t connectionMutex;
static Connection connections[MAX_CONNECTIONS];
static size_t connectionCount;
static uint32_t lastUpdate, lastWarning, frames;

static Connection* findConnection(uint16_t handle) {
    for (size_t i = 0; i < connectionCount; ++i) {
        if (connections[i].handle == handle) return &connections[i];
    }
    return nullptr;
}

class ServerCallbacks : public NimBLEServerCallbacks {
    void onConnect(NimBLEServer* server, NimBLEConnInfo& info) override {
        xSemaphoreTake(connectionMutex, portMAX_DELAY);
        bool accepted = connectionCount < MAX_CONNECTIONS;
        if (accepted) connections[connectionCount++] = {info.getConnHandle(), info.getMTU(), false};
        bool hasRoom = connectionCount < MAX_CONNECTIONS;
        xSemaphoreGive(connectionMutex);
        if (!accepted) {
            server->disconnect(info.getConnHandle());
            return;
        }
        Serial.printf("BLE connect: conn=%u\n", info.getConnHandle());
        if (hasRoom) NimBLEDevice::startAdvertising();
    }
    void onDisconnect(NimBLEServer*, NimBLEConnInfo& info, int reason) override {
        xSemaphoreTake(connectionMutex, portMAX_DELAY);
        for (size_t i = 0; i < connectionCount; ++i) {
            if (connections[i].handle == info.getConnHandle()) {
                connections[i] = connections[--connectionCount];
                break;
            }
        }
        xSemaphoreGive(connectionMutex);
        Serial.printf("BLE disconnect: conn=%u reason=%d\n", info.getConnHandle(), reason);
        NimBLEDevice::startAdvertising();
    }
    void onMTUChange(uint16_t mtu, NimBLEConnInfo& info) override {
        xSemaphoreTake(connectionMutex, portMAX_DELAY);
        Connection* connection = findConnection(info.getConnHandle());
        if (connection) connection->mtu = mtu;
        xSemaphoreGive(connectionMutex);
        Serial.printf("MTU update: conn=%u mtu=%u\n", info.getConnHandle(), mtu);
    }
};

class CharacteristicCallbacks : public NimBLECharacteristicCallbacks {
    void onSubscribe(NimBLECharacteristic*, NimBLEConnInfo& info, uint16_t value) override {
        xSemaphoreTake(connectionMutex, portMAX_DELAY);
        Connection* connection = findConnection(info.getConnHandle());
        if (connection) {
            connection->subscribed = (value & 1) != 0;
            connection->mtu = info.getMTU();
        }
        xSemaphoreGive(connectionMutex);
    }
};

static ServerCallbacks serverCallbacks;
static CharacteristicCallbacks characteristicCallbacks;

static void sendRadarCommand(const uint8_t* command, size_t length) {
    if (radar.write(command, length) != length) Serial.println("Short radar UART command write");
    radar.flush();
    delay(120);
}

static void publishSnapshot() {
    char json[BLE_MAX_PAYLOAD];
    int length = ld2451_format_json(&latestSnapshot, json, sizeof(json));
    if (length < 0) {
        Serial.println("Radar JSON exceeds BLE buffer");
        return;
    }
    radarCharacteristic->setValue(reinterpret_cast<const uint8_t*>(json), length);
    Connection peers[MAX_CONNECTIONS];
    xSemaphoreTake(connectionMutex, portMAX_DELAY);
    size_t count = connectionCount;
    memcpy(peers, connections, count * sizeof(Connection));
    xSemaphoreGive(connectionMutex);
    for (size_t i = 0; i < count; ++i) {
        // The phone expects complete JSON, so wait for sufficient negotiated MTU.
        if (peers[i].subscribed && peers[i].mtu > 3 && length <= peers[i].mtu - 3) {
            radarCharacteristic->notify(reinterpret_cast<const uint8_t*>(json), length, peers[i].handle);
        }
    }
}

void setup() {
    Serial.begin(115200);
    Serial.println("StreetRadar LD2451 (ESP32-WROOM Arduino) starting");
    connectionMutex = xSemaphoreCreateMutex();
    if (!connectionMutex) {
        Serial.println("Could not allocate BLE connection mutex");
        while (true) delay(1000);
    }
    ld2451_parser_init(&parser);
    radar.setRxBufferSize(1024);
    radar.begin(LD2451_BAUD_RATE, SERIAL_8N1, RADAR_RX_PIN, RADAR_TX_PIN);
    Serial.printf("Radar UART2 ready: baud=%d tx=%d rx=%d\n", LD2451_BAUD_RATE, RADAR_TX_PIN, RADAR_RX_PIN);
    sendRadarCommand(LD2451_CMD_ENABLE_CONFIG, LD2451_CMD_ENABLE_CONFIG_LEN);
    sendRadarCommand(LD2451_CMD_SET_DETECTION, LD2451_CMD_SET_DETECTION_LEN);
    sendRadarCommand(LD2451_CMD_SET_SENSITIVITY, LD2451_CMD_SET_SENSITIVITY_LEN);
    sendRadarCommand(LD2451_CMD_END_CONFIG, LD2451_CMD_END_CONFIG_LEN);
    // Ignore command replies; the parser resynchronizes on radar data headers.
    Serial.println("LD2451 config session complete");
    NimBLEDevice::init(DEVICE_NAME);
    NimBLEDevice::setMTU(BLE_PREFERRED_MTU);
    NimBLEServer* server = NimBLEDevice::createServer();
    server->setCallbacks(&serverCallbacks);
    server->advertiseOnDisconnect(false);
    NimBLEService* service = server->createService(SERVICE_UUID);
    radarCharacteristic = service->createCharacteristic(
        CHARACTERISTIC_UUID, NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY, BLE_MAX_PAYLOAD);
    radarCharacteristic->setCallbacks(&characteristicCallbacks);
    publishSnapshot();
    service->start();
    NimBLEAdvertising* advertising = NimBLEDevice::getAdvertising();
    advertising->addServiceUUID(SERVICE_UUID);
    NimBLEAdvertisementData scanResponse;
    scanResponse.setName(DEVICE_NAME);
    advertising->setScanResponseData(scanResponse);
    advertising->enableScanResponse(true);
    if (advertising->start()) Serial.println("BLE advertising as StreetRadar");
    else Serial.println("BLE advertising failed");
    lastUpdate = lastWarning = millis();
}

void loop() {
    uint8_t chunk[128];
    size_t count = 0;
    // Bound UART work so continuous traffic cannot starve BLE publishing.
    while (count < sizeof(chunk) && radar.available() > 0) {
        int byte = radar.read();
        if (byte < 0) break;
        chunk[count++] = static_cast<uint8_t>(byte);
    }
    if (count) {
        ld2451_snapshot_t snapshots[LD2451_MAX_SNAPSHOTS_PER_PUSH];
        size_t produced = ld2451_parser_push(&parser, chunk, count, snapshots, LD2451_MAX_SNAPSHOTS_PER_PUSH);
        for (size_t i = 0; i < produced; ++i) {
            latestSnapshot = snapshots[i];
            if (++frames % 50 == 1) Serial.printf("LD2451 frame #%lu: alarm=%d n=%u\n",
                static_cast<unsigned long>(frames), latestSnapshot.alarm, static_cast<unsigned>(latestSnapshot.target_count));
        }
    }
    uint32_t now = millis();
    if (now - lastUpdate >= UPDATE_INTERVAL_MS) {
        lastUpdate = now;
        publishSnapshot();
    }
    if (frames == 0 && now - lastWarning >= 30000) {
        lastWarning = now;
        Serial.println("No LD2451 frames yet: check crossed TX/RX, 5V supply and shared GND");
    }
    delay(1);
}
