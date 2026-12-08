# USB 및 네트워크 전송 아키텍처와 실험 계획

## 현재 관찰

이번 Mac 세션에서 USB tree에 comma device가 나타나지 않았고 `adb` 실행 파일도 설치되어 있지 않았다. 이는 기기/프로토콜의 미지원 증거가 아니다. comma four ALT 포트의 공개 사양 및 현재 기기의 USB descriptor/서비스는 실기기와 해당 소프트웨어 소스 확인 전까지 확정하지 않는다. 이 때문에 USB/ADB/SSH transfer throughput과 Jetlink 충돌 여부는 **미측정**이다.

## 후보 전송 방식

| 후보 | host 요구사항/장점 | 열어야 할 질문 |
|---|---|---|
| USB ADB (shell/stat/list + `adb pull`) | 표준 host platform-tools, USB enum 및 RSA 승인, file read를 직접 지원할 수 있다. 경로와 기기 명령을 통제하기 쉽다. | ALT에서 Android Debug Bridge interface가 실제 노출되는가? AGNOS daemon/auth 상태, shell 권한, `pull`의 이어받기 의미, device CPU/FS 병목? |
| ADB Sync Protocol (`adb pull`) | 대용량 파일 복사에 맞는 sync packet protocol; ADB transport/auth 재사용 가능. | 구현/바이너리 선택, 원격 크기·mtime 및 부분 파일 확인, 안정적 offset resume 가능 여부. 자체 protocol 구현은 1차에서 피하고 platform-tools baseline과 비교한다. |
| ADB `forward` + SSH | 기존 USB ADB 인증 뒤 SSH stream을 Mac localhost 포트로 터널링할 수 있다. SSH 기능(경로, key, known_hosts)을 재사용 가능. | 기기에 sshd가 이미 활성/키가 허용되는가? 인증/setup, Jetlink 및 기기 서비스 포트와 충돌하는가? ADB USB와 추가 encrypt/process overhead는 얼마인가? |
| USB networking + SSH/SFTP | 기기가 CDC/RNDIS/ECM/NCM 계열 USB network interface를 제공할 경우 기존 SSH/SFTP를 그대로 사용할 수 있다. | ALT에서 USB network gadget/device mode 지원 여부와 macOS NIC 표시, 기존 SSHd 및 route/storage path, Jetlink이 같은 링크를 사용하는지? |
| Wi-Fi/Ethernet SSH/SFTP | 네트워크 보조 path, 기존 macOS OpenSSH/known_hosts/keys 활용, 구현·운영 친숙도. | comma SSH enablement/authorized key 방식, mDNS 지원 여부, SSH에서 권한과 files/path. Signal strength와 network variation 영향. |

USB는 우선 탐지/선택 경로이지만, ADB와 SSH 중 결정은 실측 후 ADR로 갱신한다. 사용자 명시 동의 없이 SSH를 강제하지 않고, 기존 서비스/프로세스를 종료하거나 설정을 바꾸지 않는다.

## 공통 인터페이스 및 작업 모델

`DeviceTransport`는 `discover()`, `connect(profile)`, `readIdentity()`, `capabilities()`, `list(path)`, `stat(path)`, `read(path, offset, length)`, `storageInfo()`, `close()`의 읽기 연산만 노출한다. 상위 계층에는 protocol-specific session보다 `DeviceSession` capability/identity와 `RemoteFile` metadata만 넘긴다.

Transfer Manager는 공통 task ledger를 사용한다. 파일별 remote identity metadata/size, local temp path, completed ranges, final hash, retries, timestamps를 기록한다. 임시 `.partial`로 저장하고 complete status를 확인한 뒤 가능하면 remote pre/post stat과 local byte count/checksum을 비교하며, 검증 후 원자적으로 파일을 확정한다. remote checksum 명령은 기기 CPU 비용과 읽기 전용 규칙을 검증 후 선택한다. 파일 변경 중에는 전송을 정상 완료 처리하지 않는다. 실제 중단 resume 지원을 protocol별 실기기 시험 전제로 둔다; 보장할 수 없으면 안전한 재전송으로 fallback한다.

세그먼트가 아직 기록 중이면 목록에 `recording/in-progress`로 표시하고 안정화 조건(크기/mtime 관측, 로그/인덱스 metadata 등)을 근거와 함께 정한 뒤 다운로드한다. 완료 여부가 불분명하면 파일을 재검증/재시도 상태로 유지한다. 동시 작업 수는 benchmark의 데이터 저장장치/CPU 병목 결과로 정하며 초기에는 보수적 단일 스트림 baseline을 쓴다.

## 측정 절차

### 안전 전제

- comma four를 ALT 포트로 host Mac에 직접 연결; 데이터 기능이 확인된 케이블 사용. 기기 세션의 차량 운행/열·전원 영향을 기록한다.
- 사용자 동의 없이 Jetlink이나 연결 서비스 변경·종료를 하지 않는다. 경쟁 연결 중이면 현재 상태를 기록하고, 충돌 시험은 사용자가 그 기능을 정지한 별도 승인된 실험 창에서만 수행한다.
- read-only commands/files only. 속도 시험은 원격 파일 읽기만 한다. 임시 생성 파일은 Mac에만 둔다.
- 한 device/session identity를 기록하고 필요 시 민감값을 보고서에서 마스킹한다.

### 비교 행렬

각 경로(ADB pull, ADB forwarded SSH/SFTP, USB network SSH/SFTP, Wi-Fi SSH/SFTP)를 동일 Route와 파일로 측정한다. 각기: 단일 큰 HEVC, `rlog.zst`, 작은 파일 다수, mixed route; 1, 2, 4, 8 parallel trial; cold/warm cache 여부. 각 방법을 여러 차례 수행하고 median/p95, variance, failure/retry를 적는다. 아직 route fixture가 없으므로 실제 자료를 확보하고 SHA-256 확인 가능한 read-only copy를 사용한다.

### 분해 측정

1. USB tree의 vendor/product/interface/class, negotiated speed/link information, macOS network interface 및 ADB device state를 수집한다.
2. 파일 크기·파일 개수·원격 storage medium을 기록한다.
3. 각 전송 처리량과 CPU(user/system)/메모리/context, device temperature/power state(조회 가능 시), disconnect/retry를 기록한다.
4. 동일 파일을 Mac 로컬 디스크로 복사해 Mac write baseline 측정, 기기에서 접근 가능한 범위의 sequential read baseline 측정, 네트워크 링크 baseline 측정. USB link theoretical rate는 실제 파일 성능으로 간주하지 않는다.
5. 처리량, device read, host protocol overhead, Mac write를 비교해 병목을 근사한다. 동시성 증가가 효율을 개선하는지 아니면 기기 부하/불안정을 늘리는지 기록한다.
6. 중단 위치별로 transfer 재개/재시작과 최종 hash를 검증한다. 원격 파일 변경을 관찰할 수 있는 경우 중 변경 감지 테스트를 한다.

## 검증 관문

전송 adapter의 실기기 지원 완료를 표시하기 전 다음을 실제 comma four에서 충족해야 한다. 이 관문은 로컬 Library/Parser/UI 구현의 선행 조건이 아니다.

- ALT 포트가 어떤 USB interface/device mode를 실제로 제시하는지 문서화한다.
- 연결/분리와 복수 대상 구분, 기기 모델/권한/authentication 안내가 확인된다.
- 각 지원 후보의 1GB급 단일 파일과 small-file batch, CPU/read/write 병목 baseline, disconnect/resume/hash 결과를 얻는다.
- Jetlink 등 기존 service 간섭 상태를 조사한다. 시험 과정에서 서비스 설정/정지가 필요하면 명시 동의를 별도로 받고, 본 기본 설계는 side effects를 만들지 않는다.
- 가장 안전하고 실효성 있는 USB transport를 선택하거나, USB host 접근이 불가함을 증거와 함께 기록한다. 네트워크 SSH가 대체가 되면 사용자 선택으로 둔다.

이번 세션에서는 기기 접근이 불가능해 위 관문은 대기 상태다.
