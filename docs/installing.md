# 최소 기능 제품(MVP) 설치 및 실행

이 저장소는 네이티브 SwiftUI macOS 앱과 독립 RLOG/QLOG 파서를 빌드합니다. Xcode 명령줄 도구, Python 3.12 및 버전이 고정된 PyPI 패키지에 접근할 수 있는 macOS 작업 디렉터리에서 다음 명령을 실행합니다.

```sh
scripts/package-app.sh
```

스크립트는 독립 파서 워커를 `.build/rlog-worker`에 빌드하고 릴리스 실행 파일을 빌드한 뒤 워커를 `Contents/Helpers`에 배치합니다. 스키마·의존성 고지를 `Contents/Resources/ThirdPartyNotices`에 복사하고 `dist/Comma Dash Cam.app`을 구성하여 로컬에서 임시(ad-hoc) 서명한 뒤 번들을 검증하고 `dist/Comma Dash Cam.dmg`를 생성합니다. 패키지 빌드 시 고정된 Python 의존성을 내려받지만 설치된 앱에는 워커와 스키마가 포함되므로 사용자가 Python, Homebrew 또는 Cap’n Proto를 설치할 필요는 없습니다. 디스크 이미지를 열어 앱을 응용 프로그램 폴더로 드래그하거나 번들을 직접 실행합니다.

```sh
open "dist/Comma Dash Cam.app"
```

스크립트는 `/Applications`에 쓰지 않습니다. `scripts/package-app.sh --no-dmg`는 앱 번들만 생성합니다. `APP_VERSION=1.2.3`으로 번들 버전을 재정의할 수 있습니다.

기본 임시 서명은 로컬 개발용이며 Developer ID 서명이 아닙니다. 다른 Mac에 배포할 때 Gatekeeper의 신뢰를 보장하지 않습니다. 일반 배포용 릴리스에는 Developer ID Application 서명 인증서, 강화된 런타임(hardened runtime), 공증(notarization) 및 공증 티켓 첨부(stapling)가 필요합니다. 사용 가능한 Developer ID 인증서로 서명하려면 패키징 시 `SIGN_IDENTITY`를 키체인의 정확한 서명 인증서 이름으로 설정합니다. 공증은 별도의 릴리스 단계입니다.

현재 번들에는 App Sandbox 권한 설정이 없습니다. 따라서 MVP는 영속적인 보안 범위 북마크 없이 사용자가 선택한 로컬 폴더와 아카이브를 읽을 수 있습니다. 앱은 `~/Library/Application Support/comma-dash-cam/Library`에 카탈로그를 저장합니다. 사용자가 Copy를 선택하지 않는 한 가져온 원본은 외부 참조로 유지합니다. ZIP 가져오기는 아카이브 메타데이터의 목록을 작성하며 로그 워커는 선택한 ZIP 항목을 압축 해제하여 별도 파일로 저장하지 않고 스트리밍 처리합니다. 워커는 이벤트·서비스 개수와 원본 `Event.logMonoTime` 샘플을 보고합니다. 신호 필드 탐색 및 카메라·로그 동기화는 현재 구현 범위에 포함되지 않습니다.

## 현재 MVP 지원 범위

macOS 27.2.1에서 카메라 미리보기를 열 때 SwiftUI AVKit 오버레이에서 비정상 종료가 발생한 충돌 보고서가 확인되었습니다. 현재 카메라 미리보기는 AppKit의 AVPlayerView를 직접 삽입합니다.

앱은 로컬 카탈로그를 열고 폴더 또는 ZIP 아카이브를 가져옵니다. 발견된 Route, Segment, 파일 인벤토리, 그룹화 신뢰도 및 가져오기 경고를 표시합니다. 로컬 폴더의 파일에 한해 macOS가 재생 가능하다고 판단한 `.ts`, `.mp4`, `.m4v`, `.mov` 파일의 AVFoundation 재생을 제공합니다. AVFoundation 리더로 실제 외장 SSD의 `qcamera.ts`에서 60프레임을 디코딩했으나 SwiftUI VideoPlayer 조작 기능과 Route 동기화는 아직 검증하지 않았습니다. ZIP 내부 항목과 원시 `.hevc` 스트림은 재생하지 않습니다.

현재 앱은 범용 스키마 필드 탐색기, CAN/DBC 신호 디코딩, 영상·텔레메트리 동기화, 순정 openpilot 패널 재구성, 자유 레이아웃 편집기 및 합성 영상 내보내기를 제공하지 않습니다. 파서는 버전을 고정한 공식 commaai 스키마를 호환성 기준으로 사용하며, Route의 이벤트 개수와 타임스탬프가 모든 포크의 스키마와 호환됨을 입증하지는 않습니다. 카메라 동기화 및 ALT USB·네트워크를 통한 데이터 수집은 미검증 상태입니다.
