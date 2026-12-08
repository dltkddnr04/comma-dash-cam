# RLOG 워커

`comma-rlog-worker`는 앱이 자식 프로세스로 실행하는 독립 macOS arm64 명령줄 워커입니다. Python, pycapnp, zstandard 및 버전이 고정된 공식 Cereal 스키마가 포함되어 있어 사용자가 Python, Homebrew 또는 기기 측 구성요소를 설치할 필요는 없습니다.

## 빌드

빌드 머신에는 Python 3.12와 정확히 고정된 휠 패키지를 설치할 수 있는 네트워크 접근이 필요합니다. 이 요구사항은 앱 사용자에게 적용되지 않습니다.

```sh
Workers/RLogWorker/build_worker.sh
```

산출물은 `.build/rlog-worker/comma-rlog-worker`입니다. 앱 번들러는 이 단일 실행 파일을 `Comma Dash Cam.app/Contents/Helpers/comma-rlog-worker`로 복사합니다.

## 프로세스 호출

워커는 로컬 zstd 로그 파일 하나 또는 ZIP 내부 zstd 항목 하나를 받습니다. 아카이브 항목을 디스크에 추출하거나 원본에 쓰지 않습니다. 원본 경로 및 텔레메트리 값은 출력에 기록하지 않습니다.

```sh
comma-rlog-worker --input /path/to/rlog.zst
comma-rlog-worker --archive /path/to/routes.zip --member route/segment/rlog.zst
```

성공 시 표준 출력에는 Swift 클라이언트의 요약 계약과 일치하는 JSON 객체 하나만 포함됩니다.

```json
{
  "schemaCommit": "a3cfccff8f954aedef231f200686c9dfa88dde6c",
  "clockField": "Event.logMonoTime",
  "clockUnit": "nanoseconds",
  "eventCount": 0,
  "timestampCount": 0,
  "timestampRange": {"min": null, "max": null},
  "services": [{"name": "carState", "count": 0, "timestampSamples": []}]
}
```

`timestampSamples`에는 서비스마다 처음 최대 8개의 변경되지 않은 `Event.logMonoTime` 값이 포함됩니다. 이 초기 구현에서는 필드 및 센서 값을 내보내지 않습니다. 포크별 `customReserved*` 변형은 `unknown`으로 보고합니다. 공식 기본 스키마가 이에 범용적인 의미를 부여하지 않기 때문입니다. `--progress`를 지정하면 워커는 실제 이벤트 개수의 중간 진행 상태를 표준 오류에 기록합니다. 오류는 표준 오류로 출력하고 0이 아닌 종료 코드를 사용하며 부분적인 성공 요약은 출력하지 않습니다.

압축 해제기는 한 번에 1 MiB를 읽습니다. 각 Cap'n Proto 프레임은 최대 128 MiB 및 512개 세그먼트로 제한됩니다. 입력은 순차적으로 읽으며 요약은 서비스별 카운터와 최대 8개의 타임스탬프 샘플만 유지합니다.

정확한 출처 및 라이선스는 `SCHEMA_PROVENANCE.md`, `requirements-lock.txt`, `THIRD_PARTY_NOTICES.md`를 참고하세요.
