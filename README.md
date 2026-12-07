# Comma Dash Cam

Native macOS workstation for collecting, managing, analyzing and visualizing comma device driving data, with deterministic export of user-composed video canvases.

The existing canonical repository is [`dltkddnr04/comma-dash-cam`](https://github.com/dltkddnr04/comma-dash-cam). Product development begins with M0 research and architecture validation; no product UI or backend implementation is claimed yet.

## M0 status

The M0 investigation and design documents are in [docs/m0](docs/m0/README.md). The repository was empty when inspected. Prior-art review and initial architecture are documented. Physical comma four ALT USB connection, transfer benchmarking and real-route log/video timestamp validation remain open because no comma device or route data was available in the Mac session.

## Product name

- Canonical name: `comma-dash-cam`
- macOS display name: `Comma Dash Cam`

## Product boundaries

- Swift and SwiftUI first; use AppKit, Metal or C/C++ only where validated.
- All data processing is local by default. Source files are immutable.
- Device access is read-only; do not install software on the device or modify openpilot/fork settings.
- Preview and video export share the same layout document and rendering semantics.
- Openpilot schemas, DBC definitions and approved general-purpose libraries may be used with provenance and license notices. Other applications' source code is not assembled or forked.
