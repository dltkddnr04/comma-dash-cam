# 데이터 모델 및 Canonical Timeline 명세 (초안)

## 모델 계층

- `Library`: 원본 root 위치/접근 방식(`managedCopy` 또는 `externalReference`), catalog DB 버전, 기본 cache 정책.
- `Device`: immutable stable ID가 아니라 `(identity value, observed by, confidence, first/last seen)`을 기록한다. serial/dongle ID가 없으면 허위로 동일성을 단정하지 않는다. 모델/firmware/software fingerprint는 관측치다.
- `Route`: device link(선택), route key, 시작/종료 추정, 확실도, segment sequence 및 source provenance.
- `Segment`: route ordinal, candidate time interval, open/in-progress/complete/unknown 상태, 관측 파일 목록.
- `SourceFile`: 역할 추정(camera/log/metadata/unknown), remote/local path, size, timestamps, codec/schema clues, checksum, transfer and verification state.
- `RawEvent`: segment identity, message/service name, raw schema/data reference, source frame offset, all raw clocks/units/validity. Unknown fields survive through raw bytes and a registry-backed view.
- `SignalSeries`: field path, dynamic value type, units if known, timestamp domain, sample rows/blocks, source message and schema ID. Boolean/enums/discrete state remain typed rather than coerced to floats.
- `VideoFrameIndex`: stream, frame ID when present, decode PTS/DTS, acquisition/encode metadata when available, keyframe index, segment-relative offsets, evidence source/confidence.
- `ClockMapping`: source clock domain -> route monotonic mapping, points/segments, model (offset/affine/piecewise), residual bounds and provenance.
- `DerivedOperation`: parent identities, operator, exact parameters, time window, alignment/missing-data/duplicate policies, result unit, version/hash.
- `LayoutDocument`: schema version, canvas size/aspect ratio, canonical normalized rect, z-order, opacity/background, source binding, panel type/configuration, provenance.

SQLite catalog/indexes do not become authority for raw readings. Large event and signal blocks may be held in indexed on-disk sidecars or memory-mapped stores; a storage format decision requires sample routes and profiling before implementation. Data access is paginated/windowed.

## Timestamp vocabulary

Each time value carries domain, value, unit, source, and uncertainty. Similar-looking clocks are not merged silently.

| Name | Meaning | Use |
|---|---|---|
| `logMonoTime` | cereal Event monotonic timestamp (nanosecond domain as emitted by schema) | primary log order/domain; preserve integer raw value |
| `measurementTime` | physical sample/acquisition time, when schema provides it | sensor semantics; may differ from message send time |
| `publishTime` | message publication/send time if explicitly available | event transport semantics |
| `receiveTime` | subscriber/log receive time if explicitly available | logging/transport latency |
| `cameraCaptureTime` | camera frame acquisition/exposure time if present | correlate visual event with sensors |
| `encodeTime` / `PTS` / `DTS` | video encoder/container timing evidence | decode presentation and ordering; keep PTS vs DTS distinct |
| `utcTime` | UTC/epoch time when a source provides a wall-clock mapping | user calendar and route date, never assume monotonic equals UTC |
| `routeTime` | canonical route-relative coordinate `T` in nanoseconds | playback, graph axes, markers, export frame selection |

The canonical coordinate `T` is a route-relative nanosecond coordinate derived from a selected monotonic anchor and explicit clock mappings. Keep raw clock values unchanged. If the anchor is absent or discontinuous, a segment-local time domain may be shown without falsely claiming continuity.

## Mapping and synchronization

1. Prefer an explicit frame ID or timestamp relation present in video/log metadata.
2. Otherwise inspect original message schema and source code for camera state/encoder index and per-frame timestamps. Validate on a real route before implementing a mapping.
3. Convert each evidence pair to a `ClockMapping` with source domain, target route domain, method, sample count, residual distribution, validity interval, and uncertainty bound.
4. Use offset only if residuals support offset; use affine drift only if residuals support a stable rate correction; piecewise segments must expose boundaries.
5. When no mapping evidence exists, display unsynchronized or uncertain. File start time and frame number alone are not a valid synchronization basis.

No values or frames are fabricated for gaps. A held-last-value display is permitted only as a visual policy that is clearly marked and never enters source data or analysis. Actual analyses require explicit sample/window/alignment policy.

## Sampling and segment boundaries

- Raw rows retain original order, timestamps, values, validity flag and source sequence/offset. Duplicate timestamps are retained; a query can return all rows.
- Out-of-order rows are preserved and flagged. A derived time-aligned series must choose stable sort/duplicate reduction explicitly.
- Non-uniform data stays event-based. Interpolation/resampling is a derived operation with named method, target frequency, max gap and edge policy.
- Missing values remain missing. No implicit zero fill or extrapolation.
- Route concatenation maps per-segment monotonic origins into route time only with verified boundary evidence; retain segment-local time and seam uncertainty.
- Unsupported union values and schema fields remain inspectable as raw payload/unknown field references when safe decoding is unavailable.

## Display LOD versus analysis values

Graph rendering may query an extrema-preserving envelope (e.g. per-pixel min/max plus first/last) at current time range and pixel width. This is a visualization cache only. Cursor reads, statistics, FFT, PSD, correlation, integration, export annotations and CSV use raw or explicitly materialized derived samples, not the display envelope. Every cache key includes source version/hash and view parameters.

## Initial candidate layout schema

`LayoutDocument` is a versioned, portable JSON document. Panel rectangle uses normalized `[0,1]` canvas units so desktop window size is irrelevant. Canvas has explicit pixel-independent width/height/aspect profile; pixel dimensions are chosen at export. Panel references use semantic source paths and do not embed driving data. Unknown future panel config fields should be preserved for forward compatibility where possible.
