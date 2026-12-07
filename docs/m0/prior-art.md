# 선행 프로젝트 조사

기준일 2026-12-08. 아래 내용은 공개 저장소 문서/README 및 라이선스 메타데이터를 바탕으로 한 기능 조사이며, 소스 전체 보안 감사나 성능 재현은 아니다. 각 프로젝트의 코드를 복사/조립하거나 포크하지 않는다.

## 비교

| 프로젝트 | 역할·기술·데이터/연결 | 강점 및 제약 | 라이선스 |
|---|---|---|---|
| [comma-sync](https://github.com/sourylime/comma-sync) | Go 공통 코어, macOS SwiftUI 및 Linux/Windows UI. SSH/SFTP로 Wi-Fi LAN에서 기기를 찾고 segment 파일을 받아 drive별 카메라 영상을 FFmpeg로 합성한다. 재연결과 완료 ledger를 설명한다. | 조사 대상 중 수집/일반 영상 export에 가장 가깝다. README는 comma 3X+sunnypilot에서 시험했다고 명시하고 openpilot/fork 표준 파일 경로를 기대한다. 공개 README에서 처리량 계측이나 ALT USB 지원은 확인되지 않는다. SSH 키 등록과 기기 Developer SSH 설정이 필요하다. 선택형 raw-file auto-delete는 원본 불변 원칙과 맞지 않아 본 제품에서 채택하지 않는다. 로그 범용 탐색/신호 분석/공통 timeline·WYSIWYG layout export는 핵심 범위가 아니다. | MIT |
| [homeconnect](https://github.com/bamonroe/homeconnect) | Rust 단일 서버(axum, Tokio, SQLite, 파일 blob), Cap'n Proto cereal/qlog parsing, SSH pull, Svelte/Vite 브라우저 UI, FFmpeg HEVC 변환. | qlog route 탐색, 영상/HUD, movable panes 및 보관 기능을 보여준다. 서버 설치/브라우저 기반이며 onboard 과정이 기기의 endpoint/SSH 설정을 바꾸므로 본 프로젝트의 로컬 네이티브·읽기 전용 정책과 다르다. 처리량 비교는 공개 문서에서 확인되지 않았다. | MIT (README의 attribution) |
| [OpenpilotToolkit](https://github.com/spektor56/OpenpilotToolkit) | Windows .NET desktop 및 Android 도구, SSH.NET. 네트워크 SSH로 파일 탐색·전송, 카메라 재생/원본 export, SSH wizard, remote control, fork install. | 기기 관리/영상 확인 UX 참조. macOS native가 아니며 원격 변경·설치까지 제공하므로 안전 경계가 다르다. 일반 schema-driven 분석 및 편집 캔버스는 범위 밖. | MIT |
| [comma-personal-backend](https://github.com/0x3k/comma-personal-backend) | Go (Echo, pgx/sqlc, PostgreSQL/PostGIS, Gorilla WebSocket, FFmpeg) backend와 TypeScript Next.js/React UI. comma API endpoint를 mirror하고 video/log/GPS/telemetry, qlog events, HLS playback을 수신한다. | route/장치 telemetry, WebSocket, overlay UI 등 넓은 데이터 표면. 하지만 API replacement/server ingest와 device config/write controls를 전제로 하며 device read-only/no change 요구를 충족하지 않는다. native Mac 워크스테이션이 아니고 보편 로그/engineering workflow도 제한적이다. | MIT |
| [openpilot Replay](https://github.com/commaai/openpilot/tree/master/openpilot/tools/replay) | openpilot 개발 도구. 로컬/원격 route의 logged message를 playback해 시스템 동작처럼 publish하고 UI/PlotJuggler와 연결. segment cache, 속도·시작 위치·카메라·HW decode 옵션 문서화. | 실제 로그/segment 처리와 replay를 참고할 수 있으나 개발용 openpilot 환경, 계정 원격 route 경로 및 openpilot UI를 포함한다. 라이브러리/범용 desktop 제품, layout composer, WYSIWYG offline export가 아니다. | 상위 openpilot: MIT |
| [Cabana](https://github.com/commaai/openpilot/tree/master/openpilot/tools/cabana) | 현재 openpilot 도구는 C++/Qt 기반 CAN viewer이며 local/remote/replay input, multiple camera, DBC, live CAN stream 옵션이 있다. 별도 저장소의 이전 [web Cabana](https://github.com/commaai/cabana)는 React/JavaScript이고 2023년부터 archive 상태다. | CAN/DBC route 및 live-stream workflow가 강한 참고점이다. 현재 도구는 openpilot 개발 환경에 속하고 live CAN에는 remote service setup이 필요하다. generic schema browser/analysis workstation은 아니다. | MIT (openpilot) / MIT (archived web repo) |
| [PlotJuggler](https://github.com/PlotJuggler/PlotJuggler) | C++/Qt 플러그인형 시계열 분석기. 다양한 파일/스트림 플러그인, multi-dataset, derived series, plot/XY, filters, FFT, layout/plugin 구조. | 일반 공학 plotting과 데이터 확장성에서 강한 선례. openpilot rlog/qlog는 직접 기본 입력으로 문서화돼 있지 않아 별도 import/adapter가 필요하고, camera sync/route library/자유 영상 composition/export는 없다. Desktop MPL-2.0; WebAssembly bundle의 제3자 결합 라이선스는 별도 검토 대상. | MPL-2.0 (desktop) |

## 데이터/기술 선례

공식 [openpilot logs 문서](https://docs.comma.ai/concepts/logs/)에서 Route는 1분 Segment로 나뉘며, `rlog.zst`는 serialized Cap'n Proto 메시지의 zstd stream, `qlog.zst`는 decimated rlog subset, road/wide/driver 원본 카메라는 HEVC, qcamera는 저해상도 H.264임을 확인했다. 공식 [cereal README](https://github.com/commaai/openpilot/blob/master/cereal/README.md)는 `Event`와 `logMonoTime`, `valid`, union 형태 및 schema 진화 원칙을 설명한다. [opendbc](https://github.com/commaai/opendbc)는 공개 DBC와 CAN parsing 라이브러리의 기준점이다.

## 제품 적합성 판단

기존 앱이 요구사항을 충족하므로 신규 개발을 중단해야 한다는 증거는 없다. `comma-sync`의 공개 기능 설명은 M1의 네트워크 기반 route 영상 다운로드 일부를 제공하지만 USB ALT의 지원 여부, schema-driven 로그 탐색, multi-route engineering analysis, 사용자 콘텐츠 캔버스 및 결정론적 WYSIWYG export를 제공한다고 확인할 수 없다. 분리된 도구를 조립하면 공통 timeline과 캔버스/출력 의미론을 중복 구현해야 한다. 따라서 통합 제품의 신규 개발은 타당하되, 수집 일부는 기능 중복을 인지하고 실기기 검증으로 차별성을 확정한다.

성능 비교에 쓸 수 있는 출처 기반 실측 수치는 확인하지 못했다. README에 표현된 빠른 로딩/재연결/하드웨어 디코딩 등은 각 프로젝트의 자체 설명이며, 이 Mac과 comma four에서 재현된 측정값이 아니다. 실제 throughput·latency·memory 비교는 모두 미실측으로 기록한다.

## 출처

- [comma-sync README 및 라이선스](https://github.com/sourylime/comma-sync)
- [homeconnect README 및 MIT attribution](https://github.com/bamonroe/homeconnect)
- [OpenpilotToolkit README 및 라이선스](https://github.com/spektor56/OpenpilotToolkit)
- [comma-personal-backend README 및 MIT license](https://github.com/0x3k/comma-personal-backend)
- [현재 openpilot Cabana](https://github.com/commaai/openpilot/tree/master/openpilot/tools/cabana), [보관된 web Cabana](https://github.com/commaai/cabana)
- [Replay README](https://github.com/commaai/openpilot/blob/master/openpilot/tools/replay/README.md), [openpilot LICENSE](https://github.com/commaai/openpilot/blob/master/LICENSE)
- [Cabana README](https://github.com/commaai/cabana)
- [PlotJuggler README 및 LICENSE](https://github.com/PlotJuggler/PlotJuggler)
- [openpilot logging](https://docs.comma.ai/concepts/logs/), [cereal](https://github.com/commaai/openpilot/tree/master/cereal), [opendbc](https://github.com/commaai/opendbc)
