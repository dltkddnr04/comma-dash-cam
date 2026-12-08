# 병렬 개발 계획

네이티브 작업 공간의 상태 소유권과 실제 데이터 연결은 [macOS Workbench](workbench.md)에 기록한다. Library, Viewer, Analysis는 동일한 Route 선택을 공유한다. 공통 타임라인, GPS, 카메라 투영, 분석 및 내보내기는 각 데이터 제공 경로의 검증과 함께 연결한다.

현 상태를 순차 M0→M5 승인 게이트로 운용하지 않는다. 실기기 연결은 전송 어댑터를 검증하는 별도 트랙이다. 로컬 Route 입력과 이미 존재하는 Route 31/32 근거를 사용해 제품 코어를 진행한다.

## 개발 트랙

| 트랙 | 산출물 | 선행 조건 | 지금 진행 가능 |
|---|---|---|---|
| **P — Canonical Route Library** | 로컬 폴더/ZIP 참조·복사 import, source manifest, route/segment/file catalog, 누락·손상·미확인 상태 | 없음 | 예 |
| **L — Log & CAN** | RLOG/QLOG stream reader, schema registry, dynamic field browser, CAN/sendcan, DBC import/decode, range query | P의 immutable source API; 초기 spike는 직접 경로 fixture 가능 | 예 |
| **V — Camera** | elementary/container inspection, HEVC/H.264 decode, keyframe/index, segment playback | P의 source API와 Route video samples | API/prototype 시작 가능; 실제 stream validation은 samples 필요 |
| **T — Canonical Timeline** | monotonic/event/sensor/camera clocks, mapping provenance/uncertainty, common playhead | L + V metadata contracts. 구현/fixture testing은 독립 동시 진행 가능 | 예; video sync claim은 보류 |
| **U — Native Workbench/UI** | SwiftUI app shell, Route browser, reconstructed stock UI panels, scrubber, media/log inspectors | P/L/V/T contracts; rough scene semantics | 예; storyboard 및 app shell 병행 |
| **A — Analysis & Visualization** | arbitrary signal query, plots/numeric/status/CAN/map panels, derived-operation graph, scientific analysis | L/T series/time-window API; raw values | 예 |
| **E — Layout & Export** | portable `LayoutDocument`, editable canvas, shared scene renderer, offline writer/export jobs | U panel/scene contracts; V/T frame provider. layout authoring can precede real synchronized sources | 예; renderer/output completion follows real media+timeline providers |
| **X — Device Acquisition** | USB/ADB/SSH/network discovery/session/download/resume and benchmark | P의 input adapter boundary only; actual protocol selection needs comma four | API contract 바로 가능; physical implementation/claim is separate |
| **R — Release/Hardening** | performance, memory, privacy, signing/notarization, accessibility, package | app and core vertical slices | packaging experiment starts early, release gates remain late |

## 의존성 그래프

```mermaid
flowchart LR
  P[Canonical Route Library] --> L[Log & CAN]
  P --> V[Camera]
  P --> X[USB / Network Input Adapter]
  L --> T[Canonical Timeline]
  V --> T
  P --> U[Native Workbench UI]
  T --> U
  L --> A[Analysis & Visualization]
  T --> A
  U --> E[Layout & Offline Export]
  T --> E
  V --> E
  R[Release / Hardening] -. early bundle spike .-> P
  R -. final gates .-> E
```

P, L, V, U, X는 별도 코드 구역으로 병렬 진행한다. 초기에 계약이 충분하지 않으면 각 트랙은 파일 fixture와 프로토콜 형식에 대한 명시된 계약으로 진행하고, 불확실한 기능 완료 표시는 금지한다. 분석 및 GUI는 전송 방식 구현을 기다리지 않는다.

## 수직 제품 슬라이스 순서

1. **Local library slice:** 기존 Route 폴더/ZIP을 참조로 등록하고 segment·파일·manifest 및 coverage를 표시한다. 원본은 그대로 둔다.
2. **Log browser slice:** Route 31/32 source fixture에 직접 연결해 zstd/Cap’n Proto stream parse, schema/union/원본 timestamp를 노출한다. 기존 분석의 known-output과 일치 범위를 기록한다.
3. **Native UI slice:** Route picker, stock UI reconstruction preview, shared playback cursor, 임의 신호 graph와 numeric/DBC browser를 한 macOS 창에 연결한다.
4. **Camera/timeline slice:** 실제 `.hevc`/`.ts` 자료와 message timestamps를 받아 multi-camera playback/provider 및 sync confidence를 표시한다. 존재하지 않는 metadata는 추정해서 채우지 않는다.
5. **Layout/export slice:** 자유 캔버스 문서와 동일 render provider를 이용해 고정 시간의 offline frame을 만들고, 실제 video/log source로 playback/preview/export 비교를 수행한다.
6. **Acquisition slice:** 실기기 전송을 Route Library input adapter로 붙인다. transfer end-to-end 구현은 P source API를 사용하며 별도 product service/library를 만들지 않는다.

## 선행조건이 바뀌는 원칙

- USB 성능/가용성은 X 트랙의 판단이다. USB가 없거나 느려도 P/L/V/T/U/A/E는 진행한다.
- Timeline의 data-domain model은 지금 정의하지만 video↔log mapping accuracy는 실제 video frame evidence가 있을 때만 측정 완료로 기록한다.
- preview/export는 동일 layout 및 scene API 계약을 초기에 공유한다. 실제 encoder와 hardware acceleration 지원 여부는 macOS spike로 확인한다.
- 공용 타입과 I/O는 작은 protocols로 둔다. 방향별 mock implementation을 완료된 기능처럼 남기지 않는다.
- Python 분석 결과와 기존 CSV는 비교 기준이며 production source of truth가 아니다. 파서/수치 engine은 실제 Route로 대체 가능성을 비교한 뒤 선택한다.
