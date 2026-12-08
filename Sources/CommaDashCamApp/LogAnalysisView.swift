import CommaDashCamCore
import SwiftUI

struct LogAnalysisView: View {
  let file: FileObservation
  let libraryRoot: URL?

  @State private var summary: LogAnalysisSummary?
  @State private var errorMessage: String?
  @State private var isRunning = false
  @State private var analysisTask: Task<Void, Never>?
  @State private var cameraRecords: [CameraEncodeIndexRecord]?
  @State private var cameraErrorMessage: String?
  @State private var isLoadingCameraIndex = false
  @State private var cameraIndexTask: Task<Void, Never>?

  private var sourceURL: URL? {
    if let relative = file.libraryRelativePath {
      return libraryRoot?.appendingPathComponent(relative)
    }
    return file.sourceURL
  }

  private var sourceLabel: String {
    guard let sourceURL else { return "Library copy unavailable" }
    return file.archiveMemberPath.map { "\(sourceURL.lastPathComponent) › \($0)" } ?? sourceURL.path
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      sourceHeader

      if isRunning {
        VStack(alignment: .leading, spacing: 10) {
          ProgressView()
          Text("Streaming and decoding the log. This can take several minutes for a long Route.")
            .foregroundStyle(.secondary)
          Text("No percentage estimate is available. The worker reports results after reaching end of stream.")
            .font(.caption)
            .foregroundStyle(.secondary)
          Button("Cancel Parsing", role: .destructive) {
            analysisTask?.cancel()
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else if let errorMessage {
        ContentUnavailableView(
          "Log Parsing Failed",
          systemImage: "exclamationmark.triangle",
          description: Text(errorMessage)
        )
        Button("Retry Parsing", action: beginAnalysis)
      } else if let summary {
        resultView(summary)
      } else {
        ContentUnavailableView(
          "Ready to Parse",
          systemImage: "waveform.path",
          description: Text("The bundled parser will stream the selected RLOG/QLOG and report event counts and raw Event.logMonoTime values.")
        )
        Button("Parse Log", action: beginAnalysis)
          .buttonStyle(.borderedProminent)
      }
      Spacer(minLength: 0)
    }
    .padding(24)
    .frame(minWidth: 700, minHeight: 520)
    .onDisappear {
      analysisTask?.cancel()
      cameraIndexTask?.cancel()
    }
  }

  private var sourceHeader: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(file.filename)
        .font(.title2.weight(.semibold))
      Text(sourceLabel)
        .font(.caption.monospaced())
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
      Text("Source bytes are read-only. This report contains counts and timestamps, not signal values.")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func resultView(_ summary: LogAnalysisSummary) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 20) {
        metric("Events", summary.eventCount.formatted())
        metric("Timestamps", summary.timestampCount.formatted())
        metric("Clock", summary.clockUnit)
      }
      if let low = summary.timestampRange.min, let high = summary.timestampRange.max {
        LabeledContent("Raw Event.logMonoTime range", value: "\(low) – \(high)")
          .font(.callout.monospacedDigit())
      }
      LabeledContent("Schema commit", value: summary.schemaCommit)
        .font(.caption.monospaced())
      LabeledContent("Clock field", value: summary.clockField)
        .font(.caption.monospaced())
      Divider()
      Text("Services and raw timestamp samples")
        .font(.headline)
      List(summary.services) { service in
        VStack(alignment: .leading, spacing: 5) {
          HStack {
            Text(service.name).font(.body.monospaced())
            Spacer()
            Text(service.count.formatted()).font(.body.monospacedDigit())
          }
          if !service.timestampSamples.isEmpty {
            Text(service.timestampSamples.map(String.init).joined(separator: ", "))
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
          }
        }
        .padding(.vertical, 2)
      }
      .listStyle(.inset)
      Text("Counts and timestamps describe the decoded source stream. This does not establish camera synchronization or validate camera playback.")
        .font(.caption)
        .foregroundStyle(.secondary)
      Divider()
      cameraIndexInspector
    }
  }

  @ViewBuilder
  private var cameraIndexInspector: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Camera Encode Log Records")
        .font(.headline)
      Text("These are camera encode-index records found in the selected log. They are not decoded video frames, and do not by themselves prove synchronization or playback support.")
        .font(.caption)
        .foregroundStyle(.secondary)

      if isLoadingCameraIndex {
        ProgressView("Reading camera encode-index log records…")
        Button("Cancel Camera Index Read", role: .destructive) {
          cameraIndexTask?.cancel()
        }
      } else if let cameraErrorMessage {
        Text(cameraErrorMessage)
          .font(.callout)
          .foregroundStyle(.red)
        Button("Retry Camera Index Read", action: beginCameraIndexRead)
      } else if let cameraRecords {
        cameraIndexResults(cameraRecords)
      } else {
        Button("Inspect Camera Encode-Index Records", action: beginCameraIndexRead)
          .buttonStyle(.bordered)
      }
    }
  }

  @ViewBuilder
  private func cameraIndexResults(_ records: [CameraEncodeIndexRecord]) -> some View {
    if records.isEmpty {
      ContentUnavailableView(
        "No Camera Encode-Index Records",
        systemImage: "video.slash",
        description: Text("The selected log contains no camera encode-index records recognized by the bundled schema.")
      )
      .frame(height: 130)
    } else {
      let visibleRecords = Array(records.prefix(250))
      let logTimes = records.map(\.logMonoTime)
      let sofTimes = records.compactMap(\.timestampSof)
      let eofTimes = records.compactMap(\.timestampEof)
      LabeledContent("Log records", value: "\(records.count.formatted()) · showing first \(visibleRecords.count.formatted())")
      LabeledContent("Raw logMonoTime range", value: rawRange(logTimes))
        .font(.caption.monospacedDigit())
      if !sofTimes.isEmpty {
        LabeledContent("Raw timestampSof range", value: rawRange(sofTimes))
          .font(.caption.monospacedDigit())
      }
      if !eofTimes.isEmpty {
        LabeledContent("Raw timestampEof range", value: rawRange(eofTimes))
          .font(.caption.monospacedDigit())
      }
      List(Array(visibleRecords.enumerated()), id: \.offset) { entry in
        let record = entry.element
        VStack(alignment: .leading, spacing: 3) {
          Text(record.service)
          Text("Frame \(record.frameId) · Encode \(record.encodeId) · Segment \(record.segmentNum) · Sample \(record.segmentId)")
          Text("logMonoTime \(record.logMonoTime)")
        }
        .monospacedDigit()
      }
      .frame(minHeight: 160, idealHeight: 260, maxHeight: 340)
      .textSelection(.enabled)
    }
  }

  private func rawRange(_ values: [UInt64]) -> String {
    guard let low = values.min(), let high = values.max() else { return "Unavailable" }
    return "\(low) – \(high)"
  }

  private func metric(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
      Text(value).font(.title3.monospacedDigit())
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func beginAnalysis() {
    guard !isRunning else { return }
    summary = nil
    errorMessage = nil
    isRunning = true
    analysisTask = Task {
      defer {
        isRunning = false
        analysisTask = nil
      }
      do {
        let client = try LogWorkerClient()
        guard let sourceURL else { throw CocoaError(.fileNoSuchFile) }
        summary = try await client.analyze(sourceURL: sourceURL, archiveMemberPath: file.archiveMemberPath)
      } catch is CancellationError {
        errorMessage = "Parsing was canceled. The source file was not changed."
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  private func beginCameraIndexRead() {
    guard !isLoadingCameraIndex else { return }
    cameraRecords = nil
    cameraErrorMessage = nil
    isLoadingCameraIndex = true
    cameraIndexTask = Task {
      defer {
        isLoadingCameraIndex = false
        cameraIndexTask = nil
      }
      do {
        let client = try LogWorkerClient()
        guard let sourceURL else { throw CocoaError(.fileNoSuchFile) }
        cameraRecords = try await client.cameraEncodeIndex(sourceURL: sourceURL, archiveMemberPath: file.archiveMemberPath)
      } catch is CancellationError {
        cameraErrorMessage = "Camera index read was canceled. The source file was not changed."
      } catch {
        cameraErrorMessage = error.localizedDescription
      }
    }
  }
}
