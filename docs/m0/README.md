# M0 조사 및 설계 결과

**상태: 문서 초안 완료, 실기기 USB 검증 대기.** 조사 기준일은 2026-12-08 (KST)이다.

## 결론

조사한 기존 도구 중 제품 요구사항 전체를 충족하는 것은 없다. `comma-sync`가 SSH 기반 로컬 주행 데이터 수집과 카메라 영상 합성에서 가장 가깝지만, ALT USB 지원 근거와 범용 로그 탐색, 여러 센서의 공통 타임라인, 공학 분석, 편집 가능한 콘텐츠 캔버스, 결정론적 영상 내보내기까지 제공한다고 확인되지 않았다. Replay, Cabana, PlotJuggler는 각각 재생, CAN/DBC, 공학 그래프의 선례이며 통합된 Mac 워크스테이션은 아니다. 다른 애플리케이션의 구현 코드를 가져오거나 포크하지 않는다.

본 프로젝트의 제품 방향은 **Swift/SwiftUI 기반의 로컬 우선 macOS 앱**, 데이터 코어는 **프로세스 내부의 Swift + 필요 최소한의 C++ 상호운용 모듈**, 전송은 `Transport` 인터페이스 뒤의 USB/SSH 어댑터, 미리보기와 출력은 **동일한 캔버스 렌더러**로 정한다. USB 우선 경로는 실기기 호환성과 속도 검증 전까지 확정하지 않는다.

## 개발 환경 및 저장소 관찰

- `dltkddnr04/comma-dash-cam` 공개 저장소가 확인되었다. 저장소는 2026-12-07 생성, 기본 브랜치 `main`, size 0, 커밋·파일 0개였다. 로컬 디렉터리는 비어 있었고 이 기존 원격 저장소를 clone했다. 신규 저장소는 만들지 않았다.
- 작업 Mac은 Apple Silicon (`arm64`, macOS/Darwin 27.2.0), Xcode 27.2 및 Swift 6.4.2이다. `ssh`, `zstd`, `ffmpeg`가 PATH에 있고 Homebrew 목록/PATH에서 `adb`, `capnp`는 확인되지 않았다.
- 워크스페이스 볼륨의 여유 공간은 확인 시점 약 43 GiB였다. 이는 수백 GB 대용량 데이터 검증에 외장 저장 공간이 필요하다는 점도 의미한다.
- `system_profiler SPUSBDataType`에서 USB 장치 항목이 출력되지 않았고 `/dev/cu.*`에는 Bluetooth/debug/wlan 포트만 보였다. 따라서 현재 실기기 미연결로 판단한다. `networksetup -listallhardwareports`는 시스템 권한 오류(-60008)로 확인되지 않았다.
- `mdfind` 파일명 검색에서 `rlog.zst`, `qlog.zst`, `fcamera.hevc`, `ecamera.hevc`, `dcamera.hevc`, `qcamera.ts` 일치 항목이 없었다. Spotlight에 색인되지 않은 위치가 있을 수 있으므로 Mac 전체에 자료가 없다고 단정하지 않는다. 이번 세션에서 실제 Route 자료는 확보되지 않았다.
- comma four, ALT 포트, Jetlink 상태는 이번 세션에서 관찰되지 않았다.

## 문서

- [제품 요구사항](requirements.md)
- [선행 프로젝트 조사](prior-art.md)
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

실기기 검증이 끝나기 전까지 M0를 완료로 선언하지 않는다. 제품 구현으로 넘어가기 전에 [USB 검증 관문](transport.md#검증-관문)을 통과해야 한다.
