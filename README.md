# naru studio

Native macOS workstation for collecting, managing, analyzing and visualizing comma device driving data, with deterministic export of user-composed video canvases.

The existing canonical repository is [`narupilot/studio`](https://github.com/narupilot/studio). Product-core implementation starts from a native Swift package and local Route Library; parser runtime and camera/timeline work proceed on separate tracks.

## Architecture and implementation status

The initial M0 research and current dependency decisions are in [docs/m0](docs/m0/README.md). Route 31/32 evidence from an existing local Codex work directory is summarized in [Route 31/32 validation](docs/route31-32-validation.md). The first Swift core slice now catalogs local folder and ZIP inputs, persists a Canonical Route Library, and defines a shared Route timeline/playhead contract. Product core work proceeds from local Route input while device acquisition remains an independent track in the [parallel development plan](docs/development-plan.md). Physical comma four ALT USB protocol and throughput remain unverified. Existing Route analysis does not validate camera decode or video-to-log sync.

The current installable slice provides local folder/ZIP inventory, a persistent Route catalog, bundled streaming RLOG/QLOG event summaries, and AVFoundation playback for supported local container files. It does not yet implement generic signal browsing, CAN/DBC decoding in the app, Route-synchronized telemetry playback, editable layouts, or video export. See [installation and current scope](docs/installing.md) for exact limits and build instructions.

## Product name

- Product name: `naru studio`
- Canonical repository name: `studio`
- Existing macOS display name: `Comma Dash Cam` (application branding migration pending)

## Product boundaries

- Swift and SwiftUI first; use AppKit, Metal or C/C++ only where validated.
- All data processing is local by default. Source files are immutable.
- Device access is read-only; do not install software on the device or modify openpilot/fork settings.
- Preview and video export share the same layout document and rendering semantics.
- Openpilot schemas, DBC definitions and approved general-purpose libraries may be used with provenance and license notices. Other applications' source code is not assembled or forked.
