# StreetRadar – Setup & Build Guide

## Project structure

```
hardware/       ESP32-WROOM C firmware (ESP-IDF)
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
Pins can be changed under **StreetRadar Configuration** in `idf.py menuconfig`.

## 2. Build the ESP32 firmware

Install and activate ESP-IDF 5.5 or newer, then run:

```bash
cd hardware
idf.py set-target esp32
idf.py build
```

The default configuration enables NimBLE, uses a 2 MB flash layout, and does
not build the legacy camera components still present in the tree.

## 3. Flash and monitor

Connect an ESP32-WROOM USB-UART adapter and run:

```bash
idf.py -p /dev/ttyUSB0 flash monitor
```

On Windows, replace `/dev/ttyUSB0` with a port such as `COM3`. To enter manual
download mode, hold BOOT (GPIO0 low), tap EN/RESET, then release BOOT. Exit the
monitor with **Ctrl + ]**.

Expected startup messages include:

```text
StreetRadar LD2451 (ESP32-WROOM) starting
Radar UART2 ready: baud=115200 tx=17 rx=16
LD2451 config session complete
BLE advertising as StreetRadar
```

If no frames arrive after roughly 30 seconds, verify the crossed TX/RX wiring,
the shared ground, and the LD2451 5 V supply.

## 4. BLE protocol

The device advertises as `StreetRadar` with:

- Service UUID: `12345678-9abc-def0-3412-7856f0debc9a`
- Read/notify characteristic UUID: `abcdef01-2345-6789-cdab-01ef89674523`
- Update interval: 100 ms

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

## Quick reference

| Task | Command |
|---|---|
| Configure pins | `idf.py menuconfig` |
| Build firmware | `idf.py build` |
| Flash firmware | `idf.py -p PORT flash` |
| Flash and monitor | `idf.py -p PORT flash monitor` |
| Test C protocol core | `cc -std=c11 -Wall -Wextra -Werror -pedantic -Ihardware/main hardware/main/ld2451.c hardware/tests/test_ld2451.c -o /tmp/test_ld2451 && /tmp/test_ld2451` |
| Run Flutter app | `cd streetradar && flutter run` |
