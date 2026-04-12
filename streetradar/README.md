# StreetRadar Mobile App

StreetRadar now assumes a `XIAO ESP32S3 Sense` board running the companion
firmware in `../hardware`.

## End-to-end flow

1. The ESP32-S3 Sense hosts `StreetRadar_AP`, streams radar telemetry over
   `ws://192.168.4.1/ws`, and serves JPEG snapshots from
   `http://192.168.4.1/capture.jpg`.
2. The Flutter app joins the ESP32 access point, binds network traffic to that
   Wi-Fi link, and keeps the radar WebSocket open.
3. The Detect tab repeatedly pulls JPEG frames from the ESP32 camera, runs
   `ultralytics_yolo` locally on the phone using
   `assets/yolo/model16.tflite`, then fuses the strongest central detection
   with radar distance when radar data is available.
4. Alerts are generated from object class plus fused distance. Radar-backed
   detections take priority; calibrated vision-only estimates remain as a
   fallback for unmatched objects.

## Mobile setup

```bash
flutter pub get
flutter run
```

The app bundles `assets/yolo/model16.tflite`, so no extra model download step
is required after cloning this workspace.

## Firmware setup

```bash
cd ../hardware
idf.py -B build-s3 set-target esp32s3 build
idf.py -B build-s3 flash
```

Default radar UART pins for the XIAO board are:

- TX: GPIO43
- RX: GPIO44

Change them in `idf.py menuconfig -> StreetRadar Configuration` if your radar
is wired differently.
