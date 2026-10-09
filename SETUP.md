# StreetRadar – Setup & Build Guide

## Project structure

```
hardware/arduino/StreetRadar/  ESP32-WROOM Arduino firmware
hardware/main/                 Legacy ESP-IDF entry point (shared radar core)
streetradar/    Flutter mobile app
```

## 1. Hardware and wiring

The firmware targets a classic ESP32-WROOM and an HLK-LD2451 vehicle radar.
The radar UART is 115200 baud, 8 data bits, no parity, and 1 stop bit.

| Signal | Connection |
|---|---|
| ESP32 GPIO17 (UART2 TX) | LD2451 RX |
| ESP32 GPIO16 (UART2 RX) | LD2451 TX |
| 5 V (at least 300 mA) | LD2451 VCC |
| GND | LD2451 GND |

The LD2451 UART pins use 3.3 V logic even though the module itself requires a
5 V supply. GPIO1 and GPIO3 remain available for the programming/monitor UART.
Pins can be changed in `hardware/arduino/StreetRadar/config.h`.

## 2. Build the Arduino firmware

Install Arduino IDE 2, then:

1. Add `https://espressif.github.io/arduino-esp32/package_esp32_index.json`
   to **Preferences → Additional Boards Manager URLs**.
2. Install **esp32 by Espressif Systems** version **3.3.12** in Boards Manager.
3. Install **NimBLE-Arduino by h2zero** version **2.5.1** in Library Manager.
4. Open `hardware/arduino/StreetRadar/StreetRadar.ino`.
5. Select **ESP32 Dev Module**, your serial port, and the board's actual flash
   size (typically 4 MB for ESP32-WROOM development boards). Click **Verify**.

The sketch folder is self-contained and can be copied into your Arduino
sketchbook. `ld2451.c` remains portable C; its header supports C++ linkage.
The ESP-IDF entry point and host tests use this same protocol implementation.
No camera libraries or changes to the Flutter app are required.

For Arduino CLI:

```bash
arduino-cli core update-index --additional-urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
arduino-cli core install esp32:esp32@3.3.12 --additional-urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
arduino-cli lib install 'NimBLE-Arduino@2.5.1'
arduino-cli compile --fqbn esp32:esp32:esp32 hardware/arduino/StreetRadar
```

## 3. Upload and monitor

Click **Upload** in Arduino IDE, then open Serial Monitor at **115200 baud**.
Alternatively:

```bash
arduino-cli upload --fqbn esp32:esp32:esp32 -p /dev/ttyUSB0 hardware/arduino/StreetRadar
arduino-cli monitor -p /dev/ttyUSB0 --config baudrate=115200
```

On Windows, use a port such as `COM3`. To enter manual download mode, hold
BOOT (GPIO0 low), tap EN/RESET, then release BOOT.

Expected startup messages include:

```text
StreetRadar LD2451 (ESP32-WROOM Arduino) starting
Radar UART2 ready: baud=115200 tx=17 rx=16
LD2451 config session complete
BLE advertising as StreetRadar
```

If no frames arrive after roughly 30 seconds, verify the crossed TX/RX wiring,
the shared ground, and the LD2451 5 V supply. Configuration commands are sent
with the existing timings; their acknowledgments are not validated.

The original ESP-IDF build remains available with ESP-IDF 5.5 or newer:
`cd hardware`, `idf.py set-target esp32`, then `idf.py build flash monitor`.
Its pin settings remain in `idf.py menuconfig`.

## 4. BLE protocol

The device advertises as `StreetRadar` with:

- Service UUID: `12345678-9abc-def0-3412-7856f0debc9a`
- Read/notify characteristic UUID: `abcdef01-2345-6789-cdab-01ef89674523`
- Update interval: 100 ms
- Preferred MTU: 512; notifications are sent only when the entire JSON fits
  within the peer’s negotiated MTU minus 3 bytes
- Up to two simultaneous clients, with advertising restarted after disconnect

Vehicle snapshots use this JSON schema:

```json
{"t":"v","alarm":1,"n":1,"tg":[{"a":10,"d":40,"dir":0,"v":60,"snr":21}]}
```

`dir` is `0` for approaching and `1` for receding. Distance is metres, speed is
km/h, and angle is degrees relative to the radar.

## 5. Flutter app

From the app directory:

```bash
cd streetradar
flutter pub get
flutter run
```

Use a physical phone with Bluetooth enabled and grant the Bluetooth permissions
requested by the app. For a release APK, run `flutter build apk --release`.

## Protocol tests

Run the existing host tests against the shared C protocol core:

```bash
cc -std=c11 -Wall -Wextra -Werror -pedantic -Ihardware/main hardware/main/ld2451.c hardware/tests/test_ld2451.c -o /tmp/test_ld2451
/tmp/test_ld2451
```
