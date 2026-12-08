# Existing Route 31/32 validation evidence

This note records prior user-owned analysis evidence discovered in a Codex work directory (2026-12-07). The source archive, raw route data, extracted CSVs, plots and analysis code remain outside this repository and were not copied or modified. They can be used locally as fixtures/reference material without being shipped in the app or committed.

## Proven on existing Route data

- Two full `.rlog.zst` ZIP members were streamed directly from the user’s archive. The pipeline used 1 MiB Zstandard input chunks, parsed Cap’n Proto message framing without fully extracting/decompressing the route, and loaded the bundled ZoomPilot cereal schemas pinned to commit `62258a0d7ca1cbcf2267013bf2f77319fddb3ba0`.
- The Route 31 stream parsed 5,140,305 events and the Route 32 stream 8,766,389; both counts match their source manifests. The source manifest separately records a 144-byte damaged tail on a Route 31 segment and two missing Route 32 segments. The parser did not fill these gaps.
- Extraction preserved `Event.logMonoTime`, original service values, sensor-native timestamp, source enum, union variant and raw vector components. Sensor timestamp units were left unspecified where the schema did not prove them. No interpolation or resampling was applied during extraction.
- The analysis selected and decoded schema-backed CarControl, CarOutput, CarState, ControlsState, CarParams, lateral torque parameters, accelerometer and gyroscope events. A separate inventory scanned both RX `can` and TX `sendcan`.
- CAN frames were associated with pinned Hyundai CAN-FD and common DBC definitions. The existing analysis has a custom DBC parser/bit decoder for Intel and Motorola signals, signed fields, scaling and offsets. Its authors explicitly treated decoded signal values as a DBC interpretation, not independently verified physical truth.
- Numerical analysis used NumPy/SciPy. Existing outputs cover contiguous-run splitting around timestamp jumps, duplicate timestamp policies, nearest-timestamp pairing with recorded skew limits and no implicit interpolation, Welch PSD/H1 FRF/coherence, model fitting and cross-validation.

## What this evidence changes

Local Route import, compressed RLOG reading, schema-backed message extraction, timestamp-aware joins and numerical analysis are **not blocked by comma device access**. They are established product-core inputs and should drive a local-first vertical slice now.

The evidence does **not** validate a general product parser for arbitrary forks, full DBC behavior, camera decode, video-to-log synchronization, VideoToolbox hardware use, app packaging, runtime memory under GUI playback, or shipping Python dependencies. The earlier M0 recommendation that effectively made C++ Cap’n Proto a settled dependency is withdrawn. Existing `pycapnp`, `zstandard`, NumPy and SciPy results are a strong reference implementation and golden-output source, not yet a product-runtime decision.

## Current local app and media checks (2026-12-08)

- The packaged arm64 worker decoded one real external-SSD `.rlog.zst` directly: 111,434 events, 111,434 `Event.logMonoTime` timestamps, and 52 service categories. The source remained read-only.
- The native AVFoundation reader decoded 60 frames from a real `qcamera.ts` into pixel buffers. Hardware decoder use and playback controls remain unverified.
- The Swift packet matcher paired all 1,200 original 90 kHz video packet presentation timestamps from one SSD Segment with 1,200 distinct `qNarrowRoadEncodeIdx` frame IDs using logged EOF timestamps and a one-tick tolerance. The packet timestamps came from ffprobe. On the same sample, AVAssetReader emitted 1,202 compressed samples and normalized the first presentation timestamp to zero. The packet correspondence therefore requires a separate mapping to the player timebase before synchronized playback can be enabled.
- The app catalog displays the SSD data as two recognized Routes and their Segment/file inventories. Raw `fcamera.hevc`, `ecamera.hevc`, and `dcamera.hevc` elementary streams are still not decoded by the app.
- The `.app` bundle passed strict code-signature verification and the drag-install DMG checksum verified. This is a local ad-hoc signature, not a notarized distribution build.

## Local evidence sources

In the existing Codex analysis output: `outputs/REPORT.md`, `outputs/extract_rlog.py`, `outputs/extraction_manifest.json`, `work/extraction_notes.md`, `outputs/comprehensive_diagnostics/requirements.txt`, `outputs/comprehensive_diagnostics/code/can_inventory.py`, and `outputs/modeling.py`. These paths are relative to that local analysis work directory, not to this repository. The exact original archive remains in the user’s Downloads folder; do not add it, derived private data, or vehicle-identifying route identifiers to this repository.
