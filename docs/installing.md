# Installing and launching the MVP

The repository builds a native SwiftUI macOS app and a standalone RLOG/QLOG parser. From a macOS checkout with Xcode command-line tools, Python 3.12, and network access to the pinned PyPI packages:

```sh
scripts/package-app.sh
```

The script builds the standalone parser worker into `.build/rlog-worker`, builds the release executable, places the worker in `Contents/Helpers`, copies schema/dependency notices into `Contents/Resources/ThirdPartyNotices`, assembles `dist/Comma Dash Cam.app`, signs it locally with an ad-hoc signature, verifies the bundle, and creates `dist/Comma Dash Cam.dmg`. The package build fetches pinned Python dependencies, but the installed app carries its worker and schema files; users do not need to install Python, Homebrew, or Cap’n Proto. Open the disk image and drag the app to Applications, or launch the bundle directly:

```sh
open "dist/Comma Dash Cam.app"
```

The script never writes to `/Applications`. `scripts/package-app.sh --no-dmg` creates only the app bundle. Set `APP_VERSION=1.2.3` to override the bundle version.

The default ad-hoc signature is for local development and is not a Developer ID signature. It does not establish Gatekeeper trust for distribution to other Macs. A release intended for general distribution needs a Developer ID Application identity, hardened runtime, notarization, and stapling. To sign with an available Developer ID identity, set `SIGN_IDENTITY` to its exact keychain identity name when packaging; notarization remains a separate release step.

The bundle currently has no App Sandbox entitlement. This lets the MVP read user-selected local folders and archives without requiring persisted security-scoped bookmarks. The app stores its catalog under `~/Library/Application Support/comma-dash-cam/Library`; imported originals remain external references unless the user selects Copy. ZIP import catalogs archive metadata and the log worker streams a selected ZIP member without extracting it. The worker reports event/service counts and original `Event.logMonoTime` samples; signal-field browsing and camera/log synchronization remain out of scope for this slice.

## Current MVP scope

On macOS 27.2.1, crash reports showed an abort in the SwiftUI AVKit overlay when opening a camera preview. The camera preview now embeds AppKit's AVPlayerView directly.

The app opens the local catalog and imports folders or ZIP archives. It displays the discovered Route, Segment, file inventory, grouping confidence, and import warnings. For local folder assets only, it offers AVFoundation playback for `.ts`, `.mp4`, `.m4v`, or `.mov` files when macOS reports the asset as playable. An AVFoundation reader decoded 60 frames from a real external-SSD `qcamera.ts`; the SwiftUI VideoPlayer controls and Route synchronization have not yet been verified. ZIP members and raw `.hevc` streams are not played.

The app does not yet provide a generic schema field browser, decode CAN/DBC signals, synchronize video with telemetry, reconstruct stock openpilot panels, provide the free layout editor, or export a composed video. The parser uses the pinned official commaai schemas as a compatibility baseline; route counts and timestamps are not proof of universal fork-schema compatibility. Camera synchronization and ALT USB/network acquisition remain unverified.
