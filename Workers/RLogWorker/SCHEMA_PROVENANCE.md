# 워커 스키마 출처

배포되는 워커에는 공식 comma 저장소의 MIT 라이선스 스키마만 포함됩니다. 로컬 검증에 사용한 데이터 아카이브는 배포 빌드의 스키마 출처가 아닙니다.

| 리소스 | 업스트림 저장소 및 경로 | 고정 리비전 | 라이선스 |
|---|---|---|---|
| `resources/schema/log.capnp` | [`commaai/openpilot/openpilot/cereal/log.capnp`](https://github.com/commaai/openpilot/blob/a3cfccff8f954aedef231f200686c9dfa88dde6c/openpilot/cereal/log.capnp) | `a3cfccff8f954aedef231f200686c9dfa88dde6c` | MIT; SHA-256 `4de426bc6b2c27141793ac5bea3098cc2fb482e918d16d7c748ac9a7c195dbff` |
| `resources/schema/custom.capnp` | [`commaai/openpilot/openpilot/cereal/custom.capnp`](https://github.com/commaai/openpilot/blob/a3cfccff8f954aedef231f200686c9dfa88dde6c/openpilot/cereal/custom.capnp) | `a3cfccff8f954aedef231f200686c9dfa88dde6c` | MIT; SHA-256 `6b06a0d2d5ac6b902ca2f433c1663ed83ea4b41ba4c16cddfc7acd8a630be82d` |
| `resources/schema/deprecated.capnp` | [`commaai/openpilot/openpilot/cereal/deprecated.capnp`](https://github.com/commaai/openpilot/blob/a3cfccff8f954aedef231f200686c9dfa88dde6c/openpilot/cereal/deprecated.capnp) | `a3cfccff8f954aedef231f200686c9dfa88dde6c` | MIT; SHA-256 `b3aa5c13de40001ed7376cef858500fb003f7698f96131cd0db18d878fa1af0d` |
| `resources/schema/include/c++.capnp` | [`commaai/openpilot/openpilot/cereal/include/c++.capnp`](https://github.com/commaai/openpilot/blob/a3cfccff8f954aedef231f200686c9dfa88dde6c/openpilot/cereal/include/c++.capnp) | `a3cfccff8f954aedef231f200686c9dfa88dde6c` | MIT; SHA-256 `fb306076cd38c27af1aed20fac6395e9a46fbe5b5df6a248b5f1b6845a079c44` |
| `resources/schema/car.capnp` | [`commaai/opendbc/opendbc/car/car.capnp`](https://github.com/commaai/opendbc/blob/66b4002800e30b0ca28f91f73e7dd872da147c76/opendbc/car/car.capnp) | `66b4002800e30b0ca28f91f73e7dd872da147c76` | MIT; SHA-256 `ef3454f5add03a98f31b08c2c89473e28ddaf1bfd4d787f1c71cfbe4093abdac` |

`Event.logMonoTime`은 고정된 `log.capnp`의 부호 없는 64비트 나노초 시계입니다. 워커는 원래 값을 반환하며 이를 변환·보간하거나 카메라 시계와 동기화하지 않습니다.

이 스키마는 버전이 지정된 호환성 기준선이며 모든 포크를 위한 범용 스키마가 아닙니다. 알 수 없는 유니언 태그는 `unknown`으로 집계합니다. 잘못된 프레임이나 사용할 수 없는 필드가 있으면 워커는 실패하며 이를 조용히 복구하지 않습니다. 향후 스키마 레지스트리에서 사용자가 선택하거나 특정 포크에 맞는 스키마 팩을 명시적인 출처와 함께 추가할 수 있습니다.
