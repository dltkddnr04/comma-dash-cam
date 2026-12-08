# 단계별 로드맵과 검증 계획

기존 순차 M0→M5는 더 이상 구현 gate로 사용하지 않는다. 로컬 Route 31/32 데이터와 기존 분석 근거를 사용해 제품 core를 시작하고, USB/네트워크 전송은 독립 트랙으로 진행한다. 실제 검증하지 않은 전송 또는 video↔log sync를 완료로 선언하지 않는다. 트랙과 의존성은 [병렬 개발 계획](../development-plan.md)을 따른다.

## 단계와 Exit criteria

| 트랙 | 범위 | 통과 기준 |
|---|---|---|
| P — Canonical Route Library | local folder/ZIP reference or copy import, source manifests, route/segment catalog | Existing Route archive/folder imports without changing source; files are paged/streamed; damaged/missing source evidence remains visible; library reopens after app restart |
| L — Log & CAN | streaming RLOG/QLOG, schema browser, CAN/sendcan, DBC and index | Parsed event counts and selected values/timestamps match existing local Route evidence; manifest gaps/corruption remain explicit; DBC parity cases recorded |
| V — Camera | local stream inspection, multi-camera decode, seeking and audio | Real route video samples decode; timestamp/keyframe evidence recorded; actual VideoToolbox hardware use measured; no mandatory source re-encode to play |
| T — Canonical Timeline | log/sensor/camera clock domains, mappings, playhead and segment seams | Original timestamps preserved; mapping residual/uncertainty and gaps visible; all panels share one playhead; video/log accuracy claimed only with real frame evidence |
| U — Native Workbench UI | SwiftUI shell, route browser, stock UI reconstruction, inspectors and scrubber | Local Route selection resolves to parsed data and actual playback/query state; no mock completion states |
| A — Analysis & Visualization | arbitrary field plotting, calculations, LOD and derived-operation provenance | Existing NumPy/SciPy outputs reproduce within declared tolerances; duplicate/gap/missing policies explicit; display LOD never replaces analysis samples |
| E — Layout & Offline Export | portable canvas, free panel editor, shared scene rendering and encoder | Actual media/log data produces deterministic offline frames; target dimensions/FPS/frame count; preview/export share scene semantics; no screen recording |
| X — Device Acquisition (independent) | USB/network discovery, read-only session, route browse/download and recovery | Only measured comma four results count; existing Route data does not prove ADB/SSH/ALT throughput/resume or Jetlink coexistence |
| R — Hardening & Release | memory/performance, recovery, accessibility, signing/notarization and docs | supported macOS/Apple Silicon; app bundles runtime without user setup; local-core evidence; separate hardware transport evidence for claims |

M6 advanced analysis and M7 route comparison are capabilities within A and T, not gates blocking local collection/playback. P/L/U begin in parallel, with V and X investigating independent technical uncertainties.

## 검증 피라미드

### Fixture/정확도

- Cap'n Proto known-value, schema evolution, unknown union/field, truncated/bit-flipped payload fixtures.
- zstd/BZip2 known inputs, corrupt/truncated streams, bounded memory, error offset.
- DBC known CAN bytes -> signal values, signed/unsigned, endian, factor/offset, mux, bounds, unknown DBC.
- Timestamp unit/domain and mapping fixtures, clock drift, duplicate/out-of-order, discontinuity, missing interval.
- Math known-answer fixtures for stats, FFT/PSD, cross-correlation/coherence/filter/interpolation; report units and tolerance.
- Renderer scene fixture captures with fixed inputs and output pixel/layout comparisons; deterministic export frame digest where codecs permit.

### Real hardware/data

- Actual comma four/ALT connection for USB matrix and transfer recovery; no simulation counted.
- User-held raw data on internal/external SSD for ingestion, format, camera decode, schema discovery and sync validation. Read-only source access and hash before/after.
- Current AGNOS/openpilot/ZoomPilot versions and route sample identity (redact personally identifying values in report).
- Compare video frames and log events with independent frame/timestamp evidence. Quantify residual, p95, maximum, missing ranges; do not equate visual plausibility with sync correctness.

### Performance and resource evidence

- Discovery-to-connected latency, USB advertised link vs effective throughput; 1 large file/many small files; candidates/concurrency; restart after transfer fault.
- Decompose device read/protocol/USB-or-network/host write; CPU, memory, power/thermal when accessible. Keep raw trial log.
- Multi-camera FPS/decode/seek latency and actual VideoToolbox HW path; route duration and segment count.
- Graph frame latency and peak resident memory across increasing total sample counts and fixed viewport width; export FPS/time, queue depth and memory over long runs.
- Test on Apple Silicon Mac; record exact model, macOS, storage, available free space and power mode.

## Failure/edge coverage

Device detach during list, read, pause/resume and verification; permission denied; unknown model; host key change; authentication expired; file mutates mid-read; insufficient disk; external volume removal; interrupted app; corrupt/missing segment; unsupported schema; decoder error; timestamp jump; missing camera; export cancel/encoder failure/audio absent; cache purge. Verify originals are not changed and recoverable state is clear.

## Evidence reporting

Each report lists: claim, evidence source, environment, exact build/commit, input identifiers, test method, raw result, derived metric, result/variance, limitations, and whether it is observed, measured, inferred or unverified. No mocked progress/decoding/transfer is release evidence.
