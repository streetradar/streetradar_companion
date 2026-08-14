# StreetRadar LD2451 — ESP32-WROOM (Rust)
#
# Scaffolded with:
#   cargo generate --git https://github.com/esp-rs/esp-idf-template.git cargo
#   MCU=esp32, ESP-IDF=v5.5.3, installdir=workspace
#
# Layout
# ------
#   ld2451/     #![no_std] UART protocol (host-testable)
#   src/        ESP-IDF firmware (BLE + UART bridge)
#
# Build / flash
# -------------
#   . $HOME/export-esp.sh
#   cd hardware-rust
#   cargo build --release
#   cargo run --release          # espflash + monitor
#
# Flash troubleshooting (ESP32-WROOM on /dev/ttyUSB0)
# -------------------------------------------------
# 1. Wiring for USB-UART (programming), separate from LD2451 UART2 (GPIO16/17):
#      USB-TX  → ESP32 U0RXD (GPIO3)
#      USB-RX  ← ESP32 U0TXD (GPIO1)
#      GND     ↔ GND
# 2. Enter download mode: hold BOOT (GPIO0 low), tap EN/RESET, release BOOT.
# 3. If auto-reset fails:
#      espflash flash --before no-reset --chip esp32 --flash-size 2mb --baud 460800 \
#        target/xtensa-esp32-espidf/release/streetradar-ld2451
# 4. "Secure Download Mode" / ReadReg timeout → add --no-stub --baud 115200 (slower but reliable).
# 5. "serial TX path seems to be down" → swap TX/RX, try another cable/port, check 3.3V.
#
# Protocol unit tests (host — override the ESP target from `.cargo/config.toml`):
#   cargo +stable test --manifest-path ld2451/Cargo.toml --target x86_64-unknown-linux-gnu
#
# Wiring (ESP32-WROOM UART2)
# -------------------------
#   ESP32 GPIO17 (TX) → LD2451 RX
#   ESP32 GPIO16 (RX) ← LD2451 TX
#   LD2451 VCC        → 5 V (≥300 mA)
#   GND               → GND
#   UART 3.3 V TTL @ 115200 8N1
#
# BLE JSON (`t:"v"`)
# ------------------
#   {"t":"v","alarm":1,"n":1,"tg":[{"a":10,"d":40,"dir":0,"v":60,"snr":21}]}
