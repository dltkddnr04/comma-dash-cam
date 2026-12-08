# M0 조사 및 설계 결과

**상태: 초기 조사 문서 작성 완료.** 조사 기준일은 2026-12-08 (KST)이다. 이전 상태표기와 달리 실기기 USB는 로컬 코어 구현의 선행조건이 아니다.

## 결론

조사한 기존 도구 중 제품 요구사항 전체를 충족하는 것은 없다. `comma-sync`가 SSH 기반 로컬 주행 데이터 수집과 카메라 영상 합성에서 가장 가깝지만, ALT USB 지원 근거와 범용 로그 탐색, 여러 센서의 공통 타임라인, 공학 분석, 편집 가능한 콘텐츠 캔버스, 결정론적 영상 내보내기까지 제공한다고 확인되지 않았다. Replay, Cabana, PlotJuggler는 각각 재생, CAN/DBC, 공학 그래프의 선례이며 통합된 Mac 워크스테이션은 아니다. 다른 애플리케이션의 구현 코드를 가져오거나 포크하지 않는다.

본 프로젝트의 제품 방향은 **Swift/SwiftUI 기반의 로컬 우선 macOS 앱**이다. 로컬 Route 31/32의 기존 분석 자료가 RLOG/Cap'n Proto/DBC/시각분석 처리의 구체적인 검증 자료임을 확인했다. 기존 Python 분석 의존성을 제품에 그대로 탑재할지, native parser/Accelerate로 옮길지의 선택은 실 Route 자료를 통한 parity·memory·배포 spike로 결정한다. 전송은 Library에 데이터를 공급하는 `RouteSource` 입력 adapter다. 미리보기와 출력은 **동일한 캔버스 renderer**를 사용한다.

## 개발 환경 및 저장소 관찰

- `dltkddnr04/comma-dash-cam` 공개 저장소가 확인되었다. 저장소는 2026-12-07 생성, 기본 브랜치 `main`, size 0, 커밋·파일 0개였다. 로컬 디렉터리는 비어 있었고 이 기존 원격 저장소를 clone했다. 신규 저장소는 만들지 않았다.
- 작업 Mac은 Apple Silicon (`arm64`, macOS/Darwin 27.2.0), Xcode 27.2 및 Swift 6.4.2이다. `ssh`, `zstd`, `ffmpeg`가 PATH에 있고 Homebrew 목록/PATH에서 `adb`, `capnp`는 확인되지 않았다.
- 워크스페이스 볼륨의 여유 공간은 확인 시점 약 43 GiB였다. 이는 수백 GB 대용량 데이터 검증에 외장 저장 공간이 필요하다는 점도 의미한다.
- `system_profiler SPUSBDataType`에서 USB 장치 항목이 출력되지 않았고 `/dev/cu.*`에는 Bluetooth/debug/wlan 포트만 보였다. 따라서 현재 실기기 미연결로 판단한다. `networksetup -listallhardwareports`는 시스템 권한 오류(-60008)로 확인되지 않았다.
- **최초 확인 당시:** `mdfind` 파일명 검색에서 `rlog.zst`, `qlog.zst`, `fcamera.hevc`, `ecamera.hevc`, `dcamera.hevc`, `qcamera.ts` 일치 항목이 없었다. Spotlight에 색인되지 않은 위치가 있을 수 있어 그때도 Mac 전체에 자료가 없다고 단정하지 않았다. 아래 후속 조사에서 기존 Codex 분석 작업공간과 Route 자료를 찾았다.
- comma four, ALT 포트, Jetlink 상태는 이번 세션에서 관찰되지 않았다.

### 후속 조사 업데이트 (2026-12-08)

기존 Codex 대화 기록에서 Route 31·32 분석 작업공간을 찾아, 사용자의 1.9 GB Route ZIP과 파서·DBC·신호 분석 결과를 확인했다. 근거와 제품 영향은 [Route 31/32 validation](../route31-32-validation.md)에 정리했다. 초기 M0에서 Downloads/Codex 영역을 검색하지 않았던 한계를 보완한 결과다. 기기 연결 상태는 여전히 미확인이다.

## 문서

- [제품 요구사항](requirements.md)
- [선행 프로젝트 조사](prior-art.md)
- [Route 31/32 기존 기술 검증](../route31-32-validation.md)
- [병렬 개발 계획](../development-plan.md)
- [시스템 아키텍처](architecture.md)
- [데이터 모델 및 Canonical Timeline](data-model-timeline.md)
- [USB/네트워크 전송 설계 및 측정 계획](transport.md)
- [기술 스택 및 의존성 결정](technology-stack.md)
- [로드맵 및 검증 계획](roadmap-validation.md)
- [결정 기록 및 미확인 사항](decisions-open-questions.md)

## 사실·실측·추론 구분

- **확인 사실:** 위 저장소 API 및 로컬 시스템 명령 결과, 연결 프로젝트의 README/라이선스와 공식 openpilot 문서.
- **실측 결과:** 이번 세션에서 가능한 USB 장치 열거 결과만 해당하며, 기기 연결/링크 속도/파일 전송은 측정하지 못했다.
- **설계 판단:** 요구사항과 확인한 프로젝트 기능의 차이에 근거한 아키텍처 선택.
- **가설/미확인:** comma four ALT의 USB 역할과 프로토콜, 현재 AGNOS/openpilot 포크별 서비스 상태, 실제 대역폭, Jetlink 충돌, 실데이터 동기화 정확도.

이 문서는 최초 M0 보고서다. 이후 확인된 Route 31/32 근거로 개발 계획과 dependency decision을 갱신했다. USB 검증은 [별도 전송 트랙](../development-plan.md)으로 이동했으며 로컬 코어 구현을 막지 않는다. 카메라/로그 동기화는 별도 실영상 증거를 확보하기 전까지 검증 완료로 간주하지 않는다.
