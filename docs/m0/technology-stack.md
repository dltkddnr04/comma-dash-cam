# 기술 스택 및 의존성 선정 근거

M0의 스택은 제품 제약에서 나온 초기 선택이다. 구현 spike와 실제 데이터 분석을 거쳐 바뀔 수 있다. UI를 WebView/Electron에 얹거나 별도 서버를 요구하지 않는다.

## 제안

| 관심사 | 초기 선택 | 근거 / 확인 사항 |
|---|---|---|
| 앱/UI | Swift, SwiftUI; 창/패널 상호작용은 AppKit 병행 | macOS native 접근성/파일 picker/security-scoped bookmarks, command/keyboard 및 네이티브 배포. 자유 canvas 편집/고해상도 export 미리보기 통합을 M4에서 검증. |
| 동시성 | Swift Concurrency, `AsyncSequence`, bounded task groups | 취소 가능한 검색/transfer/decode pipeline. 하나의 process 내에서 작업 큐와 UI 격리. |
| 저장소 | SQLite 메타데이터/catalog + 별도 immutable source files + 재생성 가능한 cache | 대용량 원본을 DB blob에 넣지 않고, 파일 무결성과 metadata transaction을 분리. 대규모 series index format은 실데이터로 benchmark 전 확정 금지. |
| SSH/network | macOS OpenSSH system client/API를 최소 래핑하는 방법 우선 비교. Bonjour/mDNS는 Network.framework/Bonjour 검토 | `known_hosts`, 기존 key 및 agent를 존중하고 host-key verification을 유지. 외부 SSH 클라이언트가 이미 설치됐다고 가정하지 않도록 배포·라이선스·경로 검증. |
| USB ADB | 첫 실험은 Android platform-tools host `adb`와 표준 protocol baseline | 현재 개발 Mac에는 없음. 사용자 배포에 시스템 설치를 요구하지 않도록 bundled CLI 또는 native library 가능성, 라이선스/코드서명/장치 안정성을 검토. 실제 interface가 확인된 후 선택. |
| 압축 | Apple Compression framework 가능성 조사 + zstd/BZip2 native dependency fallback | openpilot 문서상 RLOG/QLOG zstd. BZip2는 지원 요구사항이지만 실데이터에서 사용 여부 확인. 속도/호환성/메모리 비교 전 구현 lib 확정 안 함. |
| cereal/Cap'n Proto | 공식 schema를 기반으로 한 C++ Cap'n Proto reader를 좁은 C ABI로 Swift에서 호출하는 안 | official Cap'n Proto는 C++ 런타임 중심이며 공식 Swift generator를 제품 요구로 가정하지 않는다. dynamic schema traversal과 format 유지에 적합한지 spike 필요. schema source/license/hash pinning과 fork extension 고려. |
| DBC | 공식 opendbc DBC 정의를 허용된 reference data로 사용; signal decoder 구현은 parity test 후 확정 | Python 원본에 런타임 의존하지 않는 standalone app 목표. 적용할 경우 opendbc DBC의 license, notice, data/vehicle-specific coverage를 manifest로 관리. |
| 비디오 입력 | AVFoundation / VideoToolbox; AVAssetReader와 VT decompression session을 실제 `.hevc` elementary stream에서 비교 | Apple HW decode 경로 후보. 단순 플레이를 위해 사전 MP4 변환을 강요하지 않는다. `.ts` qcamera와 audio track 등 container 차이를 실파일 조사. |
| 그래픽 | SwiftUI/AppKit preview + 공통 render primitives; Metal은 다중 패널/고FPS scene raster 단계에서 채택 근거 측정 | Metal의 직접 GPU scene renderer는 WYSIWYG와 성능에 이점 가능하나 UI 패널의 두 구현을 만들 위험. 하나의 scene semantics/renderer interface에서 preview/export를 공유하는 spike로 결정. |
| 영상 출력 | AVFoundation `AVAssetWriter`/VideoToolbox hardware encoding 우선; 필요 시 ProRes profile | offline frame clock, encoder capability/quality, audio mux 등을 검증. FPS 부족 시 실시간 capture가 아닌 고정 tick 렌더. |
| 압축/범용 파일 | macOS framework 우선, 필요한 개별 native dependency만 | 설치 복잡성과 서명/공증 부담 최소화. 기능별 dependency inventory와 licenses/notice 제공. |

## 결정 유보 항목

1. SwiftPM/CMake 혼합 native target 또는 Xcode project 사용 방식. 빈 repository에 아직 build system이 없다. C++ Cap'n Proto와 Swift interop spike 결과로 선택한다.
2. Cap'n Proto dynamic reflection에 대해 각 fork의 schema 확보/버전 불일치/unknown field를 어떤 수준까지 지원할지.
3. 압축 스트림과 camera elementary streams에서 Apple SDK 지원 API 경로와 keyframe seeking 성능.
4. video rendering을 Metal 직접 구현할지, AVFoundation/Core Animation surface 조합으로 구성할지.
5. 분석용 persistent columnar cache 형식과 로컬 index storage.
6. 외부 dependency의 package/product availability가 변할 수 있으므로 해당 시점의 upstream docs/license/ABI를 기술 spike 시 재확인한다.

## 라이선스 및 배포 기준

- 구현 코드는 본 프로젝트가 신규 작성한다. 기존 프로젝트 소스코드를 가져오거나 fork하지 않는다.
- 공식 Cap'n Proto schema, DBC definitions, 범용 라이브러리는 별도 승인된 입력이다. 사용 버전, 원본 URL, commit/hash, license, notices, local modifications 여부를 기록한다.
- dependencies는 SPDX/license inventory와 고지문을 만든다. MPL/GPL/Qt/FFmpeg 구성은 선택한 binary linkage/config에 맞춰 개별 검토하며, 기능 편의를 위해 라이선스 전제 없이 묶지 않는다.
- OS 내장 framework는 OS 버전 최소 요건과 entitlements/API availability를 명시한다. 서명/공증 이전에 notarization dry-run을 수행한다.
