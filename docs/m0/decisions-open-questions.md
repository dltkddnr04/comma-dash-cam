# 주요 기술적 결정 및 미확인 사항

## ADR-0001: 네이티브 macOS 앱

- **상태:** 채택 (제품 정의)
- **결정:** Swift/SwiftUI 중심, 필요한 AppKit/C++/Metal 사용. Electron/WebView 제품 기반으로 삼지 않는다.
- **이유:** 사용자 요구와 macOS 네이티브 기능, canvas 및 로컬 미디어 경로 요구.
- **결과:** 순수 Swift/C++ interop와 외부 바이너리 배포/서명 문제를 M0 spike에서 확인.

## ADR-0002: 수집과 분석은 로컬 우선, 원본 불변

- **상태:** 채택
- **결정:** 원본 bytes와 timestamps가 authority. index/cache/derived output을 분리하고 device는 읽기 전용.
- **이유:** 개인정보, 재현성, 신뢰 및 복구 요구.
- **결과:** 외장 참조 파일의 lifecycle/permission을 catalog에 기록; 모든 파생 연산을 provenance 포함 데이터로 표현.

## ADR-0003: USB 전송은 실기기 측정 후 결정

- **상태:** 실기기 검증 보류
- **결정:** ADB pull/sync, ADB-forwarded SSH, USB network SSH를 후보로 둔다. 아무 프로토콜도 가정하거나 강제하지 않는다.
- **근거:** 현재 Mac에서 comma device/ADB binary가 관찰되지 않았다. 포트 대역폭만으로 파일 처리량을 추정할 수 없다.
- **결과:** 원격 취득은 프로토콜과 성능을 검증한 뒤 별도 트랙으로 구현한다. 이 검증은 로컬 파일 import, library, parsing, timeline 및 playback 작업의 선행 조건이 아니다.

## ADR-0004: transport와 상위 transfer/library 모델 분리

- **상태:** 채택
- **결정:** USB와 네트워크 수집 경로는 구현 시 동일한 상위 read-only 취득 계약과 작업 상태 모델에 연결한다. 검증 전부터 구체 transport adapter나 범용 계층을 만들지 않는다.
- **이유:** 네트워크/USB에 따라 library와 resume/integrity code가 중복되는 것을 방지.
- **결과:** 실제로 보장하지 않는 resume/hash capability는 capability flag와 UI 안내에 반영.

## ADR-0005: 하나의 canonical playhead와 원본 clock 보존

- **상태:** 채택
- **결정:** route-relative playhead 하나를 `PlaybackCursor`가 관리한다. 각 message/frame clock은 원본 영역에 보존하고 evidence가 있는 매핑으로 해석.
- **이유:** panel drift 방지, synchronization uncertainty를 정직하게 보이기 위함.
- **결과:** route/segment clock discontinuity 및 unsynchronized state를 first-class model로 표현.

## ADR-0006: preview와 export는 공통 장면 의미론 공유

- **상태:** 채택 (렌더 API 및 offline encoder 구현은 후속 E 트랙)
- **결정:** 같은 LayoutDocument와 common scene renderer를 preview/export가 사용한다. live screen capture는 사용하지 않는다.
- **이유:** WYSIWYG 불변조건과 frame determinism.
- **결과:** renderer가 UI window 크기/상태에 의존하면 안 된다; video frame의 target timestamp를 명시적으로 공급.

## ADR-0007: PlotJuggler/다른 앱을 embed/fork하지 않고 필요한 범용 데이터 의미론을 독립 구현

- **상태:** 채택
- **결정:** 외부 제품 소스코드를 복사하거나 앱을 조립하지 않는다. 공식 schemas/DBC 및 사용 허가된 범용 라이브러리만 dependency policy로 채택한다.
- **이유:** native product identity와 공통 camera/timeline/layout/export 필요. 라이선스·배포 dependency를 한정.
- **결과:** plugin ideas와 format/algorithm principles는 참조만 하고, 라이선스 inventory 유지.

## 미확인 사항 및 필요한 다음 증거

| 질문 | 현재 상태 | 필요한 확인 |
|---|---|---|
| comma four ALT 포트가 host에 어떤 USB interfaces를 노출하는가? ADB interface 또는 USB network인가? | 모름; 이번 Mac에서 기기 열거 없음 | 실제 comma four+ALT cable descriptor/`ioreg`/USB tree capture, 여러 software states |
| AGNOS에서 ADB가 실행/인증 가능한가, device unlock 등 상호작용이 필요한가? | 모름; Mac에 `adb` 없음 | official platform-tools로 USB authorization/state 및 read-only shell/pull 검사 |
| ADB `pull`, sync, SSH forward, USB network 중 유효 속도와 CPU 비용은? | 측정 안 됨 | 동일 route/file benchmark matrix 및 병목 분해 |
| SSH daemon/authorized key는 stock openpilot/ZoomPilot에 기본 제공되는가? | 설정/버전에 따라 달라질 수 있음; 일반 프로젝트 문서상 developer opt-in 사례가 있음 | 지원할 여러 fork/version의 실제 source/config 및 read-only status |
| Jetlink이 ALT port/USB network/ADB/SSH 서비스를 점유하는가? | 모름; 사용자 Mac/기기에서 실행 상태 관찰 불가 | 정지/변경 없는 상태 확인, 격리된 승인 시험; 경쟁 기능을 종료하지 않음 |
| 기기의 route directory layout/filename/active segment semantics가 포크별로 어떻게 다른가? | 공식 docs는 일반 위치를 설명하지만 요구사항은 포크 이질성을 전제 | 실제 device tree/listing 및 openpilot/ZoomPilot source revisions |
| 비디오 frame ID/acquisition time/encoder index와 cereal message 사이의 실제 대응은? | 문서만으로 동기 정확도 불충분 | 해당 버전의 camera pipeline/metadata source 조사 + real segment frame/log sample 비교 |
| AVFoundation/VideoToolbox가 실제 raw `.hevc` streams와 comma metadata를 어떻게 seek/decode하는가? | API 후보; 실데이터 미검증 | native decode spike와 HW decoder/PTS/seek instrumentation |
| 보유 Mac/외장 SSD에 이용 가능한 실데이터가 있는가? | 기존 Codex 분석 작업공간에서 Route 31/32 ZIP 및 파생 분석을 확인함; 현재 저장소에는 원본 복사본을 두지 않음 | 기존 분석을 parser/analysis 기준으로 활용. 카메라 자료와 playback/sync 검증 자료가 있는지는 별도로 확인 |
| `homeconnect`의 현재 license는 무엇인가? | 본 문서 작성 시 repository license endpoint 확인 부족 | M2 dependency/reference 재사용 검토가 생기면 SPDX/license API에서 재확인. 현재 source reuse 계획 없음 |

## 미검증 항목과 진행 영향

현재 Mac에서 comma four USB 열거 및 ADB 사용 가능 상태를 관찰하지 못했고, 로컬 개발 디렉터리에도 실데이터 fixture가 확인되지 않았다. 따라서 ALT USB 프로토콜/처리량과 실데이터 기준 parsing·video·sync 결과는 미검증 상태다. 해당 증거가 생기면 원격 수집 기술 결정을 갱신한다. 이 공백은 로컬 route catalog, 파일 import 및 core parser/timeline 작업을 중단시키지 않으며, 실제 자료가 없을 때는 공개/합성 fixture 결과를 실기기 검증과 구분해 기록한다.
