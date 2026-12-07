# 시스템 아키텍처 (제안)

## 프로세스 및 계층

초기 버전은 하나의 네이티브 macOS 프로세스 안에서 분리된 모듈로 구성한다. 서비스화하지 않는다. CPU/GPU 자원을 쓰는 ingest, indexing, decoding, export 작업은 Swift structured concurrency의 별도 작업으로 실행하고 UI 스레드에 영향을 주지 않게 한다.

```text
SwiftUI App / AppKit window, panels, commands
        │
Workspace Coordinator ── Playback State (single canonical playhead)
        │                         │
Layout Document ── Scene Renderer ── Preview / Offline Export
        │                         │
Library + Metadata DB       Analysis / Timeline / Video
        │                         │
Transfer Manager ── Transport adapters     Signal Store / Schema Registry
        │                                         │
 USB ADB? / SSH(SFTP?)                         Zstd/BZip2 + Cap'n Proto + DBC
```

모듈 경계:

- **Device Discovery:** USB attachment/ADB server state 및 Bonjour/mDNS/사용자 지정 host 탐색. `DeviceIdentity`에는 출처와 신뢰도를 저장한다.
- **Device Transport:** 공통 `DeviceSession`의 capability 확인, remote listing/read, storage/device metadata. 구현 후보는 ADB sync와 SSH/SFTP이며 아직 후보이다.
- **Transfer Manager:** 계획, 제한된 동시성, 임시 파일, pause/resume/retry/cancel, 로컬 검증, 완료 commit. 전송 방식과 독립.
- **Data Library:** 원본 저장/참조, immutable manifest, 인덱스/캐시 위치, route/segment 및 사용자 메모 관리.
- **Schema Registry / Log Decoder:** schema origin/hash/version 및 dynamic Cap'n Proto traversal, unknown union/field preservation.
- **Signal Store / Timeline Engine:** chunked timestamped series와 원본 시각의 정렬/매핑, query windows, discontinuity.
- **Video Decoder / Playback Engine:** AVFoundation/VideoToolbox decode, 프레임 PTS 및 metadata 매핑. 공통 playhead에서 렌더러로 프레임 제공.
- **Analysis Engine:** 원본을 직접 바꾸지 않는 derived signal graph와 parameter provenance.
- **Layout Document / Visualization Renderer:** 버전이 있는 Codable 문서와 동일한 semantic scene construction. SwiftUI preview 및 Metal/Core Animation/AppKit의 실출력 선택은 M3/M4 기술 spike 후 확정한다.
- **Export Engine:** 고정 시각별 장면 요청, 프레임 평가, VideoToolbox writer/encoder, 오디오 처리, queue/cancel/검증. 화면녹화 금지.

## Canonical Source of Truth

| 정보 | 권위 데이터 |
|---|---|
| 주행 원본 bytes 및 원본 타임스탬프 | 가져온 파일/다운로드 파일과 저장 시점 SHA-256. 원본은 수정하지 않는다. |
| Device/Route/Segment 메타데이터 | Library SQLite catalog의 출처 표시가 있는 관측값. 기기 값, 로그 값, 파생값을 구분한다. |
| 현재 재생 위치/상태 | 앱의 단일 `PlaybackSession` (route set, canonical time, playback state, rate, loop). 패널은 관찰자일 뿐 별도 시계가 없다. |
| 사용자 레이아웃 | versioned JSON `LayoutDocument` 파일/DB 문서. 캔버스 크기와 패널 rect는 canonical normalized coordinate이다. |
| 파생 신호/분석 | immutable `DerivedOperation` DAG: 입력 series identity/hash, 연산, 파라미터, sampling/missing-data 정책, 소프트웨어 버전. |
| 화면/출력 장면 | layout + playhead + route data + render profile의 순수 scene description. 미리보기와 export가 함께 사용한다. |

## 데이터 경로

1. 기기 adapter는 원격 파일 메타데이터와 변경 여부를 조회하고, Transfer Manager가 임시 파일로 chunk 전송한다.
2. 파일 크기/hash/안정성 검증 후 원본 영역에 원자적으로 이름을 확정하고 Library manifest를 commit한다. 검증 실패는 quarantine 영역에 두고 정상 Route로 노출하지 않는다.
3. Indexer는 segment 단위로 스트림 파싱해 metadata 및 query index를 만든다. 캐시 재생성은 원본에 영향이 없다.
4. PlaybackSession이 route-relative canonical time을 제공한다. video frame, message samples, map cursor, graph marker는 원본 clock mapping을 통해 그 시각을 해석한다.
5. Preview/Export는 동일한 `SceneInput -> SceneDescription -> Renderer` 경로를 실행한다. export는 고정된 출력 tick을 생성하고 각 tick에 필요한 데이터를 지연 로드한다.

## 복구 및 대용량 처리

- 작업 큐와 완료 manifest는 종료 후 복원 가능해야 한다. 임시 파일은 검증되기 전까지 library completeness에 포함하지 않는다.
- 로그와 비디오는 segment/chunk 기반으로 조회한다. 그래프는 보이는 time window와 pixel width에 맞춰 LOD를 질의한다.
- 비디오·분석·export는 memory budget과 bounded queues를 사용하며 작업별 peak memory를 측정한다.
- 외장 저장소 URL/bookmark 해제는 오류 상태로 보존하고 파일 자체를 자동 삭제하지 않는다.
- catalog와 cache를 분리해 cache 삭제 시 원본 및 사용자 메모가 사라지지 않게 한다.
