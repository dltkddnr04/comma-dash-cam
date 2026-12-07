# 단계별 로드맵과 검증 계획

MVP는 M0–M5 범위다. 하드웨어와 실데이터를 확인하지 않은 경로는 완료로 선언하지 않는다. 완료는 기능 구현과 아래 검증 근거를 함께 요구한다.

## 단계와 Exit criteria

| 단계 | 범위 | 통과 기준 |
|---|---|---|
| M0 조사·아키텍처 검증 | 기존 프로젝트/스키마/포맷 조사, ALT USB 실험, 기술 stack/Timestamp/renderer spike | 선행 프로젝트 적합성 판정 및 이 문서 세트; comma four 실제 USB protocol/throughput 분해 bench; RLOG/video fixture 최소 parser/decoder 및 sync mapping 불확실성 기록; ADR 승인된 선택 |
| M1 기기 수집 | device discovery/profile, route/segment/file browse, USB/network transfer manager | comma four 읽기 전용 연결; multiple device/permission UI; file inventory; large/small transfer 성능 기준; integrity, pause/cancel/reconnect/resume/retry/duplicate, in-progress segment 처리 증명 |
| M2 라이브러리/로그 | managed/reference import, manifest/catalog, Cap'n Proto browser, CAN/DBC, index/cache | 로컬 및 외장 SSD/ZIP import; 100GB-class fixture를 전체 메모리 적재 없이 인덱싱; schema/unknown field/error handling; 누락/손상 표시; 인덱스 재생성 가능 |
| M3 timeline/playback | clocks, mapping, multi-camera decode, shared playhead, seeks and segments | 실 Route 3카메라 또는 보유 스트림 동시 재생; AV HW decode 실제 활성 측정; 시간 매핑 잔차/불확실성 공개; segment boundary/gaps/seek 검증 |
| M4 layout/visualization | portable canvas layout, panel editing, graphs/numeric/status/map/text, preset, undo/redo | window-independent layout serialization; arbitrary schema numeric field; extrema-safe visible LOD vs raw query 분리; preset update/import/export; usability/performance evidence |
| M5 video export | shared scene renderer, offline frame scheduling, hardware encode, queue/cancel/inspect | route와 선택 구간 export; target resolution/aspect/FPS/codec; audio/privacy controls; missing-source policy; frame count/PTS/drops; preview-render match; long export memory plateau |
| M6 advanced analysis | FFT, PSD, coherence, transfer, hysteresis, formulas, filters | irregular/missing/duplicate policies가 연산별 명시; fixture known-answer accuracy; full parameter lineage/export |
| M7 route comparison | multi-route alignment/filters/experiment cohorts | absolute/relative/marker/GPS align provenance; identical params across routes; repeat-run consistency |
| M8 hardening/release | performance, accessibility, recovery, package, signing/notarization/docs/regression | supported macOS/Apple Silicon matrix; crash recovery; VoiceOver/keyboard; signed notarized artifact; user docs; release regression and real hardware report |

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
