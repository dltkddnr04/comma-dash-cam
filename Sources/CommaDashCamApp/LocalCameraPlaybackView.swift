import AppKit
import AVKit
import CommaDashCamCore
import SwiftUI

/// Playback for local files that AVFoundation can open as a media asset.
/// This does not synchronize video to the Route timeline or decode raw HEVC elementary streams.
struct LocalCameraPlaybackView: View {
  let file: FileObservation
  let libraryRoot: URL?

  @StateObject private var playback = CameraPlaybackState()

  private var fileURL: URL? {
    guard file.archiveMemberPath == nil else { return nil }
    if let relativePath = file.libraryRelativePath {
      guard let libraryRoot else { return nil }
      return libraryRoot.appendingPathComponent(relativePath)
    }
    return file.sourceURL
  }

  private var isRawHEVC: Bool {
    ["hevc", "h265"].contains(URL(fileURLWithPath: file.filename).pathExtension.lowercased())
  }

  var body: some View {
    VStack(spacing: 16) {
      if file.archiveMemberPath != nil {
        ContentUnavailableView(
          "ZIP Playback Unavailable",
          systemImage: "archivebox",
          description: Text("ZIP members are inventoried without extraction. Import the Route folder to play this file.")
        )
      } else if isRawHEVC {
        ContentUnavailableView(
          "Raw HEVC Not Supported Yet",
          systemImage: "video.slash",
          description: Text("This elementary stream needs a Route-aware VideoToolbox decoder. No raw HEVC decoder is included in this MVP slice.")
        )
      } else if let player = playback.player {
        LocalAVPlayerView(player: player)
          .frame(minWidth: 640, minHeight: 360)
        Text("Route/log synchronization: unavailable · source timestamps are not mapped")
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityLabel("Route and log synchronization is unavailable. Source timestamps are not mapped.")
        if let message = playback.statusMessage {
          Label(message, systemImage: playback.isFailure ? "exclamationmark.triangle" : "hourglass")
            .font(.callout)
            .foregroundStyle(playback.isFailure ? .red : .secondary)
            .accessibilityAddTraits(.updatesFrequently)
        }
      } else {
        ContentUnavailableView(
          playback.unavailableTitle,
          systemImage: playback.isFailure ? "exclamationmark.triangle" : "video",
          description: Text(playback.statusMessage ?? "Only local media assets that AVFoundation reports as playable are opened.")
        )
      }
    }
    .padding(20)
    .frame(minWidth: 720, minHeight: 460)
    .navigationTitle(file.filename)
    .task(id: fileURL) { await playback.prepare(fileURL: fileURL) }
    .onDisappear { playback.stop() }
  }
}

/// AVKit's SwiftUI `VideoPlayer` has triggered a runtime metadata crash on
/// affected macOS builds. Keep playback in the AppKit AVPlayerView instead.
private struct LocalAVPlayerView: NSViewRepresentable {
  let player: AVPlayer

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .floating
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
    view.player?.pause()
    view.player = nil
  }
}

@MainActor
private final class CameraPlaybackState: ObservableObject {
  @Published private(set) var player: AVPlayer?
  @Published private(set) var statusMessage: String?
  @Published private(set) var unavailableTitle = "Checking local media…"
  @Published private(set) var isFailure = false

  private var generation = UUID()
  private var itemStatusObservation: NSKeyValueObservation?
  private var playerStatusObservation: NSKeyValueObservation?
  private var notificationObservers: [NSObjectProtocol] = []

  func prepare(fileURL: URL?) async {
    let request = UUID()
    generation = request
    releasePlayer()
    statusMessage = "Checking local media…"
    unavailableTitle = "Preparing media…"
    isFailure = false

    guard let fileURL else {
      fail("This media source cannot be opened as a local file.")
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
    } catch {
      guard isCurrent(request), !Task.isCancelled else { return }
      fail("Could not prepare media: \(error.localizedDescription)")
    }
  }

  func stop() {
    generation = UUID()
    releasePlayer()
    statusMessage = nil
    isFailure = false
  }

  private func observe(_ item: AVPlayerItem, player: AVPlayer, request: UUID) {
    itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
      let rawStatus = observedItem.status.rawValue
      let errorMessage = observedItem.error?.localizedDescription
      Task { @MainActor [weak self] in
        self?.handleItemStatus(rawStatus, errorMessage: errorMessage, request: request)
      }
    }
    playerStatusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
      let isPlaying = observedPlayer.timeControlStatus == .playing
      let isWaiting = observedPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate
      let waitingReason = observedPlayer.reasonForWaitingToPlay.map { String(describing: $0) }
      Task { @MainActor [weak self] in
        guard let self, self.isCurrent(request), !self.isFailure else { return }
        if isPlaying {
          self.statusMessage = nil
        } else if isWaiting {
          self.statusMessage = waitingReason ?? "Waiting for media data…"
        }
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
      // The initial unknown/loading state is expected while AVPlayer prepares the decoder.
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
    player = nil
    itemStatusObservation = nil
    playerStatusObservation = nil
    for observer in notificationObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    notificationObservers.removeAll()
  }
}
