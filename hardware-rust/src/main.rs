//! StreetRadar LD2451 — ESP32-WROOM BLE bridge.
//!
//! UART2 ↔ HLK-LD2451 (115200) → parse vehicle targets → BLE GATT notify JSON.
//! Protocol core: `ld2451` (`#![no_std]`).
//!
//! Default pins follow SETUP.md for classic ESP32-WROOM (UART2):
//!   TX = GPIO17 → module RX,  RX = GPIO16 ← module TX.
//! Module VCC must be **5 V** (≥300 mA); UART IO is 3.3 V.

#![allow(unknown_lints)]
#![allow(unexpected_cfgs)]

use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use enumset::enum_set;
use esp_idf_svc::bt::ble::gap::{AdvConfiguration, BleGapEvent, EspBleGap};
use esp_idf_svc::bt::ble::gatt::server::{ConnectionId, EspGatts, GattsEvent, TransferId};
use esp_idf_svc::bt::ble::gatt::{
    AutoResponse, GattCharacteristic, GattDescriptor, GattId, GattInterface, GattResponse,
    GattServiceId, GattStatus, Handle, Permission, Property,
};
use esp_idf_svc::bt::{BdAddr, Ble, BtDriver, BtStatus, BtUuid};
use esp_idf_svc::hal::delay::{FreeRtos, TickType};
use esp_idf_svc::hal::gpio::AnyIOPin;
use esp_idf_svc::hal::peripherals::Peripherals;
use esp_idf_svc::hal::uart::{config::Config as UartConfig, UartDriver};
use esp_idf_svc::hal::units::Hertz;
use esp_idf_svc::log::EspLogger;
use esp_idf_svc::nvs::EspDefaultNvsPartition;
use esp_idf_svc::sys::{EspError, ESP_ERR_TIMEOUT, ESP_FAIL};
use heapless::String as HString;
use ld2451::{
    cmd_enable_config, cmd_end_config, cmd_set_detection, cmd_set_sensitivity, format_json,
    DetectionConfig, FrameParser, SensitivityConfig, Snapshot, BAUD_RATE,
};
use log::{info, warn};

const DEVICE_NAME: &str = "StreetRadar";

/// Canonical service UUID `12345678-9abc-def0-3412-7856f0debc9a`
const SERVICE_UUID: u128 = 0x1234_5678_9abc_def0_3412_7856_f0de_bc9a;

/// Canonical characteristic UUID `abcdef01-2345-6789-cdab-01ef89674523`
const CHAR_UUID: u128 = 0xabcdef01_2345_6789_cdab_01ef_8967_4523;

const APP_ID: u16 = 0;
const MAX_CONNECTIONS: usize = 2;
const BLE_MAX_PAYLOAD: usize = 256;

/// ESP32-WROOM UART2 (matches SETUP.md). Avoid GPIO1/3 — those are UART0 / USB-UART.
const RADAR_TX_GPIO: u8 = 17;
const RADAR_RX_GPIO: u8 = 16;

fn main() -> anyhow::Result<()> {
    esp_idf_svc::sys::link_patches();
    EspLogger::initialize_default();

    info!("StreetRadar LD2451 (ESP32-WROOM) starting");

    let peripherals = Peripherals::take()?;
    let nvs = EspDefaultNvsPartition::take()?;

    let uart_config = UartConfig::new().baudrate(Hertz(BAUD_RATE));
    let uart = UartDriver::new(
        peripherals.uart2,
        unsafe { AnyIOPin::steal(RADAR_TX_GPIO) },
        unsafe { AnyIOPin::steal(RADAR_RX_GPIO) },
        Option::<AnyIOPin>::None,
        Option::<AnyIOPin>::None,
        &uart_config,
    )?;

    configure_ld2451(&uart)?;

    let snapshot = Arc::new(Mutex::new(Snapshot::empty()));
    let snapshot_uart = snapshot.clone();

    thread::Builder::new()
        .name("radar-uart".into())
        .stack_size(8 * 1024)
        .spawn(move || radar_uart_loop(uart, snapshot_uart))?;

    let bt = Arc::new(BtDriver::new(peripherals.modem, Some(nvs))?);
    let server = RadarBleServer::new(
        Arc::new(EspBleGap::new(bt.clone())?),
        Arc::new(EspGatts::new(bt.clone())?),
        snapshot.clone(),
    );

    let gap_server = server.clone();
    server.gap.subscribe(move |event| {
        gap_server.check_esp_status(gap_server.on_gap_event(event));
    })?;

    let gatts_server = server.clone();
    server.gatts.subscribe(move |(gatt_if, event)| {
        gatts_server.check_esp_status(gatts_server.on_gatts_event(gatt_if, event));
    })?;

    server.gatts.register_app(APP_ID)?;
    info!("BLE GATT app registered — advertising as {DEVICE_NAME}");

    loop {
        let _ = server.notify_snapshot();
        FreeRtos::delay_ms(100);
    }
}

fn configure_ld2451(uart: &UartDriver<'_>) -> anyhow::Result<()> {
    info!("Configuring HLK-LD2451 (max 100 m, both dirs, min 5 km/h)");
    let cmds = [
        cmd_enable_config(),
        cmd_set_detection(DetectionConfig::default()),
        cmd_set_sensitivity(SensitivityConfig::default()),
        cmd_end_config(),
    ];
    for cmd in cmds {
        uart.write(cmd.as_slice())?;
        FreeRtos::delay_ms(120);
    }
    let mut drain = [0u8; 64];
    let _ = uart.read(&mut drain, TickType::new_millis(50).0);
    info!("LD2451 config session complete");
    Ok(())
}

fn radar_uart_loop(uart: UartDriver<'static>, snapshot: Arc<Mutex<Snapshot>>) {
    let mut parser = FrameParser::new();
    let mut chunk = [0u8; 128];
    let mut frames: u32 = 0;
    let mut idle_timeouts: u32 = 0;

    loop {
        match uart.read(&mut chunk, TickType::new_millis(100).0) {
            Ok(n) if n > 0 => {
                idle_timeouts = 0;
                let snaps = parser.push(&chunk[..n]);
                for snap in snaps {
                    frames = frames.wrapping_add(1);
                    if frames % 50 == 1 {
                        info!(
                            "LD2451 frame #{frames}: alarm={} n={}",
                            snap.alarm,
                            snap.target_count()
                        );
                    }
                    if let Ok(mut guard) = snapshot.lock() {
                        *guard = snap;
                    }
                }
            }
            Ok(_) => {
                idle_timeouts = idle_timeouts.saturating_add(1);
                if frames == 0 && idle_timeouts == 300 {
                    warn!(
                        "No LD2451 UART data yet — check GPIO17→RX, GPIO16←TX, 5V, GND"
                    );
                    idle_timeouts = 0;
                }
            }
            Err(e) if e.code() == ESP_ERR_TIMEOUT => {
                idle_timeouts = idle_timeouts.saturating_add(1);
                if frames == 0 && idle_timeouts == 300 {
                    warn!(
                        "No LD2451 UART data yet — check GPIO17→RX, GPIO16←TX, 5V, GND"
                    );
                    idle_timeouts = 0;
                }
            }
            Err(e) => {
                warn!("UART read error: {e:?}");
                thread::sleep(Duration::from_millis(20));
            }
        }
    }
}

type ExBtDriver = BtDriver<'static, Ble>;
type ExEspBleGap = Arc<EspBleGap<'static, Ble, Arc<ExBtDriver>>>;
type ExEspGatts = Arc<EspGatts<'static, Ble, Arc<ExBtDriver>>>;

#[derive(Debug, Clone)]
struct Connection {
    peer: BdAddr,
    conn_id: Handle,
    subscribed: bool,
    mtu: Option<u16>,
}

struct BleState {
    gatt_if: Option<GattInterface>,
    service_handle: Option<Handle>,
    char_handle: Option<Handle>,
    cccd_handle: Option<Handle>,
    connections: heapless::Vec<Connection, MAX_CONNECTIONS>,
    response: GattResponse,
}

impl Default for BleState {
    fn default() -> Self {
        Self {
            gatt_if: None,
            service_handle: None,
            char_handle: None,
            cccd_handle: None,
            connections: heapless::Vec::new(),
            response: GattResponse::default(),
        }
    }
}

#[derive(Clone)]
struct RadarBleServer {
    gap: ExEspBleGap,
    gatts: ExEspGatts,
    state: Arc<Mutex<BleState>>,
    snapshot: Arc<Mutex<Snapshot>>,
    last_json: Arc<Mutex<HString<BLE_MAX_PAYLOAD>>>,
}

impl RadarBleServer {
    fn new(gap: ExEspBleGap, gatts: ExEspGatts, snapshot: Arc<Mutex<Snapshot>>) -> Self {
        Self {
            gap,
            gatts,
            state: Arc::new(Mutex::new(BleState::default())),
            snapshot,
            last_json: Arc::new(Mutex::new(HString::new())),
        }
    }

    fn notify_snapshot(&self) -> Result<(), EspError> {
        let snap = self
            .snapshot
            .lock()
            .map_err(|_| EspError::from_infallible::<ESP_FAIL>())?
            .clone();
        let json: HString<BLE_MAX_PAYLOAD> =
            format_json(&snap).map_err(|_| EspError::from_infallible::<ESP_FAIL>())?;

        if let Ok(mut last) = self.last_json.lock() {
            *last = json.clone();
        }

        let state = self
            .state
            .lock()
            .map_err(|_| EspError::from_infallible::<ESP_FAIL>())?;
        let Some(gatt_if) = state.gatt_if else {
            return Ok(());
        };
        let Some(char_handle) = state.char_handle else {
            return Ok(());
        };

        for conn in state.connections.iter() {
            if !conn.subscribed {
                continue;
            }
            let max_pdu = conn.mtu.unwrap_or(23).saturating_sub(3) as usize;
            if json.len() > max_pdu {
                warn!(
                    "notify skipped: len={} max_pdu={} (wait for MTU)",
                    json.len(),
                    max_pdu
                );
                continue;
            }
            let _ = self
                .gatts
                .notify(gatt_if, conn.conn_id, char_handle, json.as_bytes());
        }
        Ok(())
    }

    fn on_gap_event(&self, event: BleGapEvent) -> Result<(), EspError> {
        if let BleGapEvent::AdvertisingConfigured(status) = event {
            self.check_bt_status(status)?;
            self.gap.start_advertising()?;
        }
        Ok(())
    }

    fn on_gatts_event(&self, gatt_if: GattInterface, event: GattsEvent) -> Result<(), EspError> {
        match event {
            GattsEvent::ServiceRegistered { status, app_id } => {
                self.check_gatt_status(status)?;
                if app_id == APP_ID {
                    self.create_service(gatt_if)?;
                }
            }
            GattsEvent::ServiceCreated {
                status,
                service_handle,
                ..
            } => {
                self.check_gatt_status(status)?;
                self.configure_and_start_service(service_handle)?;
            }
            GattsEvent::CharacteristicAdded {
                status,
                attr_handle,
                service_handle,
                char_uuid,
            } => {
                self.check_gatt_status(status)?;
                self.register_characteristic(service_handle, attr_handle, char_uuid)?;
            }
            GattsEvent::DescriptorAdded {
                status,
                attr_handle,
                service_handle,
                descr_uuid,
            } => {
                self.check_gatt_status(status)?;
                self.register_cccd(service_handle, attr_handle, descr_uuid)?;
            }
            GattsEvent::Mtu { conn_id, mtu } => {
                self.register_mtu(conn_id, mtu)?;
            }
            GattsEvent::PeerConnected { conn_id, addr, .. } => {
                self.create_conn(conn_id, addr)?;
            }
            GattsEvent::PeerDisconnected { addr, .. } => {
                self.delete_conn(addr)?;
            }
            GattsEvent::Read {
                conn_id,
                trans_id,
                handle,
                ..
            } => {
                self.handle_read(gatt_if, conn_id, trans_id, handle)?;
            }
            GattsEvent::Write {
                conn_id,
                trans_id,
                handle,
                offset,
                need_rsp,
                is_prep,
                value,
                ..
            } => {
                let handled = self.recv_cccd(conn_id, handle, offset, value)?;
                if handled {
                    self.send_write_response(
                        gatt_if, conn_id, trans_id, handle, offset, need_rsp, is_prep, value,
                    )?;
                }
            }
            _ => {}
        }
        Ok(())
    }

    fn create_service(&self, gatt_if: GattInterface) -> Result<(), EspError> {
        self.state.lock().unwrap().gatt_if = Some(gatt_if);
        self.gap.set_device_name(DEVICE_NAME)?;
        self.set_adv_conf()?;
        self.gatts.create_service(
            gatt_if,
            &GattServiceId {
                id: GattId {
                    uuid: BtUuid::uuid128(SERVICE_UUID),
                    inst_id: 0,
                },
                is_primary: true,
            },
            8,
        )?;
        Ok(())
    }

    fn set_adv_conf(&self) -> Result<(), EspError> {
        self.gap.set_adv_conf(&AdvConfiguration {
            include_name: true,
            // Drop TX power — 31-byte ADV can't fit name + 128-bit UUID + txpower
            // (ESP-IDF logs "Partial data write into ADV").
            include_txpower: false,
            set_scan_rsp: true,
            flag: 2,
            service_uuid: Some(BtUuid::uuid128(SERVICE_UUID)),
            ..Default::default()
        })
    }

    fn configure_and_start_service(&self, service_handle: Handle) -> Result<(), EspError> {
        self.state.lock().unwrap().service_handle = Some(service_handle);
        self.gatts.start_service(service_handle)?;
        self.gatts.add_characteristic(
            service_handle,
            &GattCharacteristic {
                uuid: BtUuid::uuid128(CHAR_UUID),
                permissions: enum_set!(Permission::Read),
                properties: enum_set!(Property::Read | Property::Notify),
                max_len: BLE_MAX_PAYLOAD,
                auto_rsp: AutoResponse::ByApp,
            },
            &[],
        )?;
        Ok(())
    }

    fn register_characteristic(
        &self,
        service_handle: Handle,
        attr_handle: Handle,
        char_uuid: BtUuid,
    ) -> Result<(), EspError> {
        let add_cccd = {
            let mut state = self.state.lock().unwrap();
            if state.service_handle == Some(service_handle)
                && char_uuid == BtUuid::uuid128(CHAR_UUID)
            {
                state.char_handle = Some(attr_handle);
                true
            } else {
                false
            }
        };
        if add_cccd {
            self.gatts.add_descriptor(
                service_handle,
                &GattDescriptor {
                    uuid: BtUuid::uuid16(0x2902),
                    permissions: enum_set!(Permission::Read | Permission::Write),
                },
            )?;
        }
        Ok(())
    }

    fn register_cccd(
        &self,
        service_handle: Handle,
        attr_handle: Handle,
        descr_uuid: BtUuid,
    ) -> Result<(), EspError> {
        let mut state = self.state.lock().unwrap();
        if descr_uuid == BtUuid::uuid16(0x2902) && state.service_handle == Some(service_handle) {
            state.cccd_handle = Some(attr_handle);
        }
        Ok(())
    }

    fn register_mtu(&self, conn_id: ConnectionId, mtu: u16) -> Result<(), EspError> {
        let mut state = self.state.lock().unwrap();
        if let Some(conn) = state.connections.iter_mut().find(|c| c.conn_id == conn_id) {
            conn.mtu = Some(mtu);
            info!("MTU update conn={conn_id} mtu={mtu}");
        }
        Ok(())
    }

    fn create_conn(&self, conn_id: ConnectionId, addr: BdAddr) -> Result<(), EspError> {
        let mut state = self.state.lock().unwrap();
        if state.connections.len() < MAX_CONNECTIONS {
            let _ = state.connections.push(Connection {
                peer: addr,
                conn_id,
                subscribed: false,
                mtu: None,
            });
            self.set_adv_conf()?;
            info!("BLE connect {addr}");
        }
        Ok(())
    }

    fn delete_conn(&self, addr: BdAddr) -> Result<(), EspError> {
        let mut state = self.state.lock().unwrap();
        if let Some(i) = state.connections.iter().position(|c| c.peer == addr) {
            state.connections.swap_remove(i);
            self.set_adv_conf()?;
            info!("BLE disconnect {addr}");
        }
        Ok(())
    }

    fn handle_read(
        &self,
        gatt_if: GattInterface,
        conn_id: ConnectionId,
        trans_id: TransferId,
        handle: Handle,
    ) -> Result<(), EspError> {
        let state = self.state.lock().unwrap();
        if Some(handle) != state.char_handle {
            return Ok(());
        }
        let json = self.last_json.lock().unwrap().clone();
        let mut response = GattResponse::default();
        response
            .attr_handle(handle)
            .auth_req(0)
            .offset(0)
            .value(json.as_bytes())
            .map_err(|_| EspError::from_infallible::<ESP_FAIL>())?;
        self.gatts
            .send_response(gatt_if, conn_id, trans_id, GattStatus::Ok, Some(&response))?;
        Ok(())
    }

    fn recv_cccd(
        &self,
        conn_id: ConnectionId,
        handle: Handle,
        offset: u16,
        value: &[u8],
    ) -> Result<bool, EspError> {
        let mut state = self.state.lock().unwrap();
        if Some(handle) != state.cccd_handle {
            return Ok(false);
        }
        if let Some(conn) = state.connections.iter_mut().find(|c| c.conn_id == conn_id) {
            if offset == 0 && value.len() == 2 {
                let v = u16::from_le_bytes([value[0], value[1]]);
                conn.subscribed = (v & 0x0001) != 0;
                info!("CCCD subscribe={} peer={}", conn.subscribed, conn.peer);
            }
        }
        Ok(true)
    }

    #[allow(clippy::too_many_arguments)]
    fn send_write_response(
        &self,
        gatt_if: GattInterface,
        conn_id: ConnectionId,
        trans_id: TransferId,
        handle: Handle,
        offset: u16,
        need_rsp: bool,
        is_prep: bool,
        value: &[u8],
    ) -> Result<(), EspError> {
        if !need_rsp {
            return Ok(());
        }
        if is_prep {
            let mut state = self.state.lock().unwrap();
            state
                .response
                .attr_handle(handle)
                .auth_req(0)
                .offset(offset)
                .value(value)
                .map_err(|_| EspError::from_infallible::<ESP_FAIL>())?;
            self.gatts.send_response(
                gatt_if,
                conn_id,
                trans_id,
                GattStatus::Ok,
                Some(&state.response),
            )?;
        } else {
            self.gatts
                .send_response(gatt_if, conn_id, trans_id, GattStatus::Ok, None)?;
        }
        Ok(())
    }

    fn check_esp_status(&self, status: Result<(), EspError>) {
        if let Err(e) = status {
            warn!("BLE status: {e:?}");
        }
    }

    fn check_bt_status(&self, status: BtStatus) -> Result<(), EspError> {
        if !matches!(status, BtStatus::Success) {
            warn!("BT status: {status:?}");
            Err(EspError::from_infallible::<ESP_FAIL>())
        } else {
            Ok(())
        }
    }

    fn check_gatt_status(&self, status: GattStatus) -> Result<(), EspError> {
        if !matches!(status, GattStatus::Ok) {
            warn!("GATT status: {status:?}");
            Err(EspError::from_infallible::<ESP_FAIL>())
        } else {
            Ok(())
        }
    }
}
