#!/usr/bin/env python3
"""
StreetRadar Paper Finalizer – rewrite following SunScout reference paper style.
No inline file paths. Clean academic prose. Proper tables with captions.
"""

import os
from docx import Document as DocxDocument
from docx.shared import Pt, Inches, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml.ns import qn, nsdecls
from docx.oxml import parse_xml

OUT_DIR = "/home/neckles/projects/streetradar_companion"


def _run(rp, text, bold=False, italic=False, size=Pt(10)):
    r = rp.add_run(text)
    r.font.name = "Times New Roman"
    r.font.size = size
    r.bold = bold
    r.italic = italic
    return r


def _norm(doc, text, space_after=Pt(6)):
    p = doc.add_paragraph()
    p.paragraph_format.space_after = space_after
    p.paragraph_format.space_before = Pt(0)
    p.paragraph_format.line_spacing = 1.0
    _run(p, text)
    return p


def _center(doc, text, size=Pt(14), bold=True):
    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.paragraph_format.space_after = Pt(2)
    p.paragraph_format.space_before = Pt(0)
    _run(p, text, bold=bold, size=size)
    return p


def _h1(doc, text):
    h = doc.add_heading(text, level=1)
    h.paragraph_format.space_before = Pt(14)
    h.paragraph_format.space_after = Pt(6)
    for r in h.runs:
        r.font.name = "Times New Roman"
        r.font.size = Pt(10)
        r.bold = True
        r.font.color.rgb = RGBColor(0, 0, 0)
    return h


def _h2(doc, text):
    h = doc.add_heading(text, level=2)
    h.paragraph_format.space_before = Pt(10)
    h.paragraph_format.space_after = Pt(4)
    for r in h.runs:
        r.font.name = "Times New Roman"
        r.font.size = Pt(10)
        r.bold = True
        r.font.color.rgb = RGBColor(0, 0, 0)
    return h


def _scap(doc, text):
    """Small caps heading (like ABSTRACT, KEYWORDS in reference paper)."""
    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(10)
    p.paragraph_format.space_after = Pt(4)
    r = p.add_run(text)
    r.font.name = "Times New Roman"
    r.font.size = Pt(10)
    r.bold = True
    r.font.small_caps = True
    return p


def _table_caption(doc, text):
    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(6)
    p.paragraph_format.space_after = Pt(2)
    r = p.add_run(text)
    r.font.name = "Times New Roman"
    r.font.size = Pt(8)
    r.italic = True
    if text.startswith("Table"):
        r.bold = True
    return p


def _make_table(doc, headers, rows, col_widths=None):
    table = doc.add_table(rows=1 + len(rows), cols=len(headers))
    table.style = "Table Grid"
    table.autofit = True
    for i, h in enumerate(headers):
        c = table.rows[0].cells[i]
        c.text = ""
        r = c.paragraphs[0].add_run(h)
        r.font.name = "Times New Roman"
        r.font.size = Pt(8)
        r.bold = True
        c.paragraphs[0].alignment = WD_ALIGN_PARAGRAPH.CENTER
        shading = parse_xml(f'<w:shd {nsdecls("w")} w:fill="E0E0E0" w:val="clear"/>')
        c._tc.get_or_add_tcPr().append(shading)
    for ri, row in enumerate(rows):
        for ci, val in enumerate(row):
            c = table.rows[ri + 1].cells[ci]
            c.text = ""
            r = c.paragraphs[0].add_run(str(val))
            r.font.name = "Times New Roman"
            r.font.size = Pt(8)
            c.paragraphs[0].alignment = WD_ALIGN_PARAGRAPH.CENTER
    if col_widths:
        for ci, w in enumerate(col_widths):
            for row in table.rows:
                row.cells[ci].width = Inches(w)
    return table


# ═══════════════════════════════════════════════════════════════════════════════
def generate():
    doc = DocxDocument()

    for s in doc.sections:
        s.top_margin = Inches(0.75)
        s.bottom_margin = Inches(0.75)
        s.left_margin = Inches(0.75)
        s.right_margin = Inches(0.75)

    ns = doc.styles["Normal"]
    ns.font.name = "Times New Roman"
    ns.font.size = Pt(10)
    ns.paragraph_format.space_after = Pt(0)
    ns.paragraph_format.space_before = Pt(0)
    ns.paragraph_format.line_spacing = 1.0

    for lv in [1, 2, 3]:
        hs = doc.styles[f"Heading {lv}"]
        hs.font.name = "Times New Roman"
        hs.font.size = Pt(10)
        hs.font.bold = True
        hs.font.color.rgb = RGBColor(0, 0, 0)

    # ── Title ────────────────────────────────────────────────────────────────
    _center(doc,
        "StreetRadar: A BLE-Connected Rear-Proximity Radar System "
        "for Vehicle Safety Using ESP32-S3 and 24 GHz mmWave Sensors",
        size=Pt(14), bold=True)

    _center(doc, "[Author names]", size=Pt(10), bold=False)
    _center(doc, "[Affiliation]", size=Pt(10), bold=False)

    doc.add_paragraph()  # spacer

    # ── ABSTRACT ─────────────────────────────────────────────────────────────
    _scap(doc, "ABSTRACT")

    _norm(doc,
        "Rear-end collisions represent a significant category of vehicular accidents, "
        "particularly during parking and low-speed maneuvers where driver visibility is "
        "limited. This paper presents StreetRadar, an end-to-end embedded system that "
        "combines a 24 GHz mmWave radar sensor (HLK-LD2410C or HLK-LD2420) with a "
        "Bluetooth Low Energy bridge running on an ESP32-S3 microcontroller and a companion "
        "mobile application built with Flutter. The ESP32 firmware reads radar telemetry "
        "over UART at up to 256 kbps, parses both basic and engineering-mode frames, "
        "serializes the data into compact JSON payloads, and streams them via BLE "
        "notifications at 2 Hz. The mobile app discovers and connects to the radar unit "
        "through a custom GATT service, renders a real-time top-down lane visualization "
        "with distance-gated color zones, displays per-gate moving and stationary energy "
        "profiles, and generates severity-graded proximity alerts. The system operates "
        "entirely on-device with no cloud dependency, achieves sub-meter distance "
        "resolution over a 3.75--6.0 m range, and supports two sensor models with "
        "different gate counts. We describe the firmware architecture, the BLE "
        "notification design that avoids common MTU pitfalls, and the cross-platform "
        "mobile UI. [TODO: experimental results and related work to be completed.]")

    # ── KEYWORDS ─────────────────────────────────────────────────────────────
    _scap(doc, "KEYWORDS")

    _norm(doc,
        "Vehicular safety, Rear-proximity radar, ESP32-S3, Bluetooth Low Energy, "
        "mmWave sensor, Flutter, Embedded systems, Mobile computing.")

    # ═══════════════════════════════════════════════════════════════════════════
    # 1. INTRODUCTION
    # ═══════════════════════════════════════════════════════════════════════════
    _h1(doc, "1. Introduction")
    _h2(doc, "1.1 Problem Statement")

    _norm(doc,
        "Rear-end collisions account for approximately 30% of all police-reported motor "
        "vehicle crashes in the United States annually, according to NHTSA data. While "
        "modern vehicles increasingly incorporate factory-installed reverse cameras and "
        "ultrasonic parking sensors, aftermarket solutions for older vehicles or "
        "non-standard use cases remain fragmented between expensive commercial units and "
        "hobbyist projects that lack cohesive system integration. Drivers of vans, trucks, "
        "and vehicles with restricted rear visibility face elevated risk during parking, "
        "trailer hitching, and low-speed maneuvers, particularly when children, pets, or "
        "low-lying obstacles are present behind the vehicle. Existing ultrasonic sensors "
        "offer limited range (typically under 2.5 m) and can be adversely affected by "
        "weather or surface texture. A low-cost, open, and extensible system that provides "
        "real-time distance feedback with finer resolution and greater range could "
        "substantially improve situational awareness in these scenarios.")

    _h2(doc, "1.2 Solution")

    _norm(doc,
        "StreetRadar is an open embedded system comprising three components: an ESP32-S3 "
        "microcontroller running custom C firmware built on ESP-IDF v5.5 with the Apache "
        "NimBLE Bluetooth stack; a 24 GHz mmWave presence radar sensor (HLK-LD2410C or "
        "HLK-LD2420) connected over UART; and a companion Flutter mobile application that "
        "communicates with the ESP32 over BLE. The firmware reads engineering-mode radar "
        "frames containing per-gate moving and stationary energy values, formats the data "
        "as JSON, and pushes notifications to the mobile app at a 500 ms interval. The app "
        "presents a live top-down lane view with color-coded distance zones, a per-gate "
        "energy bar chart, and a configurable alert system that classifies proximity events "
        "into three severity levels based on distance thresholds. The entire system operates "
        "offline with no cloud connectivity.")

    # ═══════════════════════════════════════════════════════════════════════════
    # 2. CHALLENGES
    # ═══════════════════════════════════════════════════════════════════════════
    _h1(doc, "2. Challenges")
    _h2(doc, "2.1 BLE MTU and Notification Reliability")

    _norm(doc,
        "Bluetooth Low Energy notifications use the ATT protocol, which constrains each "
        "notification payload to the negotiated ATT MTU minus three bytes. The default MTU "
        "of 23 bytes permits only a 20-byte payload, smaller than the typical radar JSON "
        "frame of 100 to 140 bytes. The NimBLE stack on the ESP32 must request an MTU "
        "exchange immediately after connection to raise the MTU to 185 bytes before "
        "notifications can be dispatched. Without this step, the firmware silently drops "
        "notifications that exceed the maximum PDU size, leading to a perceived connection "
        "failure on the mobile side. The firmware must also handle the race condition where "
        "the MTU exchange completes asynchronously after the first GATT subscribe.")

    _h2(doc, "2.2 Sensor Heterogeneity")

    _norm(doc,
        "StreetRadar supports two radar models with different frame formats, gate counts, "
        "and baud rates. The HLK-LD2410C reports 5 hardware gates (9 in engineering mode) "
        "at 256,000 baud, while the HLK-LD2420 reports 8 gates at 115,200 baud. Each "
        "sensor has distinct sensitivity configuration commands and engineering-mode enable "
        "sequences. The firmware must abstract these differences at compile time via Kconfig "
        "preprocessor directives while presenting a uniform JSON schema to the mobile "
        "application, so that the Flutter code can consume data from either sensor without "
        "modification.")

    _h2(doc, "2.3 Cross-Task Data Synchronization")

    _norm(doc,
        "The ESP32 firmware runs three concurrent FreeRTOS tasks—a radar UART reader, a "
        "periodic BLE notifier, and the NimBLE host stack—that concurrently access a shared "
        "radar snapshot structure. Simultaneous reads and writes to the snapshot from the "
        "reader task and the notifier task produce corrupted data unless protected by a "
        "mutex. Furthermore, the NimBLE host stack is not thread-safe; BLE API calls must "
        "be deferred to the NimBLE host task via the NPL event queue rather than issued "
        "directly from the reader task.")

    # ═══════════════════════════════════════════════════════════════════════════
    # 3. SYSTEM DESIGN
    # ═══════════════════════════════════════════════════════════════════════════
    _h1(doc, "3. System Design")
    _h2(doc, "3.1 Architecture Overview")

    _norm(doc,
        "StreetRadar follows a two-tier architecture. The bottom tier is the ESP32-S3 "
        "microcontroller running ESP-IDF v5.5, which acts as both the radar sensor interface "
        "and a BLE peripheral. The top tier is a Flutter mobile application for Android "
        "and iOS that implements the BLE central role and provides the user interface. "
        "Communication uses a single custom GATT primary service with one characteristic "
        "supporting both READ and NOTIFY properties. The data flow is unidirectional: the "
        "ESP32 reads radar frames from the UART at 50 ms polling intervals, parses "
        "engineering or basic frames, stores the result in a mutex-protected snapshot, and "
        "periodically pushes JSON notifications over BLE to any subscribed central. The "
        "mobile app receives these notifications through the flutter_blue_plus library, "
        "deserializes them into a RadarData model, and propagates changes through the "
        "Provider ChangeNotifier pattern to three UI screens: Home, Radar, and Alerts.")

    _h2(doc, "3.2 ESP32 Firmware")

    _norm(doc,
        "The firmware entry point app_main initializes NVS flash, the NimBLE stack, and "
        "creates two mutex-protected shared data structures: g_radar (the latest radar "
        "snapshot) and g_notify_json (the pending notification buffer). After NimBLE "
        "initialization, it configures UART1 at the sensor-specific baud rate—256,000 for "
        "the LD2410C or 115,200 for the LD2420—and sends configuration commands to the "
        "sensor. The radar sensor is placed into engineering mode using a dedicated control "
        "command, which enables per-gate energy reporting beyond the basic moving and static "
        "distance values.")

    _norm(doc,
        "Two FreeRTOS tasks are then spawned. The radar_read_task continuously reads UART "
        "bytes into a circular stream buffer, searches for the LD2410 data frame header and "
        "footer, and parses either engineering or basic frames. For engineering frames, it "
        "extracts the target state, moving and static distances in centimeters, energy "
        "levels, and the full per-gate energy arrays. The radar_ble_task runs every 500 ms, "
        "reads the latest snapshot, formats it as JSON, and enqueues a notification onto "
        "the NimBLE host event queue. This indirection is critical: direct calls to the "
        "BLE notify API from the radar task would corrupt the NimBLE host state because "
        "the stack is not thread-safe.")

    _norm(doc,
        "The BLE GATT service defines one primary service with a 128-bit UUID and one "
        "characteristic with READ and NOTIFY flags. The GAP event handler manages "
        "connection and disconnection events, initiates an MTU exchange immediately after "
        "connect with a preferred MTU of 185 bytes, tracks the subscribed state via CCCD "
        "updates, and restarts advertising on disconnect. The MTU negotiation is essential "
        "because the default 23-byte MTU limits notifications to 20 bytes, which is smaller "
        "than the typical 100 to 140 byte JSON payload. Table 1 summarizes the firmware "
        "components.")

    _table_caption(doc, "Table 1. ESP32 firmware components and their roles.")
    _make_table(doc,
        ["Component", "Function"],
        [
            ["app_main", "NVS flash init, NimBLE init, FreeRTOS task spawn"],
            ["radar_read_task", "UART frame parsing at 50 ms polling interval"],
            ["radar_ble_task", "Periodic JSON notification at 500 ms interval"],
            ["GATT service", "Custom primary service with notify characteristic"],
            ["MTU exchange", "Negotiate 185-byte MTU on connect"],
            ["sensor_init", "Engineering mode enable and sensitivity configuration"],
            ["radar_format_json_locked", "Compact JSON serialization of radar snapshot"],
        ],
        col_widths=[2.0, 5.0],
    )

    _h2(doc, "3.3 BLE Service and Data Streaming")

    _norm(doc,
        "The Esp32Service class manages the BLE lifecycle from the mobile side. The "
        "startScan method requests Bluetooth and location permissions, checks adapter "
        "state, and initiates a device discovery scan filtered by the device name "
        "'StreetRadar.' Discovered devices are exposed through the scannedDevices list "
        "for the UI to render. The connectToDevice method connects to a selected device, "
        "discovers services, locates the radar characteristic by excluding standard BLE "
        "service UUIDs and searching for a characteristic with the notify property, and "
        "subscribes to notifications.")

    _norm(doc,
        "Radar data arrives as byte arrays through the BLE notification stream. The "
        "receive handler accumulates bytes in a string buffer, scans for balanced JSON "
        "braces, extracts complete objects, and retains trailing bytes for the next packet. "
        "This design handles BLE packet fragmentation where a single JSON object may be "
        "split across multiple notification payloads. Valid messages with type field 'r' "
        "are deserialized and trigger UI updates through the ChangeNotifier callback.")

    _h2(doc, "3.4 Data Model")

    _norm(doc,
        "The RadarData class encapsulates the complete sensor state. It stores the gate "
        "count (9 for LD2410C engineering mode, 16 for LD2420), per-gate moving and static "
        "energy arrays indexed by distance gate, target state (none, moving, stationary, "
        "or both), and aggregate moving and static distances and energies. The fromJson "
        "factory parses the compact JSON schema produced by the firmware, mapping fields "
        "such as gn for gate count, mg and sg for the per-gate energy arrays, and "
        "md/me/sd/se for distance and energy values. Computed properties derive the "
        "gate width (0.75 m for LD2410C, 0.70 m for LD2420), the maximum detection range, "
        "and the nearest detected distance—which prefers the reported moving and static "
        "distances but falls back to a gate-energy peak estimate when neither is available. "
        "A hasDetection flag suppresses the 'clear' lane display when the sensor reports "
        "energy above the noise floor. Table 2 shows the JSON schema.")

    _norm(doc,
        "The AlertEvent class models a discrete proximity event. Each event records a "
        "timestamp, object label, distance in meters, confidence value derived from "
        "normalized radar energy, a flag indicating whether the distance comes from radar "
        "backing or a vision-based estimate, and a severity level. Computed title and "
        "subtitle properties generate human-readable summaries for the alert history UI.")

    _table_caption(doc, "Table 2. JSON schema for BLE radar data notifications.")
    _make_table(doc,
        ["Field", "Type", "Description"],
        [
            ["t", "string", "Message type ('r' for radar data)"],
            ["gn", "int", "Gate count (9 for LD2410C engineering, 16 for LD2420)"],
            ["mg", "[int]", "Per-gate moving energy (0--100)"],
            ["sg", "[int]", "Per-gate stationary energy (0--100)"],
            ["state", "int", "Target state: 0=none, 1=moving, 2=stationary, 3=both"],
            ["md", "int", "Moving target distance (cm)"],
            ["me", "int", "Moving target energy (0--100)"],
            ["sd", "int", "Static target distance (cm)"],
            ["se", "int", "Static target energy (0--100)"],
        ],
        col_widths=[1.0, 1.2, 4.8],
    )

    _h2(doc, "3.5 Alerts and Risk Assessment")

    _norm(doc,
        "The AlertController registers as a listener on the Esp32Service. On each radar "
        "data update, it evaluates three criteria before generating an alert. First, the "
        "target must be classified as moving or both—stationary objects are suppressed to "
        "avoid false alerts from roadside furniture and parked vehicles. Second, the moving "
        "distance must be non-zero. Third, the distance must fall below one of three "
        "thresholds: critical alerts fire below 2.0 m and reflect immediate collision risk; "
        "warning alerts fire between 2.0 and 4.0 m for nearby objects; and info alerts "
        "fire between 4.0 and 7.0 m for general situational awareness. Objects beyond "
        "7.0 m do not generate alerts. A per-severity cooldown timer prevents notification "
        "spam: 2 seconds for critical, 5 seconds for warning and info. The alert history "
        "is limited to 200 entries in a FIFO list. Each alert carries a confidence value "
        "from the normalized moving energy and is tagged as radar-backed. Table 3 lists "
        "the alert severity parameters.")

    _table_caption(doc, "Table 3. Alert severity thresholds and cooldown parameters.")
    _make_table(doc,
        ["Severity", "Distance", "Cooldown", "Description"],
        [
            ["Critical", "< 2.0 m", "2 s", "Immediate collision risk"],
            ["Warning", "2.0--4.0 m", "5 s", "Nearby approaching object"],
            ["Info", "4.0--7.0 m", "5 s", "Situational awareness"],
        ],
        col_widths=[1.0, 1.5, 1.5, 3.0],
    )

    _h2(doc, "3.6 Mobile UI and State Management")

    _norm(doc,
        "The Flutter application uses Provider for state management. The MultiProvider "
        "in main.dart creates an Esp32Service and a ChangeNotifierProxyProvider that "
        "connects the AlertController to the Esp32Service. The main shell renders three "
        "screens via IndexedStack and a bottom NavigationBar with a badge on the Alerts "
        "tab showing the critical alert count.")

    _norm(doc,
        "The Home screen displays a greeting, a safety score card that computes a score "
        "from 40 to 100 based on alert frequency over the preceding 30 minutes, a stats "
        "row showing total, critical, and warning counts, and a device status card. The "
        "status card includes a device list populated by BLE scan results with individual "
        "connect buttons for each discovered device. An error banner appears when "
        "permissions are denied or the connection fails.")

    _norm(doc,
        "The Radar screen is the primary visualization. It combines a top-down lane "
        "view that animates detected vehicles along a vertical track proportional to "
        "distance using a cubic ease-out interpolation over 350 ms, a gate energy bar "
        "chart that renders red and blue bars for moving and static energy at each "
        "distance gate, a detected objects list, and a range legend. The lane painter "
        "draws three distance zones with semi-transparent overlays: red below 3 m, "
        "orange between 3 and 6 m, and green above 6 m. Lane boundary lines, a dashed "
        "center line, and distance tick marks complete the scene. When a device is "
        "connected but no target is present, the painter renders a scanning pulse "
        "animation.")

    _norm(doc,
        "The Alerts screen shows a filterable history of alert events. Three severity "
        "badges—Critical, Warning, and Info—display alert counts and act as toggle "
        "filters. Each alert row displays the severity color bar, an icon, the alert "
        "title and subtitle (distance, confidence, and radar-backing indicator), and a "
        "relative timestamp.")

    _table_caption(doc, "Table 4. Mobile application screen components.")
    _make_table(doc,
        ["Screen", "Key Features"],
        [
            ["Home", "Safety score, BLE scan/connect, device status, error banner"],
            ["Radar", "Top-down lane view, gate energy chart, range zones, nearby list"],
            ["Alerts", "Filterable history, severity badges, alert details, timestamps"],
        ],
        col_widths=[1.5, 5.5],
    )

    # ═══════════════════════════════════════════════════════════════════════════
    # 4. EXPERIMENTS
    # ═══════════════════════════════════════════════════════════════════════════
    _h1(doc, "4. Experiments")

    _norm(doc,
        "[TODO: This section will describe experimental validation including: "
        "(1) distance accuracy compared against ground-truth measurements at 0.5 m "
        "intervals from 0.5 m to 6.0 m; (2) BLE notification latency measured with "
        "packet capture; (3) power consumption profiling of the ESP32-S3 in active and "
        "power-managed modes; and (4) real-world driving trials in parking lot and "
        "residential street scenarios. Data collection and analysis are pending.]")

    # ═══════════════════════════════════════════════════════════════════════════
    # 5. RELATED WORK
    # ═══════════════════════════════════════════════════════════════════════════
    _h1(doc, "5. Related Work")

    _norm(doc,
        "[TODO: This section will review prior work on: (1) aftermarket vehicular "
        "proximity sensing systems; (2) mmWave radar for short-range automotive "
        "applications; (3) BLE-based sensor telemetry in embedded systems; and "
        "(4) mobile companion applications for automotive aftermarket hardware. "
        "Relevant papers will be cited from the automotive safety, embedded systems, "
        "and mobile computing literature.]")

    # ═══════════════════════════════════════════════════════════════════════════
    # 6. CONCLUSIONS
    # ═══════════════════════════════════════════════════════════════════════════
    _h1(doc, "6. Conclusions")
    _h2(doc, "6.1 Limitations and Future Work")

    _norm(doc,
        "The current system has several limitations. The firmware supports only the "
        "HLK-LD2410C and HLK-LD2420 sensors; other 24 GHz radar modules require firmware "
        "adaptation. The BLE notification rate is fixed at 2 Hz, which may miss "
        "fast-moving objects during high-speed approach. The mobile app is tested on "
        "Android and has not been validated on iOS due to BLE background-mode restrictions. "
        "The alert system currently labels all detected objects generically as Vehicle "
        "without classification—vision-based object recognition could differentiate "
        "pedestrians, cyclists, and vehicles.")

    _norm(doc,
        "Future work should include: (1) adding on-device object classification via "
        "TensorFlow Lite on the mobile app using the ESP32-S3 camera module; "
        "(2) implementing a Wi-Fi-based alternative communication channel for higher "
        "bandwidth applications such as camera frame streaming; (3) supporting multiple "
        "radar sensors for 360-degree coverage; and (4) conducting real-world "
        "experimental validation with quantitative accuracy metrics against ground-truth "
        "distance measurements.")

    _h2(doc, "6.2 Concluding Remarks")

    _norm(doc,
        "StreetRadar demonstrates that a complete rear-proximity radar system can be "
        "built from low-cost off-the-shelf components—an ESP32-S3, an HLK-LD2410C sensor, "
        "and a standard smartphone—without cloud dependency or proprietary software. The "
        "system architecture cleanly separates firmware concerns (radar parsing, BLE "
        "streaming) from mobile concerns (visualization, alerting) through a compact JSON "
        "schema over BLE. The design addresses real embedded challenges: cross-task data "
        "synchronization with FreeRTOS mutexes, MTU-constrained BLE notifications with "
        "asynchronous event queue indirection, sensor heterogeneity via compile-time "
        "configuration, and robust JSON streaming across BLE packet boundaries. The "
        "project is released as open-source hardware and software to support community "
        "extension and experimental validation.")

    # ═══════════════════════════════════════════════════════════════════════════
    # REFERENCES
    # ═══════════════════════════════════════════════════════════════════════════
    _h1(doc, "REFERENCES")

    refs = [
        "[1] [TODO: NHTSA Traffic Safety Facts, rear-end collision statistics.]",
        "[2] [TODO: HLK-LD2410C / HLK-LD2420 datasheet, Hi-Link.]",
        "[3] [TODO: ESP-IDF Programming Guide, Espressif Systems.]",
        "[4] [TODO: Apache NimBLE stack documentation, Apache Mynewt.]",
        "[5] [TODO: Flutter documentation, Google.]",
        "[6] [TODO: flutter_blue_plus package documentation.]",
        "[7] [TODO: Provider state management package documentation.]",
        "[8] [TODO: ESP32-S3 Technical Reference Manual, Espressif Systems.]",
    ]
    for ref in refs:
        _norm(doc, ref, space_after=Pt(3))

    # ── Save ────────────────────────────────────────────────────────────────
    path = os.path.join(OUT_DIR, "finalized_paper.docx")
    doc.save(path)
    print(f"DOCX saved to {path}")
    return path


# ═══════════════════════════════════════════════════════════════════════════════
def generate_latex():
    latex = r"""\documentclass[conference,10pt]{IEEEtran}
\usepackage{cite}
\usepackage{graphicx}
\usepackage{amsmath}
\usepackage{hyperref}
\usepackage{booktabs}
\usepackage{array}

\title{StreetRadar: A BLE-Connected Rear-Proximity Radar System for Vehicle Safety Using ESP32-S3 and 24~GHz mmWave Sensors}

\author{
  \IEEEauthorblockN{[Author names]}
  \IEEEauthorblockA{[Affiliation]}
}

\begin{document}
\maketitle

\begin{abstract}
Rear-end collisions represent a significant category of vehicular accidents, particularly during parking and low-speed maneuvers where driver visibility is limited. This paper presents StreetRadar, an end-to-end embedded system that combines a 24~GHz mmWave radar sensor (HLK-LD2410C or HLK-LD2420) with a Bluetooth Low Energy bridge running on an ESP32-S3 microcontroller and a companion mobile application built with Flutter. The ESP32 firmware reads radar telemetry over UART at up to 256~kbps, parses both basic and engineering-mode frames, serializes the data into compact JSON payloads, and streams them via BLE notifications at 2~Hz. The mobile app discovers and connects to the radar unit through a custom GATT service, renders a real-time top-down lane visualization with distance-gated color zones, displays per-gate moving and stationary energy profiles, and generates severity-graded proximity alerts. The system operates entirely on-device with no cloud dependency, achieves sub-meter distance resolution over a 3.75--6.0~m range, and supports two sensor models with different gate counts. We describe the firmware architecture, the BLE notification design that avoids common MTU pitfalls, and the cross-platform mobile UI. [TODO: experimental results and related work to be completed.]
\end{abstract}

\begin{IEEEkeywords}
Vehicular safety, rear-proximity radar, ESP32-S3, Bluetooth Low Energy, mmWave sensor, Flutter, embedded systems, mobile computing.
\end{IEEEkeywords}

\section{Introduction}
\subsection{Problem Statement}

Rear-end collisions account for approximately 30\% of all police-reported motor vehicle crashes in the United States annually, according to NHTSA data. While modern vehicles increasingly incorporate factory-installed reverse cameras and ultrasonic parking sensors, aftermarket solutions for older vehicles or non-standard use cases remain fragmented between expensive commercial units and hobbyist projects that lack cohesive system integration. Drivers of vans, trucks, and vehicles with restricted rear visibility face elevated risk during parking, trailer hitching, and low-speed maneuvers, particularly when children, pets, or low-lying obstacles are present behind the vehicle. Existing ultrasonic sensors offer limited range (typically under 2.5~m) and can be adversely affected by weather or surface texture.

\subsection{Solution}

StreetRadar is an open embedded system comprising three components: an ESP32-S3 microcontroller running custom C firmware built on ESP-IDF v5.5 with the Apache NimBLE Bluetooth stack; a 24~GHz mmWave presence radar sensor (HLK-LD2410C or HLK-LD2420) connected over UART; and a companion Flutter mobile application that communicates with the ESP32 over BLE. The firmware reads engineering-mode radar frames containing per-gate moving and stationary energy values, formats the data as JSON, and pushes notifications to the mobile app at a 500~ms interval. The app presents a live top-down lane view with color-coded distance zones, a per-gate energy bar chart, and a configurable alert system that classifies proximity events into three severity levels based on distance thresholds. The entire system operates offline with no cloud connectivity.

\section{Challenges}
\subsection{BLE MTU and Notification Reliability}

Bluetooth Low Energy notifications use the ATT protocol, which constrains each notification payload to the negotiated ATT MTU minus three bytes. The default MTU of 23 bytes permits only a 20-byte payload, smaller than the typical radar JSON frame of 100 to 140 bytes. The NimBLE stack on the ESP32 must request an MTU exchange immediately after connection to raise the MTU to 185 bytes before notifications can be dispatched. Without this step, the firmware silently drops notifications that exceed the maximum PDU size, leading to a perceived connection failure on the mobile side.

\subsection{Sensor Heterogeneity}

StreetRadar supports two radar models with different frame formats, gate counts, and baud rates. The HLK-LD2410C reports 5 hardware gates (9 in engineering mode) at 256,000~baud, while the HLK-LD2420 reports 8 gates at 115,200~baud. Each sensor has distinct sensitivity configuration commands and engineering-mode enable sequences. The firmware must abstract these differences at compile time via Kconfig preprocessor directives while presenting a uniform JSON schema to the mobile application.

\subsection{Cross-Task Data Synchronization}

The ESP32 firmware runs three concurrent FreeRTOS tasks---a radar UART reader, a periodic BLE notifier, and the NimBLE host stack---that concurrently access a shared radar snapshot structure. Simultaneous reads and writes to the snapshot from the reader task and the notifier task produce corrupted data unless protected by a mutex. Furthermore, the NimBLE host stack is not thread-safe; BLE API calls must be deferred to the NimBLE host task via the NPL event queue rather than issued directly from the reader task.

\section{System Design}
\subsection{Architecture Overview}

StreetRadar follows a two-tier architecture. The bottom tier is the ESP32-S3 microcontroller running ESP-IDF v5.5, which acts as both the radar sensor interface and a BLE peripheral. The top tier is a Flutter mobile application for Android and iOS that implements the BLE central role and provides the user interface. Communication uses a single custom GATT primary service with one characteristic supporting both READ and NOTIFY properties. The data flow is unidirectional: the ESP32 reads radar frames from the UART at 50~ms polling intervals, parses engineering or basic frames, stores the result in a mutex-protected snapshot, and periodically pushes JSON notifications over BLE to any subscribed central. The mobile app receives these notifications through the \texttt{flutter\_blue\_plus} library, deserializes them into a \texttt{RadarData} model, and propagates changes through the Provider ChangeNotifier pattern to three UI screens: Home, Radar, and Alerts.

\subsection{ESP32 Firmware}

The firmware entry point \texttt{app\_main} initializes NVS flash, the NimBLE stack, and creates two mutex-protected shared data structures: \texttt{g\_radar} (the latest radar snapshot) and \texttt{g\_notify\_json} (the pending notification buffer). After NimBLE initialization, it configures UART1 at the sensor-specific baud rate---256,000 for the LD2410C or 115,200 for the LD2420---and sends configuration commands to the sensor. The radar sensor is placed into engineering mode using a dedicated control command, which enables per-gate energy reporting beyond the basic moving and static distance values.

Two FreeRTOS tasks are then spawned. The \texttt{radar\_read\_task} continuously reads UART bytes into a circular stream buffer, searches for the LD2410 data frame header and footer, and parses either engineering or basic frames. The \texttt{radar\_ble\_task} runs every 500~ms, reads the latest snapshot, formats it as JSON, and enqueues a notification onto the NimBLE host event queue. This indirection is critical: direct calls to the BLE notify API from the radar task would corrupt the NimBLE host state because the stack is not thread-safe.

The BLE GATT service defines one primary service with a 128-bit UUID and one characteristic with READ and NOTIFY flags. The GAP event handler initiates an MTU exchange immediately after connect with a preferred MTU of 185 bytes. Table~\ref{tab:firmware} summarizes the firmware components.

\begin{table}[h]
\centering
\caption{Firmware components and their roles.}
\label{tab:firmware}
\small
\begin{tabular}{ll}
\toprule
\textbf{Component} & \textbf{Function} \\
\midrule
\texttt{app\_main} & NVS flash init, NimBLE init, FreeRTOS task spawn \\
\texttt{radar\_read\_task} & UART frame parsing at 50~ms polling interval \\
\texttt{radar\_ble\_task} & Periodic JSON notification at 500~ms interval \\
\texttt{GATT service} & Custom primary service with notify characteristic \\
\texttt{MTU exchange} & Negotiate 185-byte MTU on connect \\
\texttt{sensor\_init} & Engineering mode enable and sensitivity config \\
\texttt{radar\_format\_json\_locked} & Compact JSON serialization of radar snapshot \\
\bottomrule
\end{tabular}
\end{table}

\subsection{BLE Service and Data Streaming}

The \texttt{Esp32Service} class manages the BLE lifecycle from the mobile side. \texttt{startScan} requests Bluetooth and location permissions, checks adapter state, and initiates a device discovery scan filtered by the device name ``StreetRadar.'' \texttt{connectToDevice} connects to a selected device, discovers services, locates the radar characteristic by excluding standard BLE service UUIDs and searching for a characteristic with the notify property, and subscribes to notifications.

Radar data arrives as byte arrays through the BLE notification stream. The receive handler accumulates bytes in a string buffer, scans for balanced JSON braces, extracts complete objects, and retains trailing bytes for the next packet. This design handles BLE packet fragmentation where a single JSON object may be split across multiple notification payloads.

\subsection{Data Model}

The \texttt{RadarData} class encapsulates the complete sensor state. It stores the gate count (9 for LD2410C engineering mode, 16 for LD2420), per-gate moving and static energy arrays indexed by distance gate, target state (none, moving, stationary, or both), and aggregate moving and static distances and energies. The \texttt{fromJson} factory parses the compact JSON schema produced by the firmware, with fields shown in Table~\ref{tab:json}. Computed properties derive the gate width (0.75~m for LD2410C, 0.70~m for LD2420), the maximum detection range, and the nearest detected distance---which prefers the reported moving and static distances but falls back to a gate-energy peak estimate when neither is available.

\begin{table}[h]
\centering
\caption{JSON schema for BLE radar data notifications.}
\label{tab:json}
\small
\begin{tabular}{cll}
\toprule
\textbf{Field} & \textbf{Type} & \textbf{Description} \\
\midrule
\texttt{t} & string & Message type (``r'' = radar data) \\
\texttt{gn} & int & Gate count (9 for LD2410C eng, 16 for LD2420) \\
\texttt{mg} & [int] & Per-gate moving energy (0--100) \\
\texttt{sg} & [int] & Per-gate stationary energy (0--100) \\
\texttt{state} & int & Target state 0=none, 1=moving, 2=stationary, 3=both \\
\texttt{md} & int & Moving target distance (cm) \\
\texttt{me} & int & Moving target energy (0--100) \\
\texttt{sd} & int & Static target distance (cm) \\
\texttt{se} & int & Static target energy (0--100) \\
\bottomrule
\end{tabular}
\end{table}

The \texttt{AlertEvent} class models a discrete proximity event with a timestamp, object label, distance in meters, confidence value derived from normalized radar energy, a flag indicating radar backing, and a severity level.

\subsection{Alerts and Risk Assessment}

The \texttt{AlertController} registers as a listener on the \texttt{Esp32Service}. On each radar data update, it evaluates three criteria before generating an alert. First, the target must be classified as moving or both---stationary objects are suppressed. Second, the moving distance must be non-zero. Third, the distance must fall below one of three thresholds (Table~\ref{tab:alerts}). A per-severity cooldown timer prevents notification spam: 2~s for critical, 5~s for warning and info. The alert history is limited to 200 entries in a FIFO list.

\begin{table}[h]
\centering
\caption{Alert severity thresholds and cooldown parameters.}
\label{tab:alerts}
\small
\begin{tabular}{lcc}
\toprule
\textbf{Severity} & \textbf{Distance} & \textbf{Cooldown} \\
\midrule
Critical & $<$~2.0~m & 2~s \\
Warning  & 2.0--4.0~m & 5~s \\
Info     & 4.0--7.0~m & 5~s \\
\bottomrule
\end{tabular}
\end{table}

\subsection{Mobile UI and State Management}

The Flutter application uses Provider for state management. The main shell renders three screens via IndexedStack and a bottom NavigationBar with a badge on the Alerts tab showing the critical alert count. The Home screen displays a safety score computed from alert frequency over 30 minutes, a device status card with BLE scan results, and connect controls. The Radar screen combines a top-down lane view that animates detected vehicles along a vertical track proportional to distance using a cubic ease-out interpolation over 350~ms, a per-gate energy bar chart, and distance zone overlays (red under 3~m, orange 3--6~m, green over 6~m). The Alerts screen provides a filterable history with severity badges that act as toggle filters.

\section{Experiments}

[TODO: This section will describe experimental validation including: (1) distance accuracy compared against ground-truth measurements at 0.5~m intervals from 0.5~m to 6.0~m; (2) BLE notification latency measured with packet capture; (3) power consumption profiling of the ESP32-S3 in active and power-managed modes; and (4) real-world driving trials in parking lot and residential street scenarios.]

\section{Related Work}

[TODO: This section will review prior work on: (1) aftermarket vehicular proximity sensing systems; (2) mmWave radar for short-range automotive applications; (3) BLE-based sensor telemetry in embedded systems; and (4) mobile companion applications for automotive aftermarket hardware.]

\section{Conclusions}
\subsection{Limitations and Future Work}

The current system has several limitations. The firmware supports only the HLK-LD2410C and HLK-LD2420 sensors; other 24~GHz radar modules require firmware adaptation. The BLE notification rate is fixed at 2~Hz, which may miss fast-moving objects during high-speed approach. The mobile app is tested on Android and has not been validated on iOS due to BLE background-mode restrictions. The alert system currently labels all detected objects generically as Vehicle without classification. Future work should include: (1) adding on-device object classification via TensorFlow Lite on the mobile app using the ESP32-S3 camera module; (2) implementing a Wi-Fi-based alternative communication channel for higher bandwidth; (3) supporting multiple radar sensors for 360-degree coverage; and (4) conducting real-world experimental validation.

\subsection{Concluding Remarks}

StreetRadar demonstrates that a complete rear-proximity radar system can be built from low-cost off-the-shelf components---an ESP32-S3, an HLK-LD2410C sensor, and a standard smartphone---without cloud dependency or proprietary software. The system architecture cleanly separates firmware concerns from mobile concerns through a compact JSON schema over BLE. The design addresses real embedded challenges: cross-task data synchronization with FreeRTOS mutexes, MTU-constrained BLE notifications with asynchronous event queue indirection, sensor heterogeneity via compile-time configuration, and robust JSON streaming across BLE packet boundaries.

\begin{thebibliography}{9}
\bibitem{todo1} [TODO: NHTSA Traffic Safety Facts, rear-end collision statistics.]
\bibitem{todo2} [TODO: HLK-LD2410C / HLK-LD2420 datasheet, Hi-Link.]
\bibitem{todo3} [TODO: ESP-IDF Programming Guide, Espressif Systems.]
\bibitem{todo4} [TODO: Apache NimBLE stack documentation, Apache Mynewt.]
\bibitem{todo5} [TODO: Flutter documentation, Google.]
\bibitem{todo6} [TODO: flutter\_blue\_plus package documentation.]
\bibitem{todo7} [TODO: Provider state management package documentation.]
\bibitem{todo8} [TODO: ESP32-S3 Technical Reference Manual, Espressif Systems.]
\end{thebibliography}

\end{document}
"""
    path = os.path.join(OUT_DIR, "finalized_paper.tex")
    with open(path, "w") as f:
        f.write(latex)
    print(f"LaTeX saved to {path}")
    return path


if __name__ == "__main__":
    d = generate()
    t = generate_latex()
    print(f"\nGenerated:\n  {d}\n  {t}")
