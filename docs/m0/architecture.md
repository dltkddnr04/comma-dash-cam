# 시스템 아키텍처 (제안)

## 프로세스 및 계층

제품 UI·Library·playback session·layout/export orchestration은 Swift/SwiftUI 기반 네이티브 앱 안의 모듈로 구성한다. 원격 수집, 파싱 및 분석은 각각 별도 service가 아니다. worker 프로세스가 필요한지는 Python runtime comparison spike 결과로 판단하며, 사용하더라도 앱 번들 안의 로컬 job worker로 제한한다. network server나 microservice를 만들지 않는다. ingest, indexing, decoding, export 작업은 cancellable bounded jobs로 실행하고 UI 스레드와 메모리 예산에 영향을 주지 않게 한다.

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
 USB ADB? / SSH(SFTP?)                         Local Parser/Analysis Engine (runtime TBD)
```

모듈 경계:

- **Device Discovery:** USB attachment/ADB server state 및 Bonjour/mDNS/사용자 지정 host 탐색. `DeviceIdentity`에는 출처와 신뢰도를 저장한다.
- **RouteSource / Device Transport:** Canonical Library에 데이터를 공급하는 입력 adapter. Local folder/ZIP은 첫 기준 입력이다. 이후 공통 capability를 통해 remote listing/read를 제공하는 USB/SSH 후보를 연결한다.
- **Import/Transfer Manager:** 로컬 ingest 및 추후 remote transfer 모두 공통 source manifest, temporary/staged state, integrity, cancellation, completion commit을 사용한다. 원격 protocol 차이는 adapter 내부에 둔다.
- **Canonical Route Library:** 원본 저장/참조, immutable manifest, 인덱스/캐시 위치, route/segment/file completeness, 사용자 메모 관리. SQLite는 metadata index이며 raw file authority가 아니다.
- **Schema Registry / Log Decoder:** schema origin/hash/version 및 dynamic Cap'n Proto traversal, unknown union/field preservation. Python `pycapnp` direct read와 C++ dynamic API path는 동일 local ZIP fixture로 비교 중이다.
- **Signal Store / Timeline Engine:** chunked timestamped series와 원본 시각의 정렬/매핑, query windows, discontinuity. Existing Route 31/32 work establishes parsing/analysis assumptions; it is not a video synchronization result.
- **Video Decoder / Playback Engine:** AVFoundation/VideoToolbox decode, 프레임 PTS 및 metadata 매핑. 공통 playhead에서 렌더러로 프레임 제공.
- **Analysis Engine:** 원본을 직접 바꾸지 않는 derived signal graph와 parameter provenance. NumPy/SciPy output from existing analyses supplies golden numeric references; shipping runtime remains an explicit dependency decision.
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

1. Local file/ZIP adapter initially enumerates a chosen source. Future device adapter obtains remote file metadata read-only. The same Import/Transfer Manager feeds both into staged Library entries.
2. File size/hash/source checks are completed before a staged source is registered as a complete Route. Damaged or uncertain portions stay explicitly marked; they are not silently repaired.
3. Indexer는 segment 단위로 스트림 파싱해 metadata 및 query index를 만든다. 캐시 재생성은 원본에 영향이 없다.
4. PlaybackSession이 route-relative canonical time을 제공한다. video frame, message samples, map cursor, graph marker는 원본 clock mapping을 통해 그 시각을 해석한다.
5. Preview/Export는 동일한 `SceneInput -> SceneDescription -> Renderer` 경로를 실행한다. export는 고정된 출력 tick을 생성하고 각 tick에 필요한 데이터를 지연 로드한다.

## 복구 및 대용량 처리

- 작업 큐와 완료 manifest는 종료 후 복원 가능해야 한다. 임시 파일은 검증되기 전까지 library completeness에 포함하지 않는다.
- 로그와 비디오는 segment/chunk 기반으로 조회한다. 그래프는 보이는 time window와 pixel width에 맞춰 LOD를 질의한다.
- 비디오·분석·export는 memory budget과 bounded queues를 사용하며 작업별 peak memory를 측정한다.
- 외장 저장소 URL/bookmark 해제는 오류 상태로 보존하고 파일 자체를 자동 삭제하지 않는다.
- catalog와 cache를 분리해 cache 삭제 시 원본 및 사용자 메모가 사라지지 않게 한다.
