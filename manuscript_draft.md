# StreetRadar: An open-source rear-approach radar for cyclists built from an ESP32 and LD2451

<!-- Restructure of the authors' existing text into JEI sections.
     [TODO] = content only the authors can supply (data, citations, decisions).
     [CONFIRM] = statement in the original text that conflicts or needs checking.
     Original wording is kept wherever possible. -->

Jonathan Cheng¹, Austin Amakye Ansah²

¹ Taipei European School, Taipei, Taiwan
² California State Polytechnic University, Pomona, California, USA  [CONFIRM: single affiliation; remove Irvine/zip codes; confirm Austin's role (student author vs. mentor — mentor goes last)]

Student author: Jonathan Cheng, High School

Keywords: ESP32, mmWave, electronics, mobile  [CONFIRM: whether the JEI template uses keywords]

---

## Summary  (must be < 250 words, on its own page)

<!-- Built from the original Summary; implementation detail trimmed. -->

[TODO: one sentence on the problem — cyclists and approaching vehicles from behind; commercial rear radars such as the Garmin Varia are proprietary.]
We present StreetRadar, an end-to-end embedded system that combines a 24 GHz mmWave radar sensor (HLK-LD2451) with a Bluetooth Low Energy (BLE) bridge running on an ESP32 microcontroller and a companion mobile application built with Flutter. The ESP32 firmware reads radar telemetry over UART, serializes the data into compact JSON payloads, and streams them via BLE. The mobile app connects to the radar unit through a custom GATT service, renders a real-time top-down lane visualization with distance-gated color zones, and generates severity-graded proximity alerts. The system operates entirely on-device with no cloud dependency.
[TODO: hypothesis / research question.]
[TODO: results — measured range, distance error, latency, cost. The original claim of "sub-meter distance resolution of up to 100 metres" needs supporting measurements before it can be stated.]
[TODO: one-sentence conclusion and implication.]

---

## Introduction

<!-- Paragraph 1: problem. Paragraph 2: existing solutions. Paragraph 3: this work. -->

[TODO: background on cyclists struck from behind, with citations. The original NHTSA figure ("approximately 30% of police-reported crashes are rear-end", ref [4]) is about all motor-vehicle crashes, not cyclists, so it does not support this paper's problem. Replace with a cyclist-specific source or drop.]

[TODO: how commercial rear bike radars (e.g., Garmin Varia) work, price, and cite a source. Their drawback for this project: they are closed and do not provide an open platform.]

The purpose of this project was to build an open platform for bike radar safety that does not rely on the Garmin Varia. Our system is a simple ESP32 breakout soldered to an LD2451 radar and paired with a mobile app.

[TODO: explicit research question / hypothesis — e.g., whether this low-cost open system can detect approaching vehicles at useful range and alert the rider with low latency.]

[TODO: one or two sentences summarizing the conclusion.]

---

## Results

<!-- Original Results text described the system; that content moves to Materials and Methods.
     JEI Results must report experiments: rationale, brief procedure, interpretation, figures. -->

[TODO: Experiment 1 — detection range and distance accuracy vs. a reference measurement.]
[TODO: Experiment 2 — alert latency (radar frame to phone alert).]
[TODO: Experiment 3 — reliability / false alarms over test rides.]
[TODO: cost and feature comparison with a commercial unit, if available.]
[TODO: Figures and statistics for each.]

---

## Discussion

[TODO: summary of results and conclusions (only results shown above).]
[TODO: limitations and likely sources of error (e.g., mounting angle, radar field of view, test conditions).]
[TODO: significance and future work.]

### Approaches considered before the radar

<!-- Kept from the original Summary; belongs in Discussion or Methods as a negative/intermediate result. -->

We approached the problem from several angles before settling on a traffic-grade mmWave radar: human-sensing radars, calibrated object detection to estimate distance, and depth-estimation models combined with object detection. We also investigated whether a larger depth-estimation model could be distilled to run on a mobile phone at usable speed. The resulting student model had 2.74 million parameters and an 11 MB size, a reported 35x reduction in parameter count and model size.
[TODO: name the teacher model and give its size so the 35x figure can be verified; give the depth-accuracy result and the on-phone speed; state why this approach was set aside.]

---

## Materials and Methods

<!-- Original Results system description, moved here. -->

StreetRadar comprises three components:

1. **Hardware.** An ESP32 microcontroller [CONFIRM: ESP32 vs. ESP32-S3 — the original text uses both] soldered on a breakout to an HLK-LD2451 24 GHz mmWave radar sensor. [TODO: wiring, power, enclosure, mounting position/angle on the bike.]
2. **Firmware.** Custom firmware reads radar frames over UART [CONFIRM: baud rate — original says up to 256 kbps], formats the data as compact JSON, and pushes BLE notifications to the mobile app. [CONFIRM: original says ESP-IDF with the Apache NimBLE stack, but the repo history shows a migration to Arduino. State what the current firmware uses.] [CONFIRM: original says the frames contain "per-gate moving and stationary energy" and calls the LD2451 a "presence radar" elsewhere it is called "traffic radar". Check the LD2451 datasheet for the fields it actually reports (distance, speed, angle, etc.).]
3. **Mobile app.** A Flutter application connects to the ESP32 over BLE through a custom GATT service. It presents a live top-down lane view with color-coded distance zones and a configurable alert system that classifies proximity events into three severity levels based on distance thresholds.

The entire system operates offline with no cloud connectivity.

[TODO: BLE data structure / payload format (the original Summary says this is described in the paper).]
[TODO: test procedure for each Results experiment, detailed enough to be repeated.]
[TODO: code availability — GitHub link (Google Drive links are not accepted).]

---

## Acknowledgements

[TODO: minor contributors and funding. Do not thank mentors/teachers for writing help.]

## References

[TODO: full reference list. The original had a single in-text citation, [4], with no list.]
