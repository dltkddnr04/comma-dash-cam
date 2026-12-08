# macOS Workbench

The window owns the selected Route and the active workspace. Library, Viewer and Analysis use the same Route catalog. A workspace switch keeps the workspace view mounted so file selection, editing context and analysis results can survive the switch. A Route change clears dependent file selection. The inspector uses the native resizable macOS inspector and stores its visibility in user preferences.

| Workspace | Connected input | Current workflow |
|---|---|---|
| Library | Canonical Route Library | Import a folder or ZIP, browse and select a Route, inspect known local metadata and scanned log span, open it in Viewer |
| Viewer | Local camera file and layout document | Preview supported local camera assets, edit normalized panel geometry with Undo/Redo, and exchange layout JSON |
| Analysis | Selected Route or Segment log and bundled parser | Read RLOG/QLOG event summaries, inspect camera timing and plot valid GPS fixes offline |

The player UI remains AppKit-based. On the checked SSD Segment, packet PTS could be paired with log frame EOF timestamps, while AVFoundation exposed a different local timebase. Display local media time as local media time until the player samples can be mapped to the Canonical Timeline. Route-relative playhead, timeline viewport, analysis range and export range are distinct state.

The layout document owns canvas dimensions, object geometry, panel identity and layer order. The workbench owns selection and editing state. When export is connected, the renderer must consume a frozen layout and source snapshot, using the same coordinates and scene semantics as the preview. Window controls and canvas editing handles do not belong to that scene.

Viewer resolves the layout through a validated scene snapshot. It maps normalized rectangles into a top-left canvas coordinate system and draws visible objects in layer order. Zoom changes the preview viewport. The canvas dimensions and saved panel geometry stay in the document. Layer visibility and geometry locks are optional fields so existing layout files still open.

The offline video engine takes a frozen scene, one camera file, a source-media time range and a destination. Camera aspect fitting and text rendering share geometry and text rasterization with the Viewer. The engine uses the source presentation cadence and writes a silent H.264 or HEVC MOV with an optional target bitrate. An engine check with the shared rasterizer rendered a two-second SSD qcamera interval with a text overlay at 640 × 360 and produced 41 frames. Repeating the export to the same path was rejected. A separate HEVC run requested 4 Mb/s and produced a 640 × 360, two-second, 41-frame HEVC stream. This check did not cover multi-camera output, audio, or a frame-by-frame preview comparison.

The log worker can stream valid GPS fixes from both supported GPS services. Each fix retains its event monotonic time and source-provided UTC value. The Workbench must keep positions as local data and show coverage gaps explicitly. An SSD Segment produced 394 valid fixes and another sampled Segment produced zero.

The Analysis Route Timeline tab scans the selected Route's logs on demand. It retains per-segment source bounds and reports gaps and overlaps separately. Three sequential SSD segments mapped with three overlapping range pairs and no gaps in the measured union. This is event-log coverage; player-relative time continues to appear below the Viewer canvas.

Analysis can plot a selected numeric or Boolean schema field from one Segment log. The worker validates the dotted path against the bundled schema and returns raw timestamps, validity and scalar values. In an existing SunnyPilot Route, `carState.vEgo` returned 6,001 valid samples. The same local camera source produced exactly 60 frames for a two-second 30 fps export. Fixed cadence holds a preceding frame for up to half a second and renders a black camera panel beyond that limit. Source timing remains the default.

Dragging across a scalar plot selects the nearest recorded endpoints and summarizes finite, valid samples inside the inclusive raw-time interval. Mean, RMS and sample standard deviation weight each observed sample equally. Viewer Content Focus temporarily hides the sidebar and inspector without replacing the current layout or player.

Signal CSV export snapshots the selected raw-time interval or the entire loaded series. Each row includes the signal path, source member, raw monotonic timestamp, event validity and value. Invalid values remain empty and Boolean values stay Boolean text. Integer text is preserved separately from the chart's floating-point values. A standard CSV reader verified an inclusive interval containing 1,501 real samples.

The Camera Timing tab reads original 90 kHz PES timestamps from a local qcamera MPEG-TS file and compares them with the selected log's encoder EOF timestamps. Matching uses the 33-bit transport clock and requires a unique packet and frame identity. A second on-demand check decodes the complete video and requires a one-to-one presentation clock match before creating frame anchors. One locally copied SunnyPilot Segment yielded 1,200 anchors at media times 0–59.956 seconds with a combined maximum residual of about 6.43 microseconds. In Viewer, Verify builds this mapping for the selected qcamera and its Segment log. The read-only clock row follows the active player's media time to the latest verified frame and shows its frame ID and raw `Event.logMonoTime`. If a complete Route Timeline scan is available, it also shows that log event's Route-relative time. The mapping is available only within the measured frame span and valid timing coverage. Viewer seeking and synchronization across other camera streams are not yet driven by this mapping.

## Verification targets

An app bundle smoke check on macOS 27.2.1 opened an imported SSD Route in Library, added its qcamera asset to Viewer, and started playback. Analysis retained the selected Route and parsed 105,469 events from the selected Segment. Returning to Viewer showed the same camera panel, paused at the retained media position of about three seconds.

- Switch between all three workspaces with a real Route selected and confirm the selected Route, media position and analysis selection survive.
- Resize the window and inspector in both appearances. Verify native playback on the SSD and open a Route with a missing or unsupported asset.
- Save and reload a layout, apply it to a different Route, and verify unavailable bindings.
- Validate multi-camera synchronization, GPS, camera overlays, advanced analysis and export as their providers are connected. Packet correspondence alone does not establish synchronized playback.
