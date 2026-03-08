#!/usr/bin/env python3
"""Stream ESP32 radar frames from serial into a 3D Rerun scene.

Expected payload shape (one JSON line per frame on the serial port):

    {
        "t": "r",
        "gn": 9,
        "mg": [0, ...],   # moving gate energies, 0-100
        "sg": [0, ...],   # stationary gate energies, 0-100
        "state": 0,       # 0:none 1:moving 2:stationary 3:both
        "md": 0,          # moving distance in cm
        "me": 0,          # moving energy 0-100
        "sd": 0,          # stationary distance in cm
        "se": 0           # stationary energy 0-100
    }

Install:
    pip install rerun-sdk pyserial

Run:
    python scripts/esp32_rerun_radar.py --port COM3
"""

from __future__ import annotations

import argparse
import json
import math
import time
from dataclasses import dataclass
from typing import Any

import rerun as rr
import serial

try:
    import rerun.blueprint as rrb
except Exception:  # pragma: no cover - optional across rerun versions
    rrb = None


TARGET_STATES = {
    0: 'none',
    1: 'moving',
    2: 'stationary',
    3: 'both',
}

MOVING_COLOR = [255, 96, 96, 220]
STATIC_COLOR = [96, 180, 255, 220]
GRID_COLOR = [70, 96, 140, 180]
AXIS_COLOR = [220, 235, 255, 255]
SENSOR_COLOR = [255, 220, 120, 255]

FAN_DEGREES = 150.0
ARC_SAMPLES = 48
GRID_RADII = 0.006
RING_HEIGHT = 0.012
ENERGY_HEIGHT_SCALE = 1.35
TARGET_BASE_HEIGHT = 0.08


@dataclass(slots=True)
class RadarFrame:
    gate_count: int
    moving_gates: list[int]
    static_gates: list[int]
    target_state: str
    moving_dist_cm: int
    moving_energy: int
    static_dist_cm: int
    static_energy: int

    @property
    def gate_width_m(self) -> float:
        return 0.70 if self.gate_count == 16 else 0.75

    @property
    def max_range_m(self) -> float:
        return self.gate_count * self.gate_width_m


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', default='COM3', help='Serial port (e.g. COM3 or /dev/ttyUSB0)')
    parser.add_argument('--baud', type=int, default=115200, help='Baud rate of the ESP32 console UART (always 115200)')
    parser.add_argument('--app-id', default='streetradar_rerun', help='Rerun application id')
    parser.add_argument('--spawn-viewer', action='store_true', default=True, help='Spawn the Rerun viewer')
    parser.add_argument(
        '--no-spawn-viewer', dest='spawn_viewer', action='store_false', help='Do not spawn the Rerun viewer'
    )
    return parser.parse_args()


def clamp_energy(values: list[Any], gate_count: int) -> list[int]:
    result = [int(v) for v in values[:gate_count]]
    if len(result) < gate_count:
        result.extend([0] * (gate_count - len(result)))
    return [max(0, min(100, v)) for v in result]


def parse_frame(raw: str) -> RadarFrame | None:
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError:
        return None

    if payload.get('t') != 'r':
        return None

    gate_count = int(payload.get('gn', 9))
    gate_count = 16 if gate_count == 16 else 9

    return RadarFrame(
        gate_count=gate_count,
        moving_gates=clamp_energy(payload.get('mg', []), gate_count),
        static_gates=clamp_energy(payload.get('sg', []), gate_count),
        target_state=TARGET_STATES.get(int(payload.get('state', 0)), 'none'),
        moving_dist_cm=max(0, int(payload.get('md', 0))),
        moving_energy=max(0, min(100, int(payload.get('me', 0)))),
        static_dist_cm=max(0, int(payload.get('sd', 0))),
        static_energy=max(0, min(100, int(payload.get('se', 0)))),
    )


def polar_xy(radius_m: float, angle_rad: float) -> list[float]:
    return [radius_m * math.sin(angle_rad), radius_m * math.cos(angle_rad)]


def make_arc_strip(
    radius_m: float,
    z: float,
    *,
    start_deg: float = -FAN_DEGREES / 2,
    end_deg: float = FAN_DEGREES / 2,
    samples: int = ARC_SAMPLES,
) -> list[list[float]]:
    strip: list[list[float]] = []
    for idx in range(samples):
        t = idx / max(1, samples - 1)
        angle = math.radians(start_deg + (end_deg - start_deg) * t)
        x, y = polar_xy(radius_m, angle)
        strip.append([x, y, z])
    return strip


def make_sector_rays(max_range_m: float) -> list[list[list[float]]]:
    rays: list[list[list[float]]] = []
    for deg in (-75, -50, -25, 0, 25, 50, 75):
        angle = math.radians(deg)
        x, y = polar_xy(max_range_m, angle)
        rays.append([[0.0, 0.0, 0.0], [x, y, 0.0]])
    return rays


def gate_radius(frame: RadarFrame, gate_index: int) -> float:
    return (gate_index + 1) * frame.gate_width_m


def gate_energy_height(energy: int) -> float:
    return RING_HEIGHT + (energy / 100.0) * ENERGY_HEIGHT_SCALE


def gate_label(frame: RadarFrame, gate_index: int, energy: int, kind: str) -> str:
    radius_m = gate_radius(frame, gate_index)
    return f'{kind} gate {gate_index + 1}: {radius_m:.2f} m, {energy}%'


def log_static_scene(frame: RadarFrame) -> None:
    rr.log(
        'radar/world/grid/rings',
        rr.LineStrips3D(
            [make_arc_strip(gate_radius(frame, gate), 0.0) for gate in range(frame.gate_count)],
            colors=[GRID_COLOR] * frame.gate_count,
            radii=[GRID_RADII] * frame.gate_count,
        ),
        static=True,
    )
    rr.log(
        'radar/world/grid/rays',
        rr.LineStrips3D(
            make_sector_rays(frame.max_range_m),
            colors=[GRID_COLOR] * 7,
            radii=[GRID_RADII * 0.75] * 7,
        ),
        static=True,
    )
    rr.log(
        'radar/world/axes',
        rr.Arrows3D(
            origins=[[0.0, 0.0, 0.0], [0.0, 0.0, 0.0]],
            vectors=[[0.8, 0.0, 0.0], [0.0, 0.0, 0.6]],
            colors=[AXIS_COLOR, AXIS_COLOR],
            labels=['x lateral', 'z energy'],
        ),
        static=True,
    )
    rr.log(
        'radar/world/sensor',
        rr.Points3D(
            [[0.0, 0.0, 0.02]],
            colors=[SENSOR_COLOR],
            radii=[0.08],
            labels=['ESP32 radar'],
        ),
        static=True,
    )


def log_gate_energy(frame: RadarFrame, entity_path: str, energies: list[int], color: list[int], kind: str) -> None:
    arc_strips: list[list[list[float]]] = []
    arc_colors: list[list[int]] = []
    arc_radii: list[float] = []
    arc_labels: list[str] = []
    tops: list[list[float]] = []
    top_colors: list[list[int]] = []
    top_radii: list[float] = []
    top_labels: list[str] = []
    stems: list[list[list[float]]] = []

    for gate_index, energy in enumerate(energies):
        radius_m = gate_radius(frame, gate_index)
        height = gate_energy_height(energy)

        arc_strips.append(make_arc_strip(radius_m, height))
        arc_colors.append(color)
        arc_radii.append(0.014 + (energy / 100.0) * 0.028)
        arc_labels.append(gate_label(frame, gate_index, energy, kind))

        tops.append([0.0, radius_m, height])
        top_colors.append(color)
        top_radii.append(0.04 + (energy / 100.0) * 0.08)
        top_labels.append(f'{kind} {gate_index + 1}: {energy}%')

        stems.append([[0.0, radius_m, 0.0], [0.0, radius_m, height]])

    rr.log(
        f'{entity_path}/arcs',
        rr.LineStrips3D(
            arc_strips,
            colors=arc_colors,
            radii=arc_radii,
            labels=arc_labels,
            show_labels=False,
        ),
    )
    rr.log(
        f'{entity_path}/tops',
        rr.Points3D(
            tops,
            colors=top_colors,
            radii=top_radii,
            labels=top_labels,
            show_labels=False,
        ),
    )
    rr.log(
        f'{entity_path}/stems',
        rr.LineStrips3D(
            stems,
            colors=arc_colors,
            radii=[0.01] * len(stems),
        ),
    )


def log_target(path: str, distance_cm: int, energy: int, color: list[int], label: str) -> None:
    if distance_cm <= 0:
        rr.log(path, rr.Points3D([], colors=[], radii=[]))
        rr.log(f'{path}/stem', rr.LineStrips3D([], colors=[], radii=[]))
        return

    distance_m = distance_cm / 100.0
    height = TARGET_BASE_HEIGHT + (energy / 100.0) * (ENERGY_HEIGHT_SCALE + 0.3)
    point = [[0.0, distance_m, height]]
    rr.log(
        path,
        rr.Points3D(
            point,
            colors=[color],
            radii=[0.11 + (energy / 100.0) * 0.05],
            labels=[f'{label}: {distance_m:.2f} m, {energy}%'],
        ),
    )
    rr.log(
        f'{path}/stem',
        rr.LineStrips3D(
            [[[0.0, distance_m, 0.0], [0.0, distance_m, height]]],
            colors=[color],
            radii=[0.016],
        ),
    )


def log_metrics(frame: RadarFrame, frame_idx: int) -> None:
    rr.set_time_sequence('frame', frame_idx)
    rr.set_time_seconds('seconds', time.time())

    rr.log('radar/metrics/moving_distance_m', rr.Scalars(frame.moving_dist_cm / 100.0))
    rr.log('radar/metrics/moving_energy', rr.Scalars(frame.moving_energy))
    rr.log('radar/metrics/static_distance_m', rr.Scalars(frame.static_dist_cm / 100.0))
    rr.log('radar/metrics/static_energy', rr.Scalars(frame.static_energy))
    rr.log('radar/metrics/max_moving_gate', rr.Scalars(max(frame.moving_gates, default=0)))
    rr.log('radar/metrics/max_static_gate', rr.Scalars(max(frame.static_gates, default=0)))


def maybe_send_blueprint() -> None:
    if rrb is None:
        return

    try:
        blueprint = rrb.Blueprint(
            rrb.Spatial3DView(
                origin='/',
                name='Radar 3D',
                background=[6, 10, 18],
            ),
            rrb.TimeSeriesView(
                origin='/',
                contents=[
                    'radar/metrics/moving_distance_m',
                    'radar/metrics/moving_energy',
                    'radar/metrics/static_distance_m',
                    'radar/metrics/static_energy',
                    'radar/metrics/max_moving_gate',
                    'radar/metrics/max_static_gate',
                ],
                name='Telemetry',
            ),
            collapse_panels=True,
        )
        rr.send_blueprint(blueprint)
    except Exception:
        pass


def stream_frames(args: argparse.Namespace) -> None:
    scene_logged_for: tuple[int, float] | None = None
    frame_idx = 0

    print(f'Opening {args.port} at {args.baud} baud…')
    with serial.Serial(args.port, args.baud, timeout=1) as ser:
        print('Ready. Waiting for frames…')
        while True:
            raw = ser.readline().decode('utf-8', errors='replace').strip()
            if not raw:
                continue

            frame = parse_frame(raw)
            if frame is None:
                continue

            rr.set_time_sequence('frame', frame_idx)
            rr.set_time_seconds('seconds', time.time())

            scene_key = (frame.gate_count, frame.gate_width_m)
            if scene_logged_for != scene_key:
                log_static_scene(frame)
                scene_logged_for = scene_key

            log_gate_energy(frame, 'radar/world/moving', frame.moving_gates, MOVING_COLOR, 'moving')
            log_gate_energy(frame, 'radar/world/static', frame.static_gates, STATIC_COLOR, 'static')
            log_target(
                'radar/world/targets/moving', frame.moving_dist_cm, frame.moving_energy, MOVING_COLOR, 'moving target'
            )
            log_target(
                'radar/world/targets/static', frame.static_dist_cm, frame.static_energy, STATIC_COLOR, 'static target'
            )
            log_metrics(frame, frame_idx)
            rr.log('radar/state/target_state', rr.TextLog(frame.target_state))

            frame_idx += 1


def main() -> None:
    args = parse_args()
    rr.init(args.app_id, spawn=args.spawn_viewer)
    maybe_send_blueprint()
    stream_frames(args)


if __name__ == '__main__':
    main()
