//! HLK-LD2451 (JMT / Hi-Link) vehicle-status radar protocol.
//!
//! Pure `#![no_std]` parser + config helpers for UART @ 115200 8N1.
//! Protocol: Serial Communication Protocol V1.03.

#![cfg_attr(not(test), no_std)]
#![deny(unsafe_code)]

use core::fmt::Write;
use heapless::{String, Vec};

/// Maximum simultaneous targets the module reports.
pub const MAX_TARGETS: usize = 8;

/// Default UART baud rate.
pub const BAUD_RATE: u32 = 115_200;

/// Report frame header / trailer (same family as LD24xx data frames).
pub const DATA_HEADER: [u8; 4] = [0xF4, 0xF3, 0xF2, 0xF1];
pub const DATA_TRAILER: [u8; 4] = [0xF8, 0xF7, 0xF6, 0xF5];

/// Configuration command header / trailer.
pub const CMD_HEADER: [u8; 4] = [0xFD, 0xFC, 0xFB, 0xFA];
pub const CMD_TRAILER: [u8; 4] = [0x04, 0x03, 0x02, 0x01];

/// Direction of motion relative to the radar.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum Direction {
    /// Target moving toward the radar (0x00 in report frame).
    Approaching = 0,
    /// Target moving away from the radar (0x01 in report frame).
    Receding = 1,
}

impl Direction {
    pub fn from_byte(b: u8) -> Self {
        if b == 0 {
            Self::Approaching
        } else {
            Self::Receding
        }
    }

    pub fn as_u8(self) -> u8 {
        self as u8
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Approaching => "approach",
            Self::Receding => "recede",
        }
    }
}

/// Single vehicle target from an LD2451 report frame.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Target {
    /// Angle in degrees: `raw - 0x80` (typically ±20° / ±15° FOV).
    pub angle_deg: i8,
    /// Distance in metres (0–100).
    pub distance_m: u8,
    pub direction: Direction,
    /// Speed in km/h (0–120).
    pub speed_kmh: u8,
    /// Signal-to-noise ratio (0–255).
    pub snr: u8,
}

impl Target {
    /// Approximate time-to-collision in seconds for approaching targets.
    /// Returns `None` when not approaching or speed is zero.
    pub fn ttc_s(self) -> Option<f32> {
        if self.direction != Direction::Approaching || self.speed_kmh == 0 {
            return None;
        }
        let speed_mps = (self.speed_kmh as f32) * (1000.0 / 3600.0);
        Some(self.distance_m as f32 / speed_mps)
    }
}

/// Parsed radar snapshot ready for BLE / UI.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Snapshot {
    /// `true` when at least one approaching target is present (alarm byte).
    pub alarm: bool,
    pub targets: Vec<Target, MAX_TARGETS>,
}

impl Snapshot {
    pub const fn empty() -> Self {
        Self {
            alarm: false,
            targets: Vec::new(),
        }
    }

    pub fn target_count(&self) -> usize {
        self.targets.len()
    }

    /// Nearest approaching target, if any.
    pub fn nearest_approaching(&self) -> Option<&Target> {
        self.targets
            .iter()
            .filter(|t| t.direction == Direction::Approaching)
            .min_by_key(|t| t.distance_m)
    }

    /// Nearest target of any direction.
    pub fn nearest(&self) -> Option<&Target> {
        self.targets.iter().min_by_key(|t| t.distance_m)
    }
}

/// Streaming byte parser for LD2451 report frames.
#[derive(Debug)]
pub struct FrameParser {
    buf: Vec<u8, 512>,
}

impl Default for FrameParser {
    fn default() -> Self {
        Self::new()
    }
}

impl FrameParser {
    pub const fn new() -> Self {
        Self { buf: Vec::new() }
    }

    pub fn clear(&mut self) {
        self.buf.clear();
    }

    /// Push UART bytes; returns every complete report snapshot found.
    pub fn push(&mut self, data: &[u8]) -> Vec<Snapshot, 4> {
        let mut out: Vec<Snapshot, 4> = Vec::new();

        for &b in data {
            if self.buf.is_full() {
                // Drop oldest byte to keep streaming.
                let _ = self.buf.remove(0);
            }
            let _ = self.buf.push(b);
        }

        loop {
            match self.try_extract_one() {
                Some(snap) => {
                    let _ = out.push(snap);
                }
                None => break,
            }
        }
        out
    }

    fn try_extract_one(&mut self) -> Option<Snapshot> {
        // Find header.
        let mut start = None;
        for i in 0..self.buf.len().saturating_sub(3) {
            if self.buf[i..i + 4] == DATA_HEADER {
                start = Some(i);
                break;
            }
        }
        let start = match start {
            Some(s) => s,
            None => {
                // Keep last 3 bytes in case header is split.
                let keep = self.buf.len().min(3);
                let drop = self.buf.len() - keep;
                for _ in 0..drop {
                    let _ = self.buf.remove(0);
                }
                return None;
            }
        };

        if start > 0 {
            for _ in 0..start {
                let _ = self.buf.remove(0);
            }
        }

        if self.buf.len() < 10 {
            return None;
        }

        let data_len = u16::from_le_bytes([self.buf[4], self.buf[5]]) as usize;
        let full = 4 + 2 + data_len + 4;
        if self.buf.len() < full {
            return None;
        }

        if self.buf[full - 4..full] != DATA_TRAILER {
            // Bad trailer — resync past this header.
            let _ = self.buf.remove(0);
            return None;
        }

        let payload = &self.buf[6..6 + data_len];
        let snap = parse_payload(payload);
        for _ in 0..full {
            let _ = self.buf.remove(0);
        }
        snap
    }
}

/// Parse intra-frame payload (after length field).
///
/// Layout: `[count][alarm][target0..]…` where each target is 5 bytes.
/// Empty / no-target frames (`len == 2` with zeros) yield an empty snapshot.
fn parse_payload(payload: &[u8]) -> Option<Snapshot> {
    if payload.is_empty() {
        return Some(Snapshot::empty());
    }
    if payload.len() == 2 && payload[0] == 0 && payload[1] == 0 {
        return Some(Snapshot::empty());
    }
    if payload.len() < 2 {
        return None;
    }

    let count = payload[0] as usize;
    let alarm = payload[1] == 0x01;
    let mut targets: Vec<Target, MAX_TARGETS> = Vec::new();

    let mut off = 2;
    for _ in 0..count.min(MAX_TARGETS) {
        if off + 5 > payload.len() {
            break;
        }
        let angle_raw = payload[off];
        let distance_m = payload[off + 1];
        let dir = Direction::from_byte(payload[off + 2]);
        let speed_kmh = payload[off + 3];
        let snr = payload[off + 4];
        let _ = targets.push(Target {
            angle_deg: (angle_raw as i16 - 0x80) as i8,
            distance_m,
            direction: dir,
            speed_kmh,
            snr,
        });
        off += 5;
    }

    Some(Snapshot { alarm, targets })
}

/// Format BLE JSON payload for the mobile app.
///
/// Schema (`t:"v"` = vehicle radar):
/// ```json
/// {"t":"v","alarm":1,"n":2,"tg":[{"a":10,"d":40,"dir":0,"v":60,"snr":21},...]}
/// ```
pub fn format_json<const N: usize>(snap: &Snapshot) -> Result<String<N>, ()> {
    let mut s: String<N> = String::new();
    write!(
        &mut s,
        "{{\"t\":\"v\",\"alarm\":{},\"n\":{},\"tg\":[",
        if snap.alarm { 1 } else { 0 },
        snap.targets.len()
    )
    .map_err(|_| ())?;

    for (i, t) in snap.targets.iter().enumerate() {
        if i > 0 {
            s.push(',').map_err(|_| ())?;
        }
        write!(
            &mut s,
            "{{\"a\":{},\"d\":{},\"dir\":{},\"v\":{},\"snr\":{}}}",
            t.angle_deg, t.distance_m, t.direction.as_u8(), t.speed_kmh, t.snr
        )
        .map_err(|_| ())?;
    }
    s.push_str("]}").map_err(|_| ())?;
    Ok(s)
}

/// Detection / sensitivity configuration (sent inside enable-config session).
#[derive(Debug, Clone, Copy)]
pub struct DetectionConfig {
    /// Max detection distance in metres (0x0A–0xFF).
    pub max_distance_m: u8,
    /// 0 = away only, 1 = approach only, 2 = both.
    pub direction_mode: u8,
    /// Minimum speed in km/h (0–0x78).
    pub min_speed_kmh: u8,
    /// No-target delay in seconds.
    pub no_target_delay_s: u8,
}

impl Default for DetectionConfig {
    fn default() -> Self {
        Self {
            max_distance_m: 100,
            direction_mode: 2, // both directions — app filters approach for alerts
            min_speed_kmh: 5,
            no_target_delay_s: 2,
        }
    }
}

/// Sensitivity configuration.
#[derive(Debug, Clone, Copy)]
pub struct SensitivityConfig {
    /// Consecutive detections required before alarm (1–10).
    pub trigger_count: u8,
    /// SNR threshold level (0 = default 4; 3–8 lowers sensitivity).
    pub snr_threshold: u8,
}

impl Default for SensitivityConfig {
    fn default() -> Self {
        Self {
            trigger_count: 1,
            snr_threshold: 4,
        }
    }
}

/// Build a configuration command frame: header + LE length + body + trailer.
fn cmd_frame(body: &[u8]) -> Vec<u8, 32> {
    let mut out: Vec<u8, 32> = Vec::new();
    let _ = out.extend_from_slice(&CMD_HEADER);
    let len = (body.len() as u16).to_le_bytes();
    let _ = out.extend_from_slice(&len);
    let _ = out.extend_from_slice(body);
    let _ = out.extend_from_slice(&CMD_TRAILER);
    out
}

/// Enable configuration mode (must precede other commands).
pub fn cmd_enable_config() -> Vec<u8, 32> {
    cmd_frame(&[0xFF, 0x00, 0x01, 0x00])
}

/// End configuration mode (resume reporting).
pub fn cmd_end_config() -> Vec<u8, 32> {
    cmd_frame(&[0xFE, 0x00])
}

/// Set target detection parameters (command 0x0002).
pub fn cmd_set_detection(cfg: DetectionConfig) -> Vec<u8, 32> {
    cmd_frame(&[
        0x02,
        0x00,
        cfg.max_distance_m,
        cfg.direction_mode,
        cfg.min_speed_kmh,
        cfg.no_target_delay_s,
    ])
}

/// Set sensitivity parameters (command 0x0003).
pub fn cmd_set_sensitivity(cfg: SensitivityConfig) -> Vec<u8, 32> {
    cmd_frame(&[
        0x03,
        0x00,
        cfg.trigger_count,
        cfg.snr_threshold,
        0x00,
        0x00,
    ])
}

/// Restart module (command 0x00A3).
pub fn cmd_restart() -> Vec<u8, 32> {
    cmd_frame(&[0xA3, 0x00])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_example_frame() {
        // From protocol V1.03 data example (3 targets).
        let frame: [u8; 27] = [
            0xF4, 0xF3, 0xF2, 0xF1, // header
            0x11, 0x00, // len = 17
            0x03, 0x01, // count=3, alarm=1
            0x8A, 0x28, 0x00, 0x3C, 0x15, // +10°, 40m, approach, 60km/h, snr
            0x8A, 0x1E, 0x01, 0x3C, 0x0F, // +10°, 30m, recede, 60km/h
            0x76, 0x5F, 0x00, 0x3C, 0x0F, // -10°, 95m, approach, 60km/h
            0xF8, 0xF7, 0xF6, 0xF5, // trailer
        ];

        let mut p = FrameParser::new();
        let snaps = p.push(&frame);
        assert_eq!(snaps.len(), 1);
        let s = &snaps[0];
        assert!(s.alarm);
        assert_eq!(s.targets.len(), 3);
        assert_eq!(s.targets[0].angle_deg, 10);
        assert_eq!(s.targets[0].distance_m, 40);
        assert_eq!(s.targets[0].direction, Direction::Approaching);
        assert_eq!(s.targets[0].speed_kmh, 60);
        assert_eq!(s.targets[0].snr, 0x15);
        assert_eq!(s.targets[1].direction, Direction::Receding);
        assert_eq!(s.targets[1].distance_m, 30);
        assert_eq!(s.targets[2].angle_deg, -10);
        assert_eq!(s.targets[2].distance_m, 95);
    }

    #[test]
    fn parse_no_target() {
        let frame = [
            0xF4, 0xF3, 0xF2, 0xF1, 0x02, 0x00, 0x00, 0x00, 0xF8, 0xF7, 0xF6, 0xF5,
        ];
        let mut p = FrameParser::new();
        let snaps = p.push(&frame);
        assert_eq!(snaps.len(), 1);
        assert!(!snaps[0].alarm);
        assert!(snaps[0].targets.is_empty());
    }

    #[test]
    fn json_format() {
        let mut snap = Snapshot::empty();
        snap.alarm = true;
        let _ = snap.targets.push(Target {
            angle_deg: 10,
            distance_m: 40,
            direction: Direction::Approaching,
            speed_kmh: 60,
            snr: 21,
        });
        let json: String<256> = format_json(&snap).unwrap();
        assert_eq!(
            json.as_str(),
            r#"{"t":"v","alarm":1,"n":1,"tg":[{"a":10,"d":40,"dir":0,"v":60,"snr":21}]}"#
        );
    }

    #[test]
    fn enable_config_bytes() {
        let cmd = cmd_enable_config();
        assert_eq!(
            cmd.as_slice(),
            &[
                0xFD, 0xFC, 0xFB, 0xFA, 0x04, 0x00, 0xFF, 0x00, 0x01, 0x00, 0x04, 0x03, 0x02,
                0x01
            ]
        );
    }

    #[test]
    fn ttc_approaching() {
        let t = Target {
            angle_deg: 0,
            distance_m: 50,
            direction: Direction::Approaching,
            speed_kmh: 90,
            snr: 10,
        };
        let ttc = t.ttc_s().unwrap();
        // 50 m @ 90 km/h = 50 / 25 = 2.0 s
        assert!((ttc - 2.0).abs() < 0.01);
    }
}
