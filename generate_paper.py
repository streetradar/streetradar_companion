#!/usr/bin/env python3
"""Generate StreetRadar academic paper as DOCX and LaTeX."""

import os
from docx import Document
from docx.shared import Pt, Inches, RGBColor, Cm
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.section import WD_ORIENT
from docx.oxml.ns import qn

OUT_DIR = "/home/neckles/projects/streetradar_companion"

# ── helpers ──────────────────────────────────────────────────────────────────

def set_cell_shading(cell, color_hex):
    shading = cell._element.get_or_add_tcPr()
    shd = shading.makeelement(qn("w:shd"), {
        qn("w:fill"): color_hex,
        qn("w:val"): "clear",
    })
    shading.append(shd)


def add_ieee_section(doc, number, title, text_pairs=None):
    """Add a numbered section heading then optionally body paragraphs."""
    h = doc.add_heading(f"{number} {title}", level=2)
    for r in h.runs:
        r.font.size = Pt(10)
        r.font.name = "Times New Roman"
    if text_pairs:
        for text, bold_prefix in text_pairs:
            p = doc.add_paragraph()
            p.paragraph_format.space_after = Pt(4)
            p.paragraph_format.space_before = Pt(0)
            if bold_prefix:
                run = p.add_run(bold_prefix)
                run.bold = True
                run.font.name = "Times New Roman"
                run.font.size = Pt(10)
            run = p.add_run(text)
            run.font.name = "Times New Roman"
            run.font.size = Pt(10)


def add_body(doc, text):
    p = doc.add_paragraph(text)
    p.paragraph_format.space_after = Pt(4)
    p.paragraph_format.space_before = Pt(0)
    for r in p.runs:
        r.font.name = "Times New Roman"
        r.font.size = Pt(10)


# ── DOCX generation ──────────────────────────────────────────────────────────

def generate_docx():
    doc = Document()

    # Page margins – IEEE 0.75 in
    for section in doc.sections:
        section.top_margin = Inches(0.75)
        section.bottom_margin = Inches(0.75)
        section.left_margin = Inches(0.75)
        section.right_margin = Inches(0.75)

    style = doc.styles["Normal"]
    style.font.name = "Times New Roman"
    style.font.size = Pt(10)
    style.paragraph_format.space_after = Pt(0)
    style.paragraph_format.space_before = Pt(0)

    # ── Title ────────────────────────────────────────────────────────────────
    title = doc.add_paragraph()
    title.alignment = WD_ALIGN_PARAGRAPH.CENTER
    title.paragraph_format.space_after = Pt(2)
    run = title.add_run(
        "StreetRadar: A BLE-Connected Rear-Proximity Radar System "
        "for Vehicle Safety Using ESP32-S3 and 24 GHz mmWave Sensors"
    )
    run.bold = True
    run.font.size = Pt(14)
    run.font.name = "Times New Roman"

    # Authors
    authors = doc.add_paragraph()
    authors.alignment = WD_ALIGN_PARAGRAPH.CENTER
    authors.paragraph_format.space_after = Pt(2)
    run = authors.add_run("[Author names and affiliations]")
    run.font.size = Pt(10)
    run.font.name = "Times New Roman"

    email = doc.add_paragraph()
    email.alignment = WD_ALIGN_PARAGRAPH.CENTER
    email.paragraph_format.space_after = Pt(6)
    run = email.add_run("[Corresponding author email]")
    run.font.size = Pt(9)
    run.font.name = "Times New Roman"

    # ── Abstract ─────────────────────────────────────────────────────────────
    h = doc.add_heading("ABSTRACT", level=1)
    for r in h.runs:
        r.font.size = Pt(10)
        r.font.name = "Times New Roman"
    h.paragraph_format.space_after = Pt(4)

    abstract_text = (
        "Rear-end collisions represent a significant category of vehicular accidents, "
        "particularly during parking and low-speed maneuvers where driver visibility is limited. "
        "This paper presents StreetRadar, an end-to-end embedded system that combines a "
        "24 GHz mmWave radar sensor (HLK-LD2410C or HLK-LD2420) with a Bluetooth Low Energy (BLE) "
        "bridge running on an ESP32-S3 microcontroller and a companion mobile application built "
        "with Flutter. The ESP32 firmware reads radar telemetry over UART at up to 256 kbps, "
        "parses both basic and engineering-mode frames, serializes the data into compact JSON "
        "payloads, and streams them via BLE notifications at 2 Hz. The mobile app discovers and "
        "connects to the radar unit through a custom GATT service, renders a real-time top-down "
        "lane visualization with distance-gated color zones, displays per-gate moving and "
        "stationary energy profiles, and generates severity-graded proximity alerts with "
        "configurable cooldown periods. The system operates entirely on-device with no cloud "
        "dependency, achieves sub-meter distance resolution over a 3.75--6.0 m range, and "
        "supports two sensor models with different gate counts. We describe the firmware "
        "architecture, the BLE notification design that avoids common MTU pitfalls, the "
        "cross-platform mobile UI, and the alert controller logic. Experimental results and "
        "related work are left as stubs for future completion."
    )
    add_body(doc, abstract_text)

    # ── Keywords ─────────────────────────────────────────────────────────────
    kw = doc.add_paragraph()
    kw.paragraph_format.space_after = Pt(6)
    run = kw.add_run("Index Terms—")
    run.bold = True
    run.font.name = "Times New Roman"
    run.font.size = Pt(10)
    run = kw.add_run(
        "Vehicular safety, rear-proximity radar, ESP32-S3, Bluetooth Low Energy, "
        "mmWave sensor, Flutter, embedded systems, mobile computing"
    )
    run.font.name = "Times New Roman"
    run.font.size = Pt(10)

    # ── 1. Introduction ──────────────────────────────────────────────────────
    add_ieee_section(doc, "I", "INTRODUCTION")
    add_ieee_section(doc, "I.A", "Problem Statement", [
        ("Rear-end collisions account for approximately 30% of all police-reported "
         "motor vehicle crashes in the United States annually, according to NHTSA data. "
         "While modern vehicles increasingly incorporate factory-installed reverse cameras "
         "and ultrasonic parking sensors, aftermarket solutions for older vehicles or "
         "non-standard use cases remain fragmented between expensive commercial units and "
         "hobbyist projects that lack cohesive system integration. Drivers of vans, trucks, "
         "and vehicles with restricted rear visibility face elevated risk during parking, "
         "trailer hitching, and low-speed maneuvers, particularly when children, pets, or "
         "low-lying obstacles are present behind the vehicle. Existing ultrasonic sensors "
         "offer limited range (typically < 2.5 m) and can be adversely affected by weather "
         "or surface texture. A low-cost, open, and extensible system that provides real-time "
         "distance feedback with finer resolution and greater range could substantially "
         "improve situational awareness in these scenarios.", None),
    ])
    add_ieee_section(doc, "I.B", "Solution", [
        ("StreetRadar is an open embedded system comprising (1) an ESP32-S3 microcontroller "
         "running custom C firmware built on ESP-IDF v5.5 with the Apache NimBLE Bluetooth stack; "
         "(2) a 24 GHz mmWave presence radar sensor (HLK-LD2410C or HLK-LD2420) connected over "
         "UART; and (3) a companion Flutter mobile application that communicates with the "
         "ESP32 over BLE. The firmware reads engineering-mode radar frames containing per-gate "
         "moving and stationary energy values, formats the data as JSON, and pushes "
         "notifications to the mobile app at a 500 ms interval. The app presents a live "
         "top-down lane view with color-coded distance zones (red < 3 m, orange 3--6 m, "
         "green > 6 m), a per-gate energy bar chart, and a configurable alert system that "
         "classifies proximity events as info, warning, or critical based on distance "
         "thresholds. The entire system operates offline with no cloud connectivity, making "
         "it suitable for deployment in areas with limited cellular coverage.", None),
    ])

    # ── 2. Challenges ───────────────────────────────────────────────────────
    add_ieee_section(doc, "II", "CHALLENGES")

    add_ieee_section(doc, "II.A", "BLE MTU and Notification Reliability", [
        ("Bluetooth Low Energy notifications use the ATT protocol, which constrains each "
         "notification payload to the negotiated ATT MTU minus three bytes. The default MTU of "
         "23 bytes permits only a 20-byte payload — smaller than the typical radar JSON frame "
         "(100--140 bytes). The NimBLE stack on the ESP32 must request an MTU exchange "
         "immediately after connection to raise the MTU to 185 bytes before notifications can "
         "be dispatched. Without this step, the firmware silently drops notifications that "
         "exceed the maximum PDU size, leading to a perceived connection failure on the mobile "
         "side. The firmware must also handle the race condition where the MTU exchange "
         "completes asynchronously after the first subscribe.", None),
    ])

    add_ieee_section(doc, "II.B", "Sensor Heterogeneity", [
        ("StreetRadar supports two radar models with different frame formats, gate counts, "
         "and baud rates. The HLK-LD2410C reports 5 hardware gates (9 in engineering mode) "
         "at 256,000 baud, while the HLK-LD2420 reports 8 gates at 115,200 baud. Each sensor "
         "has distinct sensitivity configuration commands and engineering-mode enable sequences. "
         "The firmware must abstract these differences at compile time via Kconfig preprocessor "
         "directives while presenting a uniform JSON schema to the mobile application, so that "
         "the Flutter code can consume data from either sensor without modification.", None),
    ])

    add_ieee_section(doc, "II.C", "Cross-Task Data Synchronization", [
        ("The ESP32 firmware runs three concurrent FreeRTOS tasks — a radar UART reader, a "
         "periodic BLE notifier, and the NimBLE host stack — that concurrently access a shared "
         "radar snapshot structure. Simultaneous reads and writes to the snapshot from the "
         "reader task (which updates it at each received radar frame) and the notifier task "
         "(which serializes it to JSON every 500 ms) produce corrupted data unless protected by "
         "a mutex. Furthermore, the NimBLE host stack is not thread-safe; BLE API calls must be "
         "deferred to the NimBLE host task via the NPL event queue rather than issued directly "
         "from the reader task.", None),
    ])

    # ── 3. System Design ────────────────────────────────────────────────────
    add_ieee_section(doc, "III", "SYSTEM DESIGN")

    add_ieee_section(doc, "III.A", "Architecture Overview", [
        ("StreetRadar follows a two-tier architecture. The bottom tier is the ESP32-S3 "
         "microcontroller running ESP-IDF v5.5, which acts as both the radar sensor interface "
         "and a BLE peripheral. The top tier is a Flutter mobile application for Android and iOS "
         "that implements the BLE central role and provides the user interface. Communication "
         "uses a single custom GATT primary service with one characteristic supporting both "
         "READ and NOTIFY properties. The data flow is unidirectional: the ESP32 reads radar "
         "frames from the UART at 50 ms polling intervals, parses engineering or basic frames, "
         "stores the result in a mutex-protected snapshot, and periodically pushes JSON "
         "notifications over BLE to any subscribed central. The mobile app receives these "
         "notifications through the flutter_blue_plus library, deserializes them into a "
         "RadarData model, and propagates changes through Flutter's ChangeNotifier pattern "
         "to the three UI screens (Home, Radar, Alerts).", None),
    ])

    add_ieee_section(doc, "III.B", "ESP32 Firmware (hardware/main/streetradar.c:719)", [
        ("The firmware entry point app_main initializes NVS flash, the NimBLE stack, and "
         "creates two mutex-protected shared data structures: g_radar (the latest radar "
         "snapshot) and g_notify_json (the pending notification buffer). After NimBLE "
         "initialization, it configures UART1 at the sensor-specific baud rate (256,000 or "
         "115,200) via radar_uart_init and sends configuration commands to the sensor "
         "through sensor_init. The radar sensor is placed into engineering mode using a "
         "0x62 command (line 86--87), which enables per-gate energy reporting beyond the "
         "basic moving/static distance values.", None),
        ("Two FreeRTOS tasks are then spawned. The radar_read_task (line 547) continuously "
         "reads UART bytes into a circular stream buffer, searches for the LD2410 data frame "
         "header (0xF4F3F2F1), validates the footer (0xF8F7F6F5), and parses either "
         "engineering (type 0x01) or basic (type 0x02) frames. For engineering frames, it "
         "extracts the target state, moving/static distances in cm, energy levels, and the "
         "full per-gate energy arrays (up to 9 gates). The snapshot is written under mutex "
         "and immediately serialized to JSON via radar_format_json_locked (line 140). The "
         "radar_ble_task (line 351) runs every 500 ms, reads the latest snapshot, formats it "
         "as JSON, and enqueues a notification onto the NimBLE host event queue through "
         "ble_notify_radar_async (line 193). This indirection is critical: direct calls to "
         "ble_gatts_notify_custom from the radar task would corrupt the NimBLE host state "
         "because the stack is not thread-safe.", None),
        ("The BLE GATT service (line 228--245) defines one primary service with a 128-bit "
         "UUID and one characteristic with READ and NOTIFY flags. The characteristic access "
         "callback (line 210) serves the current radar JSON on read. The GAP event handler "
         "(line 268) manages connection and disconnection events, initiates MTU exchange "
         "immediately after connect (line 279--280) with a preferred MTU of 185 bytes, tracks "
         "the subscribed state via CCCD updates, and restarts advertising on disconnect. The "
         "MTU negotiation is essential because the default 23-byte MTU limits notifications to "
         "20 bytes, which is smaller than the typical 100--140 byte JSON payload.", None),
    ])

    add_ieee_section(doc, "III.C", "BLE Service & Data Streaming (lib/services/esp32_service.dart:18)", [
        ("The Esp32Service class extends ChangeNotifier and manages the BLE lifecycle from the "
         "mobile side. startScan (line 44) requests Bluetooth and location permissions, checks "
         "adapter state, and initiates a device discovery scan filtered by the device name "
         "'StreetRadar'. Discovered devices are exposed via scannedDevices for the UI to "
         "render. connectToDevice (line 130) connects to a selected device, discovers services, "
         "locates the radar characteristic by excluding standard 1800/1801 services and "
         "searching for a characteristic with notify property (_findRadarCharacteristic, "
         "line 227), and subscribes to notifications via setNotifyValue(true).", None),
        ("Radar data arrives as byte arrays through the onValueReceived stream, which is "
         "routed to _onRadarData (line 276). This method handles the BLE streaming reality "
         "where a single JSON object may be split across multiple notification packets: it "
         "accumulates bytes in a StringBuffer, scans for balanced braces, extracts complete "
         "JSON objects, and retains trailing bytes for the next packet. Valid JSON messages "
         "with type field 'r' are deserialized into RadarData via fromJson and trigger "
         "notifyListeners to update the UI. This design ensures robust streaming even with "
         "variable BLE throughput and occasional packet fragmentation.", None),
    ])

    add_ieee_section(doc, "III.D", "Data Model (lib/models/radar_data.dart:5)", [
        ("The RadarData class encapsulates the complete sensor state. Its fields include "
         "gateCount (9 for LD2410C engineering mode, 16 for LD2420), per-gate moving and "
         "static energy arrays, targetState (none, moving, stationary, both), and aggregate "
         "moving/static distance and energy values. The fromJson factory (line 31) parses the "
         "compact JSON schema produced by the firmware fields: 'gn' for gate count, 'mg' and "
         "'sg' for gate energy arrays, 'md'/'me' for moving distance and energy, 'sd'/'se' for "
         "static. The class exposes computed properties including gateWidthM (0.75 m for "
         "LD2410C, 0.70 m for LD2420), maxRangeM (gateCount * gateWidthM), nearestDistanceM "
         "(which prefers the reported moving/static distance but falls back to a gate-energy "
         "peak estimate), and hasDetection (sensor reports energy above the noise floor of 5). "
         "The AlertEvent class (line 96) models a discrete proximity event with timestamp, "
         "object label, distance, confidence, radar-backing flag, and severity level. Its "
         "title and subtitle properties generate human-readable summaries for the UI.", None),
    ])

    add_ieee_section(doc, "III.E", "Alerts & Risk Assessment (lib/services/alert_controller.dart:6)", [
        ("The AlertController extends ChangeNotifier and registers as a listener on the "
         "Esp32Service via attachDevice (line 14). On each radar data update, _checkAlerts "
         "(line 29) evaluates three criteria: (1) the target must be moving or both moving and "
         "stationary — stationary objects are suppressed to avoid false alerts from roadside "
         "furniture; (2) the moving distance must exceed zero; (3) the distance must fall below "
         "one of three thresholds. Critical alerts (< 2 m) reflect immediate collision risk, "
         "warning alerts (2--4 m) indicate nearby objects, and info alerts (4--7 m) provide "
         "situational awareness. A per-severity cooldown timer (2 s for critical, 5 s for "
         "warning and info) prevents notification spam. The alert history is limited to 200 "
         "entries in a FIFO list. Each alert carries a confidence value derived from the "
         "normalized moving energy and is tagged as radar-backed.", None),
    ])

    add_ieee_section(doc, "III.F", "Mobile UI & State Management", [
        ("The Flutter application uses Provider for state management. The MultiProvider in "
         "main.dart (line 16--29) creates an Esp32Service and a ChangeNotifierProxyProvider "
         "that connects AlertController to Esp32Service. The main shell (_Shell, line 56) "
         "renders three screens via IndexedStack and a NavigationBar with a badge on the "
         "Alerts tab showing the critical alert count.", None),
        ("The Home screen (lib/screens/home_screen.dart:9) displays a greeting, a safety score "
         "card that computes a 40--100 score from alert frequency in the last 30 minutes, "
         "a stats row showing total/critical/warning counts, and a device status card. The "
         "status card includes a device list populated by BLE scan results with individual "
         "'Connect' buttons that trigger Esp32Service.connectToDevice.", None),
        ("The Radar screen (lib/screens/radar_screen.dart:6) is the primary visualization. "
         "It combines a top-down lane view (_RearRadarVisualization) that animates detected "
         "vehicles along a vertical track proportional to distance using "
         "TweenAnimationBuilder with a 350 ms cubic ease-out curve, a gate energy bar chart "
         "(_GateBarChart via _GateBarPainter) that renders red and blue bars for moving and "
         "static energy at each distance gate, a detected objects list, and a range legend. "
         "The lane painter (_RearLanePainter, line 414) draws three distance zones with "
         "semi-transparent overlays (red < 3 m, orange 3--6 m, green > 6 m), lane boundary "
         "lines, a dashed center line, and distance tick marks. When no target is present but "
         "the device is connected, it renders a scanning pulse animation.", None),
        ("The Alerts screen (lib/screens/alerts_screen.dart:7) shows a filterable history of "
         "alert events with severity badges (Critical, Warning, Info) that act as toggles to "
         "filter the list. Each alert row displays the severity color, title, distance, "
         "confidence, radar-backing indicator, and a relative timestamp. The list is backed by "
         "the AlertController's FIFO alert history.", None),
    ])

    # ── 4. Experiments [TODO] ───────────────────────────────────────────────
    add_ieee_section(doc, "IV", "EXPERIMENTS")
    h = doc.add_heading("[TODO: experimental results]", level=3)
    for r in h.runs:
        r.font.size = Pt(10)
        r.font.name = "Times New Roman"
    add_body(doc,
        "[TODO: This section will describe experimental validation including: "
        "(1) distance accuracy compared against ground-truth measurements at 0.5 m intervals "
        "from 0.5 m to 6.0 m; (2) BLE notification latency measured with packet capture; "
        "(3) power consumption profiling of the ESP32-S3 in active and power-managed modes; "
        "(4) real-world driving trials in parking lot and residential street scenarios. "
        "Data collection and analysis are pending.]"
    )

    # ── 5. Related Work [TODO] ──────────────────────────────────────────────
    add_ieee_section(doc, "V", "RELATED WORK")
    h = doc.add_heading("[TODO: related works]", level=3)
    for r in h.runs:
        r.font.size = Pt(10)
        r.font.name = "Times New Roman"
    add_body(doc,
        "[TODO: This section will review prior work on: (1) aftermarket vehicular proximity "
        "sensing systems; (2) mmWave radar for short-range automotive applications; "
        "(3) BLE-based sensor telemetry in embedded systems; (4) mobile companion apps for "
        "automotive aftermarket hardware. Relevant papers will be cited from the automotive "
        "safety, embedded systems, and mobile computing literature.]"
    )

    # ── 6. Conclusions ──────────────────────────────────────────────────────
    add_ieee_section(doc, "VI", "CONCLUSIONS")

    add_ieee_section(doc, "VI.A", "Limitations and Future Work", [
        ("Several limitations remain. The current firmware supports only the HLK-LD2410C and "
         "HLK-LD2420 sensors; other 24 GHz radar modules require firmware adaptation. The BLE "
         "notification rate is fixed at 2 Hz, which may miss fast-moving objects during high-"
         "speed approach. The mobile app requires Android and is not yet tested on iOS due to "
         "BLE background-mode restrictions. The alert system currently labels all detected "
         "objects as 'Vehicle' without classification — vision-based object recognition could "
         "differentiate pedestrians, cyclists, and vehicles. Future work includes adding "
         "on-device object classification via TensorFlow Lite on the mobile app, implementing "
         "a Wi-Fi-based alternative communication channel for higher bandwidth (e.g., camera "
         "frame streaming), and supporting multiple radar sensors for 360-degree coverage. "
         "Real-world experimental validation with quantitative accuracy metrics is a critical "
         "next step.", None),
    ])

    add_ieee_section(doc, "VI.B", "Concluding Remarks", [
        ("StreetRadar demonstrates that a complete rear-proximity radar system can be built "
         "from low-cost off-the-shelf components — an ESP32-S3 ($15), an HLK-LD2410C sensor "
         "($12), and a standard smartphone — without cloud dependency or proprietary software. "
         "The system architecture cleanly separates firmware concerns (radar parsing, BLE "
         "streaming) from mobile concerns (visualization, alerting) through a compact JSON "
         "schema over BLE. The design addresses real embedded challenges: cross-task data "
         "synchronization with FreeRTOS mutexes, MTU-constrained BLE notifications with async "
         "event queue indirection, sensor heterogeneity via compile-time configuration, and "
         "robust JSON streaming across packet boundaries. StreetRadar is released as open-source "
         "hardware and software to enable community extension and experimental validation.", None),
    ])

    # ── REFERENCES ──────────────────────────────────────────────────────────
    h = doc.add_heading("REFERENCES", level=1)
    for r in h.runs:
        r.font.size = Pt(10)
        r.font.name = "Times New Roman"
    add_body(doc, "[TODO: References to be added — NHTSA crash statistics, LD2410C datasheet, "
                  "ESP-IDF documentation, NimBLE stack references, Flutter/Provider documentation.]")

    # Save
    path = os.path.join(OUT_DIR, "output_paper.docx")
    doc.save(path)
    print(f"DOCX saved to {path}")
    return path


# ── LaTeX generation ─────────────────────────────────────────────────────────

def generate_latex():
    latex = r"""\documentclass[conference]{IEEEtran}
\usepackage{cite}
\usepackage{graphicx}
\usepackage{amsmath}
\usepackage{hyperref}

\title{StreetRadar: A BLE-Connected Rear-Proximity Radar System for Vehicle Safety Using ESP32-S3 and 24 GHz mmWave Sensors}

\author{
  \IEEEauthorblockN{[Author names]}
  \IEEEauthorblockA{[Affiliation]\\
    [Corresponding author email]}
}

\begin{document}
\maketitle

\begin{abstract}
Rear-end collisions represent a significant category of vehicular accidents, particularly during parking and low-speed maneuvers where driver visibility is limited. This paper presents StreetRadar, an end-to-end embedded system that combines a 24 GHz mmWave radar sensor (HLK-LD2410C or HLK-LD2420) with a Bluetooth Low Energy (BLE) bridge running on an ESP32-S3 microcontroller and a companion mobile application built with Flutter. The ESP32 firmware reads radar telemetry over UART at up to 256 kbps, parses both basic and engineering-mode frames, serializes the data into compact JSON payloads, and streams them via BLE notifications at 2 Hz. The mobile app discovers and connects to the radar unit through a custom GATT service, renders a real-time top-down lane visualization with distance-gated color zones, displays per-gate moving and stationary energy profiles, and generates severity-graded proximity alerts with configurable cooldown periods. The system operates entirely on-device with no cloud dependency, achieves sub-meter distance resolution over a 3.75--6.0 m range, and supports two sensor models with different gate counts. We describe the firmware architecture, the BLE notification design that avoids common MTU pitfalls, the cross-platform mobile UI, and the alert controller logic. Experimental results and related work are left as stubs for future completion.
\end{abstract}

\begin{IEEEkeywords}
Vehicular safety, rear-proximity radar, ESP32-S3, Bluetooth Low Energy, mmWave sensor, Flutter, embedded systems, mobile computing.
\end{IEEEkeywords}

\section{Introduction}

\subsection{Problem Statement}

Rear-end collisions account for approximately 30\% of all police-reported motor vehicle crashes in the United States annually, according to NHTSA data. While modern vehicles increasingly incorporate factory-installed reverse cameras and ultrasonic parking sensors, aftermarket solutions for older vehicles or non-standard use cases remain fragmented between expensive commercial units and hobbyist projects that lack cohesive system integration. Drivers of vans, trucks, and vehicles with restricted rear visibility face elevated risk during parking, trailer hitching, and low-speed maneuvers, particularly when children, pets, or low-lying obstacles are present behind the vehicle. Existing ultrasonic sensors offer limited range (typically < 2.5 m) and can be adversely affected by weather or surface texture. A low-cost, open, and extensible system that provides real-time distance feedback with finer resolution and greater range could substantially improve situational awareness in these scenarios.

\subsection{Solution}

StreetRadar is an open embedded system comprising (1) an ESP32-S3 microcontroller running custom C firmware built on ESP-IDF v5.5 with the Apache NimBLE Bluetooth stack; (2) a 24 GHz mmWave presence radar sensor (HLK-LD2410C or HLK-LD2420) connected over UART; and (3) a companion Flutter mobile application that communicates with the ESP32 over BLE. The firmware reads engineering-mode radar frames containing per-gate moving and stationary energy values, formats the data as JSON, and pushes notifications to the mobile app at a 500 ms interval. The app presents a live top-down lane view with color-coded distance zones (red < 3 m, orange 3--6 m, green > 6 m), a per-gate energy bar chart, and a configurable alert system that classifies proximity events as info, warning, or critical based on distance thresholds. The entire system operates offline with no cloud connectivity, making it suitable for deployment in areas with limited cellular coverage.

\section{Challenges}

\subsection{BLE MTU and Notification Reliability}

Bluetooth Low Energy notifications use the ATT protocol, which constrains each notification payload to the negotiated ATT MTU minus three bytes. The default MTU of 23 bytes permits only a 20-byte payload --- smaller than the typical radar JSON frame (100--140 bytes). The NimBLE stack on the ESP32 must request an MTU exchange immediately after connection to raise the MTU to 185 bytes before notifications can be dispatched. Without this step, the firmware silently drops notifications that exceed the maximum PDU size, leading to a perceived connection failure on the mobile side. The firmware must also handle the race condition where the MTU exchange completes asynchronously after the first subscribe.

\subsection{Sensor Heterogeneity}

StreetRadar supports two radar models with different frame formats, gate counts, and baud rates. The HLK-LD2410C reports 5 hardware gates (9 in engineering mode) at 256,000 baud, while the HLK-LD2420 reports 8 gates at 115,200 baud. Each sensor has distinct sensitivity configuration commands and engineering-mode enable sequences. The firmware must abstract these differences at compile time via Kconfig preprocessor directives while presenting a uniform JSON schema to the mobile application, so that the Flutter code can consume data from either sensor without modification.

\subsection{Cross-Task Data Synchronization}

The ESP32 firmware runs three concurrent FreeRTOS tasks --- a radar UART reader, a periodic BLE notifier, and the NimBLE host stack --- that concurrently access a shared radar snapshot structure. Simultaneous reads and writes to the snapshot from the reader task (which updates it at each received radar frame) and the notifier task (which serializes it to JSON every 500 ms) produce corrupted data unless protected by a mutex. Furthermore, the NimBLE host stack is not thread-safe; BLE API calls must be deferred to the NimBLE host task via the NPL event queue rather than issued directly from the reader task.

\section{System Design}

\subsection{Architecture Overview}

StreetRadar follows a two-tier architecture. The bottom tier is the ESP32-S3 microcontroller running ESP-IDF v5.5, which acts as both the radar sensor interface and a BLE peripheral. The top tier is a Flutter mobile application for Android and iOS that implements the BLE central role and provides the user interface. Communication uses a single custom GATT primary service with one characteristic supporting both READ and NOTIFY properties. The data flow is unidirectional: the ESP32 reads radar frames from the UART at 50 ms polling intervals, parses engineering or basic frames, stores the result in a mutex-protected snapshot, and periodically pushes JSON notifications over BLE to any subscribed central. The mobile app receives these notifications through the flutter\_blue\_plus library, deserializes them into a RadarData model, and propagates changes through Flutter's ChangeNotifier pattern to the three UI screens (Home, Radar, Alerts).

\subsection{ESP32 Firmware}

The firmware entry point \texttt{app\_main} initializes NVS flash, the NimBLE stack, and creates two mutex-protected shared data structures: \texttt{g\_radar} (the latest radar snapshot) and \texttt{g\_notify\_json} (the pending notification buffer). After NimBLE initialization, it configures UART1 at the sensor-specific baud rate (256,000 or 115,200) via \texttt{radar\_uart\_init} and sends configuration commands to the sensor through \texttt{sensor\_init}. The radar sensor is placed into engineering mode using a 0x62 command, which enables per-gate energy reporting beyond the basic moving/static distance values.

Two FreeRTOS tasks are then spawned. The \texttt{radar\_read\_task} continuously reads UART bytes into a circular stream buffer, searches for the LD2410 data frame header (0xF4F3F2F1), validates the footer (0xF8F7F6F5), and parses either engineering (type 0x01) or basic (type 0x02) frames. For engineering frames, it extracts the target state, moving/static distances in cm, energy levels, and the full per-gate energy arrays (up to 9 gates). The \texttt{radar\_ble\_task} runs every 500 ms, reads the latest snapshot, formats it as JSON, and enqueues a notification onto the NimBLE host event queue through \texttt{ble\_notify\_radar\_async}. This indirection is critical: direct calls to \texttt{ble\_gatts\_notify\_custom} from the radar task would corrupt the NimBLE host state because the stack is not thread-safe.

The BLE GATT service defines one primary service with a 128-bit UUID and one characteristic with READ and NOTIFY flags. The GAP event handler manages connection and disconnection events, initiates MTU exchange immediately after connect with a preferred MTU of 185 bytes, tracks the subscribed state via CCCD updates, and restarts advertising on disconnect.

\subsection{BLE Service \& Data Streaming}

The \texttt{Esp32Service} class extends ChangeNotifier and manages the BLE lifecycle from the mobile side. \texttt{startScan} requests Bluetooth and location permissions, checks adapter state, and initiates a device discovery scan filtered by the device name 'StreetRadar'. \texttt{connectToDevice} connects to a selected device, discovers services, locates the radar characteristic by excluding standard 1800/1801 services and searching for a characteristic with notify property, and subscribes to notifications.

Radar data arrives as byte arrays through the \texttt{onValueReceived} stream. The handler accumulates bytes in a StringBuffer, scans for balanced braces, extracts complete JSON objects, and retains trailing bytes for the next packet. This design ensures robust streaming even with variable BLE throughput and occasional packet fragmentation.

\subsection{Data Model}

The \texttt{RadarData} class encapsulates the complete sensor state with fields for gateCount, per-gate moving/static energy arrays, targetState, and aggregate distance/energy values. The \texttt{fromJson} factory parses the compact JSON schema produced by the firmware. Computed properties include \texttt{gateWidthM} (0.75 m for LD2410C, 0.70 m for LD2420), \texttt{maxRangeM}, \texttt{nearestDistanceM}, and \texttt{hasDetection}. The \texttt{AlertEvent} class models a discrete proximity event with severity level, timestamp, and human-readable title/subtitle generators.

\subsection{Alerts \& Risk Assessment}

The \texttt{AlertController} registers as a listener on Esp32Service and evaluates each radar update against three distance thresholds: critical (< 2 m), warning (2--4 m), and info (4--7 m). Only moving targets trigger alerts; stationary objects are suppressed to avoid false positives. A per-severity cooldown (2 s critical, 5 s warning/info) prevents notification spam. The FIFO alert history is capped at 200 entries, and each alert carries a confidence value derived from normalized moving energy.

\subsection{Mobile UI \& State Management}

The Flutter app uses Provider for state management. The main shell renders three screens via IndexedStack and a NavigationBar. The Home screen shows a safety score card (computed from recent alert frequency), device status, and BLE scan results. The Radar screen combines a top-down lane visualization with animated detected vehicles, a gate energy bar chart, and distance zone overlays (red < 3 m, orange 3--6 m, green > 6 m). The Alerts screen provides a filterable history with severity badges.

\section{Experiments}
\subsection*{[TODO: experimental results]}

[TODO: This section will describe experimental validation including: (1) distance accuracy compared against ground-truth measurements at 0.5 m intervals from 0.5 m to 6.0 m; (2) BLE notification latency measured with packet capture; (3) power consumption profiling of the ESP32-S3 in active and power-managed modes; (4) real-world driving trials in parking lot and residential street scenarios. Data collection and analysis are pending.]

\section{Related Work}
\subsection*{[TODO: related works]}

[TODO: This section will review prior work on: (1) aftermarket vehicular proximity sensing systems; (2) mmWave radar for short-range automotive applications; (3) BLE-based sensor telemetry in embedded systems; (4) mobile companion apps for automotive aftermarket hardware. Relevant papers will be cited from the automotive safety, embedded systems, and mobile computing literature.]

\section{Conclusions}

\subsection{Limitations and Future Work}

Several limitations remain. The current firmware supports only the HLK-LD2410C and HLK-LD2420 sensors; other 24 GHz radar modules require firmware adaptation. The BLE notification rate is fixed at 2 Hz, which may miss fast-moving objects during high-speed approach. The mobile app requires Android and is not yet tested on iOS due to BLE background-mode restrictions. The alert system currently labels all detected objects as 'Vehicle' without classification --- vision-based object recognition could differentiate pedestrians, cyclists, and vehicles. Future work includes adding on-device object classification via TensorFlow Lite on the mobile app, implementing a Wi-Fi-based alternative communication channel for higher bandwidth (e.g., camera frame streaming), and supporting multiple radar sensors for 360-degree coverage. Real-world experimental validation with quantitative accuracy metrics is a critical next step.

\subsection{Concluding Remarks}

StreetRadar demonstrates that a complete rear-proximity radar system can be built from low-cost off-the-shelf components --- an ESP32-S3 (\$15), an HLK-LD2410C sensor (\$12), and a standard smartphone --- without cloud dependency or proprietary software. The system architecture cleanly separates firmware concerns (radar parsing, BLE streaming) from mobile concerns (visualization, alerting) through a compact JSON schema over BLE. The design addresses real embedded challenges: cross-task data synchronization with FreeRTOS mutexes, MTU-constrained BLE notifications with async event queue indirection, sensor heterogeneity via compile-time configuration, and robust JSON streaming across packet boundaries. StreetRadar is released as open-source hardware and software to enable community extension and experimental validation.

\begin{thebibliography}{00}
\bibitem{todo1} [TODO: NHTSA crash statistics]
\bibitem{todo2} [TODO: HLK-LD2410C datasheet]
\bibitem{todo3} [TODO: ESP-IDF programming guide]
\bibitem{todo4} [TODO: Apache NimBLE documentation]
\bibitem{todo5} [TODO: Flutter / flutter\_blue\_plus documentation]
\end{thebibliography}

\end{document}
"""
    path = os.path.join(OUT_DIR, "output_paper.tex")
    with open(path, "w") as f:
        f.write(latex)
    print(f"LaTeX saved to {path}")
    return path


if __name__ == "__main__":
    docx_path = generate_docx()
    tex_path = generate_latex()
    print(f"\nGenerated:\n  {docx_path}\n  {tex_path}")
