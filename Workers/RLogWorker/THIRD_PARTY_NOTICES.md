# RLOG worker third-party notices

## Runtime dependencies

| Package | Version | License | Use |
|---|---:|---|---|
| pycapnp | 2.1.0 | BSD-2-Clause | Cap'n Proto dynamic message decoding. This version follows the current openpilot pin; 2.2.x has a reported long-running cyclic-reference leak. |
| zstandard | 0.26.0 | BSD-3-Clause | Streaming Zstandard decompression. |
| PyInstaller | 6.22.3 | GPL-2.0-or-later with the PyInstaller bootloader exception | Build-time standalone arm64 worker packaging. |
| altgraph | 0.17.5 | MIT | PyInstaller build dependency. |
| Jinja2 | 3.1.6 | BSD-3-Clause | pycapnp dependency. |
| macholib | 1.16.4 | MIT | PyInstaller build dependency. |
| MarkupSafe | 3.0.4 | BSD-3-Clause | Jinja2 dependency. |
| packaging | 26.4 | Apache-2.0 OR BSD-2-Clause | PyInstaller build dependency. |
| pyinstaller-hooks-contrib | 2026.10 | Apache-2.0 / GPL-2.0 | PyInstaller build hooks. |
| pip | 26.2.2 | MIT | Build environment only; not included in the worker runtime. |
| setuptools | 84.2.1 | MIT | PyInstaller build dependency. |

The exact package versions are locked in `requirements-lock.txt`; direct dependency intent is in `requirements-build.txt`. Dependency license texts are distributed in `resources/licenses`, and the bundled Cereal schemas retain the MIT notices in the `openpilot-MIT.txt` and `opendbc-MIT.txt` files.

PyInstaller's bootloader exception permits using its bootloader to build and distribute non-free programs; see the full license in the PyInstaller source distribution. pycapnp and zstandard license texts are available in their respective source distributions and upstream repositories.
