import CommaDashCamCore
import SwiftUI

/// Optional, read-only qcamera-to-log verification for the currently selected Segment.
/// Playback continues against the media clock while inspection and verification run.
struct ViewerSegmentClock: View {
  let cameraFile: FileObservation
  let logFile: FileObservation
  let segmentID: SegmentID
  let segmentNumber: Int32?
  let videoURL: URL?
  let logURL: URL?
  let routeCoverage: RouteTimelineCoverage?

  @ObservedObject var playback: CameraPlaybackState
  @State private var report: QCameraTimingReport?
  @State private var mapping: QCameraPlaybackMapping?
  @State private var errorMessage: String?
  @State private var isVerifying = false
  @State private var task: Task<Void, Never>?

  private var verificationKey: String {
    [cameraFile.id, logFile.id, segmentID.description, videoURL?.standardizedFileURL.path ?? "", logURL?.standardizedFileURL.path ?? ""]
      .joined(separator: "|")
  }

  private var anchor: QCameraPlaybackAnchor? {
    mapping?.anchor(atMediaSeconds: playback.mediaTimeSeconds)
  }

  private var routeLogTime: RouteTimelineTime? {
    guard let anchor else { return nil }
    return routeCoverage?.routeTime(forLogMonoTime: anchor.logMonoTime, segmentID: segmentID)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 8) {
        if isVerifying {
          ProgressView().controlSize(.small)
          Text("Verifying qcamera log clock…")
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if let mapping {
          Label("Verified Segment clock", systemImage: "checkmark.verified")
            .font(.caption.weight(.medium))
          Text("\(mapping.matchedFrameCount) anchors · ±\((mapping.maximumAbsoluteResidualNanoseconds / 1_000_000).formatted(.number.precision(.fractionLength(3)))) ms")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        } else if let errorMessage {
          Label(errorMessage, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(.orange)
            .lineLimit(2)
        } else {
          Text("qcamera has no verified log clock")
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        Spacer(minLength: 8)
        if !isVerifying {
          Button(mapping == nil ? "Verify" : "Recheck") { verify() }
            .controlSize(.small)
            .disabled(videoURL == nil || logURL == nil || segmentNumber == nil)
            .help("Read this Segment's qcamera and log, then verify their media clock")
        } else {
          Button("Cancel") { task?.cancel() }
            .controlSize(.small)
        }
      }

      if let anchor {
        HStack(spacing: 14) {
          Text("Frame \(anchor.frameID)")
          Text("Event.logMonoTime \(anchor.logMonoTime)")
          if let routeLogTime {
            Text("Route log event time \(Self.routeTimeString(routeLogTime))")
          }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
      } else if mapping != nil {
        Text("No verified anchor at this media time; log time is unavailable.")
          .font(.caption2)
          .foregroundStyle(.tertiary)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(.bar)
    .onChange(of: verificationKey) { _, _ in resetForFileChange() }
    .onDisappear {
      task?.cancel()
      task = nil
    }
  }

  private func verify() {
    guard !isVerifying, let videoURL, let logURL, let segmentNumber else { return }
    task?.cancel()
    let key = verificationKey
    report = nil
    mapping = nil
    errorMessage = nil
    isVerifying = true
    task = Task {
      defer {
        if verificationKey == key {
          isVerifying = false
          task = nil
        }
      }
      do {
        let inspected = try await QCameraTimingInspection.inspect(
          videoURL: videoURL,
          logURL: logURL,
          archiveMemberPath: logFile.archiveMemberPath,
          segmentNumber: segmentNumber
        )
        try Task.checkCancellation()
        guard verificationKey == key else { return }
        report = inspected
        let verified = try await QCameraTimingInspection.verifyMediaClock(videoURL: videoURL, report: inspected)
        try Task.checkCancellation()
        guard verificationKey == key else { return }
        mapping = verified
      } catch is CancellationError {
        guard verificationKey == key else { return }
        errorMessage = nil
      } catch {
        guard verificationKey == key else { return }
        errorMessage = error.localizedDescription
      }
    }
  }

  private func resetForFileChange() {
    task?.cancel()
    task = nil
    isVerifying = false
    report = nil
    mapping = nil
    errorMessage = nil
  }

  private static func routeTimeString(_ time: RouteTimelineTime) -> String {
    String(format: "%.3f s", Double(time.nanoseconds) / 1_000_000_000)
  }
}
