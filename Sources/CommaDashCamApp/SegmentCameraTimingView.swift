import CommaDashCamCore
import SwiftUI

/// Inspects raw qcamera MPEG-TS PTS against the selected Segment's encoder index.
/// This is diagnostic evidence only; it does not validate AVFoundation playback sync.
struct SegmentCameraTimingView: View {
  let segment: RouteSegment
  let logFile: FileObservation
  let cameraFile: FileObservation?
  let libraryRoot: URL?

  @State private var report: QCameraTimingReport?
  @State private var mediaClockMapping: QCameraPlaybackMapping?
  @State private var errorMessage: String?
  @State private var mediaClockErrorMessage: String?
  @State private var isInspecting = false
  @State private var isVerifyingMediaClock = false
  @State private var inspectionTask: Task<Void, Never>?
  @State private var mediaClockTask: Task<Void, Never>?

  private var videoURL: URL? {
    guard let cameraFile, cameraFile.archiveMemberPath == nil else { return nil }
    if let relative = cameraFile.libraryRelativePath {
      return libraryRoot?.appendingPathComponent(relative)
    }
    return cameraFile.sourceURL
  }

  private var logURL: URL? {
    if let relative = logFile.libraryRelativePath {
      return libraryRoot?.appendingPathComponent(relative)
    }
    return logFile.sourceURL
  }

  private var segmentNumber: Int32? {
    guard let key = segment.sourceSegmentKey else { return nil }
    return Int32(key)
  }

  private var canVerifyMediaClock: Bool {
    guard let report else { return false }
    return report.packetCount >= 2
      && report.matchedCount == report.packetCount
      && report.discontinuityCount == 0
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 4) {
        Text("qcamera Packet Timing")
          .font(.headline)
        Text("\(cameraFile?.filename ?? "qcamera.ts") ↔ \(logFile.filename) · \(segmentTitle)")
          .font(.caption.monospaced())
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      Divider()

      if cameraFile == nil {
        unavailable("No qcamera.ts is indexed in this Segment.", symbol: "video.slash")
      } else if cameraFile?.archiveMemberPath != nil {
        unavailable("The qcamera file is inside an archive. Packet inspection reads ordinary local files and will not extract archive video.", symbol: "archivebox")
      } else if segmentNumber == nil {
        unavailable("The Segment directory does not expose a numeric Segment identifier needed to select encoder records.", symbol: "number")
      } else if isInspecting {
        ProgressView("Reading qcamera packets and matching encoder records…")
        Text("This is a full read-only scan. No percentage is available.")
          .font(.caption)
          .foregroundStyle(.secondary)
        Button("Cancel Inspection", role: .cancel) { inspectionTask?.cancel() }
      } else if let errorMessage {
        ContentUnavailableView("Timing Inspection Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
        Button("Retry", systemImage: "arrow.clockwise", action: inspect)
      } else if let report {
        reportView(report)
        if isVerifyingMediaClock {
          ProgressView("Comparing AVFoundation presentation timestamps…")
          Text("The media clock is being read on demand. The source remains read-only.")
            .font(.caption)
            .foregroundStyle(.secondary)
          Button("Cancel Media Clock Check", role: .cancel) { mediaClockTask?.cancel() }
        } else {
          mediaClockSection
          HStack {
            Button("Inspect Again", systemImage: "arrow.clockwise", action: inspect)
            Button("Verify AVFoundation Clock", systemImage: "clock.arrow.2.circlepath", action: verifyMediaClock)
              .disabled(!canVerifyMediaClock || mediaClockMapping != nil)
          }
        }
      } else {
        ContentUnavailableView(
          "Packet Timing Not Inspected",
          systemImage: "video.badge.waveform",
          description: Text("Compare the qcamera transport timestamps with qNarrowRoadEncodeIdx records from this selected log.")
        )
        Button("Inspect Packet Timing", systemImage: "waveform.path.ecg", action: inspect)
          .buttonStyle(.borderedProminent)
      }

      Spacer(minLength: 0)
    }
    .padding(22)
    .frame(minWidth: 520, minHeight: 420)
    .onDisappear {
      inspectionTask?.cancel()
      mediaClockTask?.cancel()
    }
  }

  private var segmentTitle: String {
    segment.sourceSegmentKey.map { "Segment \($0)" } ?? segment.sourceDirectory
  }

  private func reportView(_ report: QCameraTimingReport) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 24) {
        metric("Transport packets", report.packetCount)
        metric("Encoder records", report.indexCount)
        metric("Unique matches", report.matchedCount)
        metric("PTS discontinuities", report.discontinuityCount)
      }

      if let first = report.firstMatchedLogMonoTime, let last = report.lastMatchedLogMonoTime {
        LabeledContent("Matched Event.logMonoTime range", value: "\(first) – \(last)")
          .font(.callout.monospacedDigit())
          .textSelection(.enabled)
      } else {
        Label("No unique PTS to encoder-index matches were found.", systemImage: "exclamationmark.circle")
          .foregroundStyle(.secondary)
      }

      if let residual = report.maximumAbsoluteResidualNanoseconds, residual.isFinite {
        LabeledContent("Maximum absolute timestamp residual", value: "\((residual / 1_000_000).formatted(.number.precision(.fractionLength(3)))) ms")
          .font(.callout.monospacedDigit())
      }

      if report.discontinuityCount > 0 {
        Label("The packet stream contains \(report.discontinuityCount) PTS discontinuities. These can affect direct timestamp matching.", systemImage: "exclamationmark.triangle")
          .foregroundStyle(.orange)
          .font(.callout)
      }

      Text("This packet report describes raw MPEG-TS PTS and qNarrowRoadEncodeIdx correspondence. AVFoundation presentation time is checked separately on demand below. Neither report establishes cross-Route synchronization.")
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(14)
    .background(.quaternary.opacity(0.22))
    .clipShape(RoundedRectangle(cornerRadius: 5))
  }

  @ViewBuilder
  private var mediaClockSection: some View {
    if let mediaClockMapping {
      VStack(alignment: .leading, spacing: 10) {
        Text("AVFoundation Presentation Clock")
          .font(.subheadline.weight(.semibold))
        HStack(spacing: 24) {
          metric("Matched decoded frames", mediaClockMapping.matchedFrameCount)
          LabeledContent(
            "Maximum absolute residual",
            value: "\((mediaClockMapping.maximumAbsoluteResidualNanoseconds / 1_000_000).formatted(.number.precision(.fractionLength(3)))) ms"
          )
          .font(.callout.monospacedDigit())
        }
        LabeledContent(
          "Matched media time range",
          value: "\(mediaClockMapping.firstMediaSeconds.formatted(.number.precision(.fractionLength(3)))) – \(mediaClockMapping.lastMediaSeconds.formatted(.number.precision(.fractionLength(3)))) s"
        )
        .font(.callout.monospacedDigit())
        Text("This checks AVFoundation frame presentation time against the packet/log matches for this Segment only. It does not verify synchronization across Segments or Routes.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(14)
      .background(.quaternary.opacity(0.22))
      .clipShape(RoundedRectangle(cornerRadius: 5))
    } else if let mediaClockErrorMessage {
      VStack(alignment: .leading, spacing: 6) {
        Label("Media Clock Check Failed", systemImage: "exclamationmark.triangle")
          .font(.subheadline.weight(.semibold))
        Text(mediaClockErrorMessage)
          .font(.caption)
          .foregroundStyle(.secondary)
        Button("Retry Media Clock Check", systemImage: "arrow.clockwise", action: verifyMediaClock)
      }
    } else if let report, !canVerifyMediaClock {
      Label(
        "Media-clock comparison requires at least two packets, a unique packet/log match for every packet, and no PTS discontinuities. Current matches: \(report.matchedCount)/\(report.packetCount); discontinuities: \(report.discontinuityCount).",
        systemImage: "exclamationmark.circle"
      )
      .font(.caption)
      .foregroundStyle(.secondary)
    } else {
      Text("AVFoundation timestamps have not been checked yet. This optional step reads and decodes the selected qcamera video.")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  private func metric(_ title: String, _ value: Int) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      Text(value.formatted()).font(.title3.monospacedDigit().weight(.medium))
    }
  }

  private func unavailable(_ reason: String, symbol: String) -> some View {
    ContentUnavailableView("Packet Timing Unavailable", systemImage: symbol, description: Text(reason))
  }

  private func inspect() {
    guard !isInspecting else { return }
    guard let videoURL, let logURL, let segmentNumber else {
      errorMessage = "The selected camera, log, or Segment identifier is unavailable."
      return
    }
    report = nil
    mediaClockMapping = nil
    errorMessage = nil
    mediaClockErrorMessage = nil
    isInspecting = true
    inspectionTask = Task {
      defer {
        isInspecting = false
        inspectionTask = nil
      }
      do {
        report = try await QCameraTimingInspection.inspect(
          videoURL: videoURL,
          logURL: logURL,
          archiveMemberPath: logFile.archiveMemberPath,
          segmentNumber: segmentNumber
        )
      } catch is CancellationError {
        errorMessage = "Packet timing inspection was canceled. Source files were not changed."
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  private func verifyMediaClock() {
    guard !isVerifyingMediaClock else { return }
    guard let videoURL, let report else {
      mediaClockErrorMessage = "Inspect packet timing first, then retry the AVFoundation clock check."
      return
    }
    mediaClockErrorMessage = nil
    mediaClockMapping = nil
    isVerifyingMediaClock = true
    mediaClockTask = Task {
      defer {
        isVerifyingMediaClock = false
        mediaClockTask = nil
      }
      do {
        mediaClockMapping = try await QCameraTimingInspection.verifyMediaClock(
          videoURL: videoURL,
          report: report
        )
      } catch is CancellationError {
        mediaClockErrorMessage = "The AVFoundation clock check was canceled. Source files were not changed."
      } catch {
        mediaClockErrorMessage = error.localizedDescription
      }
    }
  }
}
