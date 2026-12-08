# 기술 스택 및 의존성 선정 근거

M0의 스택은 제품 제약에서 나온 초기 선택이다. 구현 spike와 실제 데이터 분석을 거쳐 바뀔 수 있다. UI를 WebView/Electron에 얹거나 별도 서버를 요구하지 않는다.

## 제안

| 관심사 | 초기 선택 | 근거 / 확인 사항 |
|---|---|---|
| 앱/UI | Swift, SwiftUI; 창/패널 상호작용은 AppKit 병행 | macOS native 접근성/파일 picker/security-scoped bookmarks, command/keyboard 및 네이티브 배포. 자유 canvas 편집/고해상도 export 미리보기 통합을 M4에서 검증. |
| 동시성 | Swift Concurrency, `AsyncSequence`, bounded task groups | 취소 가능한 local import/index/decode/export job. UI와 작업 상태 분리. |
| 저장소 | SQLite 메타데이터/catalog + 별도 immutable source files + 재생성 가능한 cache | 대용량 원본을 DB blob에 넣지 않고, 파일 무결성과 metadata transaction을 분리. 대규모 series index format은 실데이터로 benchmark 전 확정 금지. |
| SSH/network | macOS OpenSSH system client/API를 최소 래핑하는 방법 우선 비교. Bonjour/mDNS는 Network.framework/Bonjour 검토 | `known_hosts`, 기존 key 및 agent를 존중하고 host-key verification을 유지. 외부 SSH 클라이언트가 이미 설치됐다고 가정하지 않도록 배포·라이선스·경로 검증. |
| USB ADB | 첫 실험은 Android platform-tools host `adb`와 표준 protocol baseline | 현재 개발 Mac에는 없음. 사용자 배포에 시스템 설치를 요구하지 않도록 bundled CLI 또는 native library 가능성, 라이선스/코드서명/장치 안정성을 검토. 실제 interface가 확인된 후 선택. |
| 압축 | Product runtime selection pending: `pycapnp` path's validated `zstandard` 0.26.0 vs C zstd/Apple-supported formats | Existing analysis directly streamed Zstandard with 1 MiB reads. Benchmark memory/throughput/corruption handling before shipping. BZip2 remains a format requirement; current Route archive does not verify that input. |
| cereal/Cap'n Proto | Two implementation candidates: bundled `pycapnp` 2.2.4 worker vs official C++ dynamic API behind narrow C ABI | Existing parser successfully read Route 31/32 using pycapnp and pinned ZoomPilot schema. C++ API officially supports runtime schema reflection, but no first-class official Swift generator is assumed. Compare both using the actual Route ZIP, schema and golden extraction outputs before settling the shipped runtime. |
| Numerical analysis | NumPy/SciPy bundled worker vs Swift `Accelerate`/vDSP plus independently implemented operators | Existing analyses have known outputs for nearest-time alignment, Welch PSD/H1/coherence and model fits. Apple vDSP provides FFT primitives, but that does not establish parity for all SciPy filters/statistics/coherence or irregular sampling policies. |
| DBC | Official opendbc DBC definitions; decoder candidate `opendbc` itself or established general DBC library | Existing CANFD decoder is custom and explicitly treats DBC outputs as interpretation, not physical truth. Compare product results against exact CAN frames and decoder outputs; do not make prior custom code the general-DBC acceptance oracle. |
| 그래픽 | SwiftUI/AppKit preview + 공통 scene model. Metal은 측정 후 필요한 renderer 경로에서만 사용 | 기존 Route analysis에는 camera files/frames가 없어 visual GPU performance 또는 video-timeline synchronization 근거가 없다. UI와 scene semantics 공유는 유지한다. |
| 비디오 입력/출력 | AVFoundation + VideoToolbox decode/encode candidate | Apple documents direct hardware sessions and a queryable hardware-use property; API availability is not actual codec/hardware proof. Decode `.hevc`/`.ts` route files and verify PTS/hardware path on the target Mac. Offline writer remains the chosen output direction. |
| 압축/범용 파일 | macOS framework 우선, 필요한 개별 native dependency만 | 설치 복잡성과 서명/공증 부담 최소화. 기능별 dependency inventory와 licenses/notice 제공. |

## 결정 유보 항목

1. **Parser/numerics runtime:** bundled Python worker (pycapnp/zstandard/NumPy/SciPy) vs C++ Cap'n Proto/zstd + Swift/Accelerate. Compare exact route fixture outputs, start-up, throughput, CPU/RSS, package size, Xcode build complexity, arm64 signing/notarization. Keep data and transport local.
2. Python runtime packaging: embedded/bundled Python plus extension modules' dynamic libraries and nested code signing; test a minimal signed/notarized app bundle before choosing. Never require user-installed Python/Homebrew.
3. SwiftPM/CMake/Xcode hybrid structure if native C++ path wins. The current work begins with a Swift package for domain/library APIs; CMake is not selected yet.
4. Cap'n Proto runtime reflection versus pinned/generated schema support: unknown fields, fork schemas, corrupt message limits and dynamic schema loading.
5. DBC runtime: opendbc Python/native API or another established parser, against CAN FD and DBC edge cases.
6. Persistent series cache / columnar layout and query API. Source RLOG remains immutable.
7. Camera `.hevc`/`.ts` decode, PTS/keyframe/index and audio mapping; VideoToolbox API availability is not measured hardware use.
8. SwiftUI/Core Animation/Metal scene path and offline encoder parity.
9. Recheck dependency versions, licenses and macOS binary packaging when making the final runtime choice.

## 현재 dependency policy

Use the exact user-owned Route archive and existing reports as local golden evidence. Do not copy route data into this public repository. The existing `pycapnp`/`zstandard`/NumPy/SciPy environment is a validated research toolchain, not yet the shipped application runtime. Do not make a C++-only or Python-only commitment until the comparative local vertical slice is inspectable. This decision does not gate the Swift Route Library and native UI work.

### Comparative spike exit evidence

- Same Route ZIP members, schema commit and selected event/field/time outputs for each candidate.
- Streaming behavior for multi-gigabyte uncompressed message volumes without whole-file buffering.
- Match existing output tallies and selected field values; preserve source clock integer values, unknown union behavior and segment coverage.
- Throughput, startup, peak RSS/CPU, app bundle size and clean install on arm64 Mac.
- If Python is included, launch a minimal signed app bundle with all native extension libraries bundled and no external Python/Homebrew. Record notarization results.
- If native C++ is included, package capnp/kj/zstd as signed arm64 libraries and prove dynamic schema/unknown-field behavior on the same routes.

No numeric crossover threshold is invented before this measurement. Prefer fewer production runtimes only after parity and packaging evidence are comparable.

## Upstream API evidence

- [Cap'n Proto C++ dynamic reflection](https://capnproto.org/cxx#dynamic-reflection) supports runtime schema inspection; [installation](https://capnproto.org/install) documents macOS/C++ and MIT license.
- [Apple VideoToolbox](https://developer.apple.com/documentation/videotoolbox) exposes hardware codec sessions; Apple provides an observable hardware decode property and optional require-hardware setting. This is API capability, not proof the selected route codec uses hardware on this Mac.
- [Apple Accelerate `vDSP.FFT`](https://developer.apple.com/documentation/accelerate/vdsp/fft) provides FFT operations. It does not replace or validate the broader SciPy operator set by itself.
- [Apple binary frameworks in Swift packages](https://developer.apple.com/documentation/xcode/distributing-binary-frameworks-as-swift-packages) describes XCFramework packaging and its Apple-platform scope; binary dependencies add signing and release work.

## 라이선스 및 배포 기준

- 구현 코드는 본 프로젝트가 신규 작성한다. 기존 프로젝트 소스코드를 가져오거나 fork하지 않는다.
- 공식 Cap'n Proto schema, DBC definitions, 범용 라이브러리는 별도 승인된 입력이다. 사용 버전, 원본 URL, commit/hash, license, notices, local modifications 여부를 기록한다.
- dependencies는 SPDX/license inventory와 고지문을 만든다. MPL/GPL/Qt/FFmpeg 구성은 선택한 binary linkage/config에 맞춰 개별 검토하며, 기능 편의를 위해 라이선스 전제 없이 묶지 않는다.
- OS 내장 framework는 OS 버전 최소 요건과 entitlements/API availability를 명시한다. 서명/공증 이전에 notarization dry-run을 수행한다.
