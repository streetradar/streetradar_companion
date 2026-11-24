#!/usr/bin/env python3
"""Replay a StreetRadar recording in Rerun: raw vs smoothed, side by side.

The smoothed targets come from the app's real Dart TargetTracker (run via
streetradar/tool/replay_tracker.dart), so this shows exactly what the app
draws with "Smoothed" on, next to what the ESP32 actually sent.

Layout:
  top:    two top-down radar views (raw | smoothed); radar at the bottom,
          distance behind the rider going up, angle left/right.
  bottom: distance, angle and target-count plots over time (raw vs smoothed).

Usage:
  python scripts/rerun_replay.py streetradar/test/fixtures/bench_2026-11-21.jsonl
  python scripts/rerun_replay.py <rec.jsonl> --save replay.rrd   # write file instead of opening viewer

Requires: pip install rerun-sdk  (and the Flutter/Dart SDK on PATH)
"""

from __future__ import annotations

import argparse
import json
import math
import subprocess
import sys
from pathlib import Path

import rerun as rr
import rerun.blueprint as rrb

REPO = Path(__file__).resolve().parent.parent
APP = REPO / "streetradar"

APPROACH = [255, 140, 0, 255]
RECEDE = [66, 165, 245, 255]
CRITICAL = [244, 67, 54, 255]
GRID = [90, 110, 140, 160]
RAW_SERIES = [200, 200, 200, 255]
SENSOR = [255, 220, 120, 255]


def run_tracker(recording: Path) -> list[dict]:
    """Run the Dart tracker over the recording and return combined frames."""
    proc = subprocess.run(
        ["dart", "run", "tool/replay_tracker.dart", str(recording.resolve())],
        cwd=APP,
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        sys.exit(f"replay_tracker.dart failed:\n{proc.stderr}")
    return [json.loads(line) for line in proc.stdout.splitlines() if line.startswith("{")]


def xy(distance: float, angle_deg: float) -> list[float]:
    """Top-down position: x = lateral (m), y = -distance behind (Rerun 2D y points down)."""
    a = math.radians(angle_deg)
    return [distance * math.sin(a), -distance * math.cos(a)]


def color(t: dict) -> list[int]:
    if t["dir"] != 0:
        return RECEDE
    v = t.get("v", 0)
    ttc = t["d"] / (v / 3.6) if v > 0 else None
    return CRITICAL if t["d"] < 15 or (ttc is not None and ttc < 2) else APPROACH


def nice_step(r: float) -> float:
    for s in (0.5, 1, 2, 5, 10, 20, 25, 50):
        if r / s <= 6:
            return s
    return 100


def log_scene(view: str, max_range: float, fov_deg: float) -> None:
    step = nice_step(max_range)
    rings, labels, label_pos = [], [], []
    r = step
    while r <= max_range + 1e-6:
        rings.append([xy(r, a) for a in range(-int(fov_deg), int(fov_deg) + 1, 2)])
        labels.append(f"{r:g} m")
        label_pos.append(xy(r, fov_deg))
        r += step
    rays = [[[0, 0], xy(max_range, -fov_deg)], [[0, 0], xy(max_range, fov_deg)],
            [[0, 0], xy(max_range, 0)]]
    rr.log(f"{view}/scene/rings", rr.LineStrips2D(rings + rays, colors=GRID, radii=0.01 * step), static=True)
    rr.log(f"{view}/scene/labels", rr.Points2D(label_pos, labels=labels, colors=GRID, radii=0.001), static=True)
    rr.log(f"{view}/scene/radar", rr.Points2D([[0, 0]], labels=["radar"], colors=SENSOR, radii=0.06 * step), static=True)


def log_targets(path: str, targets: list[dict], smoothed: bool, step: float) -> None:
    if not targets:
        rr.log(path, rr.Points2D([], radii=[]))
        return
    pos = [xy(t["d"], t["a"]) for t in targets]
    labels = []
    for t in targets:
        arrow = "↓ appr" if t["dir"] == 0 else "↑ rec"
        prefix = f"#{t['id']} " if smoothed else ""
        labels.append(f"{prefix}{t['d']:.1f} m {t['v']} km/h {arrow}")
    rr.log(path, rr.Points2D(pos, colors=[color(t) for t in targets],
                             radii=0.12 * step, labels=labels, show_labels=True))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("recording", type=Path, help="streetradar_*.jsonl from the app's Record button")
    ap.add_argument("--save", type=Path, help="write an .rrd file instead of spawning the viewer")
    args = ap.parse_args()

    frames = run_tracker(args.recording)
    if not frames:
        sys.exit("recording has no frames")

    all_raw = [t for f in frames for t in f["raw"].get("tg", [])]
    max_d = max([t["d"] for t in all_raw] + [1])
    max_range = max(2.0, math.ceil(max_d * 1.25))
    fov = max(20.0, min(60.0, 5 * math.ceil(max([abs(t["a"]) for t in all_raw] + [0]) / 5) + 5))
    step = nice_step(max_range)

    rr.init("streetradar_replay", spawn=args.save is None)
    if args.save:
        rr.save(str(args.save))

    def radar_view(name: str, origin: str) -> rrb.Spatial2DView:
        return rrb.Spatial2DView(
            name=name, origin=origin,
            visual_bounds=rrb.VisualBounds2D(x_range=[-max_range * 0.8, max_range * 0.8],
                                             y_range=[-max_range * 1.05, max_range * 0.08]),
        )

    rr.send_blueprint(rrb.Blueprint(
        rrb.Vertical(
            rrb.Horizontal(radar_view("Raw (as sent by ESP32)", "/raw"),
                           radar_view("Smoothed (app TargetTracker)", "/smoothed")),
            rrb.Horizontal(
                rrb.TimeSeriesView(name="Nearest distance (m)", origin="/plots/distance"),
                rrb.TimeSeriesView(name="Angle of nearest (deg)", origin="/plots/angle"),
                rrb.TimeSeriesView(name="Targets shown", origin="/plots/count"),
            ),
            row_shares=[3, 2],
        ),
        collapse_panels=True,
    ))

    for view in ("raw", "smoothed"):
        log_scene(view, max_range, fov)
    for plot in ("distance", "angle", "count"):
        rr.log(f"plots/{plot}/raw", rr.SeriesPoints(colors=RAW_SERIES, names="raw", marker_sizes=3), static=True)
        rr.log(f"plots/{plot}/smoothed", rr.SeriesLines(colors=APPROACH, names="smoothed", widths=2), static=True)

    t0 = frames[0]["ts"]
    for i, f in enumerate(frames):
        rr.set_time("time", timestamp=f["ts"] / 1000.0)
        rr.set_time("packet", sequence=i)
        rr.set_time("elapsed", duration=(f["ts"] - t0) / 1000.0)
        raw = [dict(t, d=float(t["d"])) for t in f["raw"].get("tg", [])]
        sm = f["smoothed"]["tg"]
        log_targets("raw/targets", raw, smoothed=False, step=step)
        log_targets("smoothed/targets", sm, smoothed=True, step=step)

        for name, tg in (("raw", raw), ("smoothed", sm)):
            rr.log(f"plots/count/{name}", rr.Scalars(len(tg)))
            if tg:
                near = min(tg, key=lambda t: t["d"])
                rr.log(f"plots/distance/{name}", rr.Scalars(near["d"]))
                rr.log(f"plots/angle/{name}", rr.Scalars(near["a"]))
            else:
                rr.log(f"plots/distance/{name}", rr.Clear(recursive=False))
                rr.log(f"plots/angle/{name}", rr.Clear(recursive=False))

        rr.log("raw/info", rr.TextDocument(
            f"packet {i}  t+{(f['ts'] - t0) / 1000:.2f}s  alarm={f['raw'].get('alarm', 0)}  n={len(raw)}"))
        rr.log("smoothed/info", rr.TextDocument(
            f"alarm={f['smoothed']['alarm']}  tracks={[t['id'] for t in sm]}"))

    print(f"Logged {len(frames)} packets over {(frames[-1]['ts'] - t0) / 1000:.1f}s "
          f"(range {max_range:g} m, fov ±{fov:g}°)"
          + (f" -> {args.save}" if args.save else " to the Rerun viewer"))


if __name__ == "__main__":
    main()
