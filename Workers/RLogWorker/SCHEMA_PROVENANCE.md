# Worker schema provenance

The shipped worker bundles only MIT-licensed schemas from the official comma repositories. The data archive used for local validation is not a schema source for the shipped build.

| Resource | Upstream repository and path | Pinned revision | License |
|---|---|---|---|
| `resources/schema/log.capnp` | [`commaai/openpilot/openpilot/cereal/log.capnp`](https://github.com/commaai/openpilot/blob/a3cfccff8f954aedef231f200686c9dfa88dde6c/openpilot/cereal/log.capnp) | `a3cfccff8f954aedef231f200686c9dfa88dde6c` | MIT; SHA-256 `4de426bc6b2c27141793ac5bea3098cc2fb482e918d16d7c748ac9a7c195dbff` |
| `resources/schema/custom.capnp` | [`commaai/openpilot/openpilot/cereal/custom.capnp`](https://github.com/commaai/openpilot/blob/a3cfccff8f954aedef231f200686c9dfa88dde6c/openpilot/cereal/custom.capnp) | `a3cfccff8f954aedef231f200686c9dfa88dde6c` | MIT; SHA-256 `6b06a0d2d5ac6b902ca2f433c1663ed83ea4b41ba4c16cddfc7acd8a630be82d` |
| `resources/schema/deprecated.capnp` | [`commaai/openpilot/openpilot/cereal/deprecated.capnp`](https://github.com/commaai/openpilot/blob/a3cfccff8f954aedef231f200686c9dfa88dde6c/openpilot/cereal/deprecated.capnp) | `a3cfccff8f954aedef231f200686c9dfa88dde6c` | MIT; SHA-256 `b3aa5c13de40001ed7376cef858500fb003f7698f96131cd0db18d878fa1af0d` |
| `resources/schema/include/c++.capnp` | [`commaai/openpilot/openpilot/cereal/include/c++.capnp`](https://github.com/commaai/openpilot/blob/a3cfccff8f954aedef231f200686c9dfa88dde6c/openpilot/cereal/include/c++.capnp) | `a3cfccff8f954aedef231f200686c9dfa88dde6c` | MIT; SHA-256 `fb306076cd38c27af1aed20fac6395e9a46fbe5b5df6a248b5f1b6845a079c44` |
| `resources/schema/car.capnp` | [`commaai/opendbc/opendbc/car/car.capnp`](https://github.com/commaai/opendbc/blob/66b4002800e30b0ca28f91f73e7dd872da147c76/opendbc/car/car.capnp) | `66b4002800e30b0ca28f91f73e7dd872da147c76` | MIT; SHA-256 `ef3454f5add03a98f31b08c2c89473e28ddaf1bfd4d787f1c71cfbe4093abdac` |

`Event.logMonoTime` is an unsigned 64-bit nanosecond clock in the pinned `log.capnp`. The worker returns its original values and does not convert, interpolate, or synchronize them with camera clocks.

The schema is a versioned compatibility baseline, not a universal schema for every fork. Unknown union tags are counted under `unknown`; malformed frames or unavailable fields fail the worker and are not silently repaired. Later schema registry work can add user-selected or fork-specific schema packs with explicit provenance.
