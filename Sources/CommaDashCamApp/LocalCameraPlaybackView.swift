import AppKit
import AVKit
import CommaDashCamCore
import SwiftUI

/// Inline playback for an imported local media file. Its clock is the media
/// asset's presentation time and is deliberately not presented as Route time.
struct LocalRouteMediaSurface: View {
  let file: FileObservation?
  let libraryRoot: URL?
  let isActive: Bool

  @ObservedObject var playback: CameraPlaybackState
  @State private var retryCount = 0

  private struct LoadRequest: Equatable {
    let url: URL?
    let retry: Int
  }

  private var fileURL: URL? {
    guard let file, file.archiveMemberPath == nil else { return nil }
    if let relativePath = file.libraryRelativePath {
      guard let libraryRoot else { return nil }
      return libraryRoot.appendingPathComponent(relativePath)
    }
    return file.sourceURL
  }

  private var isArchiveMember: Bool { file?.archiveMemberPath != nil }
  private var isRawHEVC: Bool {
    guard let file else { return false }
    return ["hevc", "h265"].contains(URL(fileURLWithPath: file.filename).pathExtension.lowercased())
  }

  var body: some View {
    Group {
      if file == nil {
        ContentUnavailableView(
          "No Camera Selected",
          systemImage: "video",
          description: Text("Choose an imported camera file to view its media timeline.")
        )
      } else if isArchiveMember {
        ContentUnavailableView(
          "ZIP Playback Unavailable",
          systemImage: "archivebox",
          description: Text("ZIP members are inventoried without extraction. Import the Route folder to play this file.")
        )
      } else if isRawHEVC {
        ContentUnavailableView(
          "Raw HEVC Not Supported Yet",
          systemImage: "video.slash",
          description: Text("This elementary stream needs a Route-aware VideoToolbox decoder. No raw HEVC decoder is included in this playback path.")
        )
      } else if let player = playback.player {
        LocalAVPlayerView(player: player)
          .accessibilityLabel("Camera media preview")
      } else {
        ContentUnavailableView {
          Label(playback.unavailableTitle, systemImage: playback.isFailure ? "exclamationmark.triangle" : "video")
        } description: {
          Text(playback.statusMessage ?? "Checking local media…")
        } actions: {
          if playback.isFailure && fileURL != nil {
            Button("Retry") { retryCount += 1 }
          }
        }
      }
    }
    .task(id: LoadRequest(url: fileURL, retry: retryCount)) {
      if !isArchiveMember && !isRawHEVC { await playback.prepare(fileURL: fileURL) }
      else { playback.close() }
    }
    .onChange(of: isActive) { _, active in playback.setActive(active) }
    .onAppear { playback.setActive(isActive) }
    .onDisappear { playback.close() }
  }

}

struct LocalMediaTransport: View {
  @ObservedObject var playback: CameraPlaybackState
  @State private var scrubValue = 0.0
  @State private var isScrubbing = false

  var body: some View {
    if playback.player != nil {
      controls
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
        .onAppear { scrubValue = playback.mediaTimeSeconds }
        .onChange(of: playback.mediaTimeSeconds) { _, time in
          if !isScrubbing { scrubValue = time }
        }
    }
  }

  private var controls: some View {
    VStack(spacing: 5) {
      HStack(spacing: 10) {
        Button {
          playback.seekMediaTime(to: max(0, playback.mediaTimeSeconds - 5))
        } label: {
          Image(systemName: "gobackward.5")
        }
        .help("Back 5 seconds")

        Button {
          playback.togglePlayback()
        } label: {
          Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
            .frame(width: 18)
        }
        .keyboardShortcut(.space, modifiers: [])
        .help(playback.isPlaying ? "Pause media" : "Play media")

        Button {
          playback.seekMediaTime(to: min(playback.mediaDurationSeconds, playback.mediaTimeSeconds + 5))
        } label: {
          Image(systemName: "goforward.5")
        }
        .help("Forward 5 seconds")

        Text("Media time")
          .font(.caption)
          .foregroundStyle(.secondary)

        Slider(
          value: $scrubValue,
          in: 0...max(playback.mediaDurationSeconds, 0.01),
          onEditingChanged: { editing in
            isScrubbing = editing
            if !editing { playback.seekMediaTime(to: scrubValue) }
          }
        )
        .disabled(playback.mediaDurationSeconds <= 0)
        .accessibilityLabel("Media time")

        Text("\(Self.timeString(scrubValue)) / \(Self.timeString(playback.mediaDurationSeconds))")
          .font(.system(.caption, design: .monospaced))
          .foregroundStyle(.secondary)
          .monospacedDigit()
          .frame(minWidth: 94, alignment: .trailing)
          .accessibilityLabel("Media time \(Self.timeString(scrubValue)) of \(Self.timeString(playback.mediaDurationSeconds))")
      }

      if let message = playback.statusMessage {
        Label(message, systemImage: playback.isFailure ? "exclamationmark.triangle" : "hourglass")
          .font(.caption)
          .foregroundStyle(playback.isFailure ? .red : .secondary)
      }

      Text("Media-relative time")
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Media-relative playback time.")
    }
  }

  private static func timeString(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "--:--" }
    let total = Int(seconds.rounded(.down))
    return String(format: "%02d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
  }
}

/// AVKit's SwiftUI `VideoPlayer` has triggered a runtime metadata crash on
/// affected macOS builds. Keep video rendering in the AppKit AVPlayerView.
private struct LocalAVPlayerView: NSViewRepresentable {
  let player: AVPlayer

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .none
    view.videoGravity = .resizeAspect
    view.player = player
    return view
  }

  func updateNSView(_ view: AVPlayerView, context: Context) {
    if view.player !== player {
      view.player = player
    }
  }

  static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
    view.player = nil
  }
}

@MainActor
final class CameraPlaybackState: ObservableObject {
  @Published private(set) var player: AVPlayer?
  @Published private(set) var statusMessage: String?
  @Published private(set) var unavailableTitle = "Checking local media…"
  @Published private(set) var isFailure = false
  @Published private(set) var mediaTimeSeconds = 0.0
  @Published private(set) var mediaDurationSeconds = 0.0
  @Published private(set) var isPlaying = false

  private var generation = UUID()
  private var active = true
  private var itemStatusObservation: NSKeyValueObservation?
  private var playerStatusObservation: NSKeyValueObservation?
  private var durationObservation: NSKeyValueObservation?
  private var notificationObservers: [NSObjectProtocol] = []
  private var periodicTimeObserver: Any?

  func prepare(fileURL: URL?) async {
    let request = UUID()
    generation = request
    releasePlayer()
    mediaTimeSeconds = 0
    mediaDurationSeconds = 0
    isPlaying = false
    statusMessage = "Checking local media…"
    unavailableTitle = "Preparing media…"
    isFailure = false

    guard let fileURL else {
      fail("Choose a local media file, or reconnect its storage volume.")
      return
    }
    let supportedExtensions = ["ts", "mp4", "m4v", "mov"]
    guard supportedExtensions.contains(fileURL.pathExtension.lowercased()) else {
      fail("Unsupported media container: .\(fileURL.pathExtension)")
      return
    }
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      fail("The referenced file is unavailable. Reconnect its volume or re-import it.")
      return
    }

    do {
      let asset = AVURLAsset(url: fileURL)
      let playable = try await asset.load(.isPlayable)
      guard isCurrent(request), !Task.isCancelled else { return }
      guard playable else {
        fail("AVFoundation does not report this file as playable.")
        return
      }

      let item = AVPlayerItem(asset: asset)
      let player = AVPlayer(playerItem: item)
      self.player = player
      statusMessage = "Preparing decoder…"
      observe(item, player: player, request: request)
      if !active { player.pause() }
    } catch {
      guard isCurrent(request), !Task.isCancelled else { return }
      fail("Could not prepare media: \(error.localizedDescription)")
    }
  }

  func setActive(_ active: Bool) {
    self.active = active
    if !active {
      player?.pause()
      isPlaying = false
    }
  }

  func close() {
    generation = UUID()
    releasePlayer()
  }

  func togglePlayback() {
    guard active, let player, !isFailure else { return }
    if player.timeControlStatus == .playing {
      player.pause()
    } else {
      if mediaDurationSeconds > 0, mediaTimeSeconds >= mediaDurationSeconds {
        seekMediaTime(to: 0)
      }
      player.play()
    }
  }

  func seekMediaTime(to seconds: Double) {
    guard let player, seconds.isFinite else { return }
    let bounded = min(max(0, seconds), max(mediaDurationSeconds, 0))
    let time = CMTime(seconds: bounded, preferredTimescale: 600)
    let request = generation
    player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
      guard finished else { return }
      Task { @MainActor [weak self] in
        guard let self, self.isCurrent(request) else { return }
        self.mediaTimeSeconds = bounded
      }
    }
  }

  private func observe(_ item: AVPlayerItem, player: AVPlayer, request: UUID) {
    itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
      let rawStatus = observedItem.status.rawValue
      let errorMessage = observedItem.error?.localizedDescription
      Task { @MainActor [weak self] in
        self?.handleItemStatus(rawStatus, errorMessage: errorMessage, request: request)
      }
    }
    playerStatusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] observedPlayer, _ in
      let timeStatus = observedPlayer.timeControlStatus
      let waitingReason = observedPlayer.reasonForWaitingToPlay.map { String(describing: $0) }
      Task { @MainActor [weak self] in
        guard let self, self.isCurrent(request), !self.isFailure else { return }
        self.isPlaying = timeStatus == .playing
        if timeStatus == .playing {
          self.statusMessage = nil
        } else if timeStatus == .waitingToPlayAtSpecifiedRate {
          self.statusMessage = waitingReason ?? "Waiting for media data…"
        }
      }
    }
    durationObservation = item.observe(\.duration, options: [.initial, .new]) { [weak self] observedItem, _ in
      let seconds = observedItem.duration.seconds
      Task { @MainActor [weak self] in
        guard let self, self.isCurrent(request), seconds.isFinite, seconds >= 0 else { return }
        self.mediaDurationSeconds = seconds
      }
    }

    periodicTimeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
      queue: .main
    ) { [weak self] time in
      let seconds = time.seconds
      guard seconds.isFinite, seconds >= 0 else { return }
      Task { @MainActor [weak self] in
        guard let self, self.isCurrent(request) else { return }
        self.mediaTimeSeconds = seconds
      }
    }

    let stalled = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemPlaybackStalled,
      object: item,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self, self.isCurrent(request) else { return }
        self.statusMessage = "Playback stalled while waiting for media data."
        self.isFailure = false
      }
    }
    let failed = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemFailedToPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] notification in
      let errorMessage = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
      Task { @MainActor [weak self] in
        guard let self, self.isCurrent(request) else { return }
        self.fail("Playback failed: \(errorMessage ?? "AVPlayerItem failed to play to the end.")")
      }
    }
    notificationObservers = [stalled, failed]
  }

  private func handleItemStatus(_ rawStatus: Int, errorMessage: String?, request: UUID) {
    guard isCurrent(request) else { return }
    switch rawStatus {
    case AVPlayerItem.Status.readyToPlay.rawValue:
      statusMessage = nil
      unavailableTitle = "Ready"
      isFailure = false
    case AVPlayerItem.Status.failed.rawValue:
      fail("Media decoder failed: \(errorMessage ?? "AVPlayerItem entered the failed state.")")
    default:
      break
    }
  }

  private func fail(_ message: String) {
    statusMessage = message
    unavailableTitle = "Playback Unavailable"
    isFailure = true
  }

  private func isCurrent(_ request: UUID) -> Bool { generation == request }

  private func releasePlayer() {
    player?.pause()
    if let periodicTimeObserver, let player {
      player.removeTimeObserver(periodicTimeObserver)
    }
    periodicTimeObserver = nil
    player = nil
    itemStatusObservation = nil
    playerStatusObservation = nil
    durationObservation = nil
    for observer in notificationObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    notificationObservers.removeAll()
  }
}
