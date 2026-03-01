# StreetRadar – Setup & Build Guide

## Project structure

```
streetradar/
  hardware/       ESP32 firmware  (ESP-IDF v5.5.3)
  streetradar/    Flutter mobile app
  SETUP.md        this file
```

---

## Prerequisites

### Firmware
| Tool | Version | Notes |
|------|---------|-------|
| ESP-IDF | v5.5.3 | Installed at `C:\Espressif\frameworks\esp-idf-v5.5.3` |
| Python | 3.11 | Bundled with ESP-IDF installer |
| USB driver | CP210x or CH340 | Depends on your ESP32 dev board |

### Mobile app
| Tool | Notes |
|------|-------|
| Flutter SDK | 3.x – install from flutter.dev |
| Android Studio | For Android SDK & emulator |
| Android device | API 26+ (Android 8) recommended, physical device required for Wi-Fi |

---

## 1 – ESP32 Firmware

### 1a. Open the ESP-IDF terminal

**Windows** – open the **ESP-IDF 5.5 CMD** shortcut that was installed with ESP-IDF,
or run in any terminal:
```cmd
C:\Espressif\frameworks\esp-idf-v5.5.3\export.bat
```

Then navigate to the firmware directory:
```cmd
cd C:\Espressif\frameworks\esp-idf-v5.5.3\streetradar\hardware
```

---

### 1b. Configure the sensor

Two ways to choose between **HLK-LD2410C** and **HLK-LD2420**:

#### Option A – interactive menu (recommended first time)
```cmd
idf.py menuconfig
```
Navigate to **StreetRadar Configuration → Radar sensor model** and select your sensor.
Save with **S**, then exit with **Q**.

#### Option B – edit `sdkconfig` directly (fastest)
Open `hardware/sdkconfig` in any text editor and find the last few lines.
For **LD2410C** (default):
```
CONFIG_STREETRADAR_SENSOR_LD2410C=y
# CONFIG_STREETRADAR_SENSOR_LD2420 is not set
```
For **LD2420** – swap the two lines:
```
# CONFIG_STREETRADAR_SENSOR_LD2410C is not set
CONFIG_STREETRADAR_SENSOR_LD2420=y
```
No reconfigure step needed – just build.

#### Option C – sdkconfig.defaults (for a clean build)
Edit `hardware/sdkconfig.defaults` and set the desired sensor, then:
```cmd
idf.py fullclean
idf.py reconfigure
idf.py build
```

---

### 1c. Build

```cmd
idf.py build
```

A successful build ends with:
```
Project build complete. To flash, run:
  idf.py flash
```

---

### 1d. Flash to the ESP32

Connect the ESP32 via USB, then:
```cmd
idf.py flash
```

To specify a COM port explicitly (replace `COM3` with your port):
```cmd
idf.py -p COM3 flash
```

To find your COM port: Device Manager → Ports (COM & LPT).

---

### 1e. Monitor serial output

```cmd
idf.py monitor
```
Or combined flash + monitor in one step:
```cmd
idf.py flash monitor
```

Exit the monitor with **Ctrl + ]**.

Expected output on successful boot:
```
I (559) StreetRadar: CPU freq scaling enabled: 80-160 MHz
I (629) StreetRadar: AP started  SSID=StreetRadar_AP  IP=192.168.4.1
I (639) StreetRadar: WS server: ws://192.168.4.1/ws
I (729) StreetRadar: Ready  sensor=HLK-LD2410C  AP=StreetRadar_AP  ws://192.168.4.1/ws
```

---

### 1f. Enable power management (fixes overheating)

If the monitor shows:
```
W StreetRadar: CONFIG_PM_ENABLE not set – add to sdkconfig.defaults and rebuild.
```

Run once to apply the setting from `sdkconfig.defaults`:
```cmd
idf.py reconfigure
idf.py build
idf.py flash
```

---

## 2 – Flutter Mobile App

### 2a. Install dependencies

From the `streetradar/streetradar/` directory:
```bash
flutter pub get
```

---

### 2b. Run on a physical Android device

> **Physical device required** – the Wi-Fi connection to the ESP32 hotspot does not
> work on emulators.

1. Enable **Developer Options** on your Android phone.
2. Enable **USB Debugging**.
3. Connect via USB and accept the debugging prompt.
4. Verify Flutter can see the device:
   ```bash
   flutter devices
   ```
5. Run the app:
   ```bash
   flutter run
   ```

The first run asks for **Location permission** – grant it.
Android requires location access to connect to Wi-Fi networks programmatically.

---

### 2c. Build a release APK

```bash
flutter build apk --release
```

Output: `build/app/outputs/flutter-apk/app-release.apk`

Install directly on a device:
```bash
flutter install
```

---

### 2d. Connection flow in the app

1. Power on the ESP32.
2. Open **StreetRadar** on your phone.
3. On the **Home** screen, tap **Connect**.
4. The app will:
   - Connect the phone's Wi-Fi to `StreetRadar_AP` (no password)
   - Open a WebSocket to `ws://192.168.4.1/ws`
   - Begin streaming radar data
5. Switch to the **Radar** tab to see the live view.
6. Use the **Sensitivity** slider to adjust detection threshold.
   The setting is sent to the sensor in real time.

---

## 3 – Sensor wiring

Both sensors use the same pins on the ESP32:

| Signal | ESP32 pin |
|--------|-----------|
| TXD (ESP32 → sensor RX) | GPIO 17 |
| RXD (sensor TX → ESP32) | GPIO 16 |
| VCC | 3.3 V |
| GND | GND |

---

## 4 – Quick reference

| Task | Command |
|------|---------|
| Configure sensor | `idf.py menuconfig` |
| Build firmware | `idf.py build` |
| Flash firmware | `idf.py -p COM3 flash` |
| Monitor serial | `idf.py monitor` |
| Flash + monitor | `idf.py -p COM3 flash monitor` |
| Full clean rebuild | `idf.py fullclean && idf.py build` |
| Install Flutter deps | `flutter pub get` |
| Run app (debug) | `flutter run` |
| Build release APK | `flutter build apk --release` |
