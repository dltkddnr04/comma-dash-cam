import AppKit
import AVFoundation
import CommaDashCamCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class OfflineExportJobManager: ObservableObject {
  static let shared = OfflineExportJobManager()

  enum State: Equatable {
    case idle
    case running
    case completed(URL)
    case cancelled
    case failed(String)
  }

  @Published private(set) var state: State = .idle
  @Published private(set) var progress: OfflineExportProgress?
  @Published private(set) var activeSourceName: String?

  private var cancellation: OfflineExportCancellation?

  var isRunning: Bool { state == .running }

  func start(_ request: OfflineVideoExportRequest) {
    guard !isRunning else { return }
    let cancellation = OfflineExportCancellation()
    self.cancellation = cancellation
    state = .running
    progress = nil
    activeSourceName = request.sourceURL.lastPathComponent

    Task.detached(priority: .utility) { [self] in
      let didStartAccess = request.sourceURL.startAccessingSecurityScopedResource()
      defer { if didStartAccess { request.sourceURL.stopAccessingSecurityScopedResource() } }
      do {
        let url = try OfflineVideoExporter.export(request, cancellation: cancellation) { value in
          guard value.framesWritten == 1 || value.framesWritten.isMultiple(of: 8)
                  || value.fractionCompleted == 1 else { return }
          Task { @MainActor in self.receive(value, for: cancellation) }
        }
        await MainActor.run { self.finish(.completed(url)) }
      } catch OfflineVideoExportError.cancelled {
        await MainActor.run { self.finish(.cancelled) }
      } catch {
        await MainActor.run { self.finish(.failed(error.localizedDescription)) }
      }
    }
  }

  func cancel() { cancellation?.cancel() }

  func dismissResult() {
    guard !isRunning else { return }
    state = .idle
    progress = nil
    activeSourceName = nil
  }

  private func receive(_ value: OfflineExportProgress, for token: OfflineExportCancellation) {
    guard cancellation === token, value.framesWritten >= (progress?.framesWritten ?? 0) else { return }
    progress = value
  }

  private func finish(_ state: State) {
    self.state = state
    cancellation = nil
  }
}

struct ExportWorkspaceSheet: View {
  @Environment(\.dismiss) private var dismiss
  @StateObject private var jobManager = OfflineExportJobManager.shared

  let sourceURL: URL?
  let cameraStreamID: String?
  let document: LayoutDocument
  let routeTitle: String
  let initialDuration: Double

  @State private var duration = 0.0
  @State private var startSeconds = 0.0
  @State private var endSeconds = 0.0
  @State private var sizeChoice = "canvas"
  @State private var codec: OfflineVideoCodec = .h264
  @State private var bitrateMbps = 0
  @State private var framesPerSecond = 0
  @State private var savePanelIsPresented = false
  @State private var errorMessage: String?

  private var outputSize: CGSize {
    let maxDimension: Double
    switch sizeChoice {
    case "1080": maxDimension = 1920
    case "720": maxDimension = 1280
    default: return CGSize(width: document.canvas.width, height: document.canvas.height)
    }
    let scale = min(1, maxDimension / Double(max(document.canvas.width, document.canvas.height)))
    let width = max(2, Int((Double(document.canvas.width) * scale / 2).rounded()) * 2)
    let height = max(2, Int((Double(document.canvas.height) * scale / 2).rounded()) * 2)
    return CGSize(width: width, height: height)
  }

  private var cameraPanelStreams: Set<String> {
    Set(document.panels.filter { $0.kind == .camera && $0.isHidden != true }.compactMap(\.cameraStreamID))
  }

  private var sourceIsSupported: Bool {
    guard let sourceURL, FileManager.default.isReadableFile(atPath: sourceURL.path) else { return false }
    return ["mov", "mp4", "m4v", "ts"].contains(sourceURL.pathExtension.lowercased())
  }

  private var canExport: Bool {
    configurationIssue == nil && !jobManager.isRunning && !savePanelIsPresented
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 3) {
          Text("Export Video").font(.title2.weight(.semibold))
          Text(routeTitle).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Button("Done") { dismiss() }
          .keyboardShortcut(.cancelAction)
      }
      .padding(20)
      Divider()

      Form {
        Section("Content") {
          LabeledContent("Source", value: sourceURL?.lastPathComponent ?? "No local camera selected")
          LabeledContent("Canvas", value: "\(document.canvas.width) × \(document.canvas.height)")
          LabeledContent("Container", value: "QuickTime movie · no audio")
          LabeledContent("Duration", value: duration > 0 ? timeString(duration) : "Reading media duration…")
        }

        Section("Range") {
          HStack {
            TextField("Start (s)", value: $startSeconds, format: .number.precision(.fractionLength(0...3)))
              .frame(width: 130)
            Text("to").foregroundStyle(.secondary)
            TextField("End (s)", value: $endSeconds, format: .number.precision(.fractionLength(0...3)))
              .frame(width: 130)
            Text("seconds").foregroundStyle(.secondary)
          }
          if duration > 0 {
            Slider(value: $startSeconds, in: 0...max(0, duration - 0.05))
              .accessibilityLabel("Export start time")
            Slider(value: $endSeconds, in: 0...duration)
              .accessibilityLabel("Export end time")
          }
        }

        Section("Output") {
          Picker("Size", selection: $sizeChoice) {
            Text("Canvas · \(document.canvas.width) × \(document.canvas.height)").tag("canvas")
            Text("Fit within 1920 px").tag("1080")
            Text("Fit within 1280 px").tag("720")
          }
          LabeledContent("Output", value: "\(Int(outputSize.width)) × \(Int(outputSize.height)) px")
          Picker("Codec", selection: $codec) {
            Text("H.264").tag(OfflineVideoCodec.h264)
            Text("HEVC").tag(OfflineVideoCodec.hevc)
          }
          Picker("Target bitrate", selection: $bitrateMbps) {
            Text("Automatic").tag(0)
            ForEach([4, 8, 12, 20, 40], id: \.self) { rate in Text("\(rate) Mb/s").tag(rate) }
          }
          Picker("Frame rate", selection: $framesPerSecond) {
            Text("Source timing").tag(0)
            ForEach([24, 25, 30, 50, 60], id: \.self) { rate in Text("\(rate) fps").tag(rate) }
          }
          if framesPerSecond > 0 {
            Text("Holds the most recent frame for up to 0.5 seconds. Missing camera frames display black.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          if bitrateMbps > 0 && endSeconds > startSeconds {
            let bytes = (endSeconds - startSeconds) * Double(bitrateMbps) * 125_000
            Text("Estimated video payload: \(Int64(bytes.rounded()).formatted(.byteCount(style: .file)))")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          LabeledContent("Layout", value: "\(document.panels.count) object(s) · frozen when export starts")
        }

        if let issue = configurationIssue {
          Section {
            Label(issue, systemImage: "exclamationmark.triangle")
              .foregroundStyle(.orange)
          }
        }

        if jobManager.isRunning {
          Section("Exporting · \(jobManager.activeSourceName ?? "Video")") {
            if let progress = jobManager.progress {
              ProgressView(value: progress.fractionCompleted) {
                Text("\(Int(progress.fractionCompleted * 100))% · \(progress.framesWritten) frames")
              } currentValueLabel: {
                Text("\(timeString(progress.elapsedSeconds)) / \(timeString(max(0.01, endSeconds - startSeconds)))")
                  .monospacedDigit()
              }
            } else {
              ProgressView("Preparing media pipeline…")
            }
            Button("Cancel Export", role: .destructive) { jobManager.cancel() }
          }
        } else {
          switch jobManager.state {
          case .completed(let url):
            Section {
              Label("Video saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
              Text(url.path).font(.caption).textSelection(.enabled)
            }
          case .cancelled:
            Section { Label("Export cancelled", systemImage: "xmark.circle") }
          case .failed(let message):
            Section("Export failed") { Text(message).foregroundStyle(.red).textSelection(.enabled) }
          default: EmptyView()
          }
        }
      }
      .formStyle(.grouped)
      .padding(.horizontal, 12)

      Divider()
      HStack {
        if let errorMessage {
          Text(errorMessage).font(.caption).foregroundStyle(.red).lineLimit(2)
        } else {
          Text("Preview canvas and export use the same layout snapshot.")
            .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if case .completed = jobManager.state {
          Button("New Export") { jobManager.dismissResult() }
        }
        Button("Export…", systemImage: "square.and.arrow.up") { beginSavePanel() }
          .buttonStyle(.borderedProminent)
          .disabled(!canExport)
      }
      .padding(16)
    }
    .frame(width: 520, height: 650)
    .task(id: sourceURL) { await loadDuration() }
    .onAppear {
      if initialDuration > 0, initialDuration.isFinite {
        duration = initialDuration
        endSeconds = initialDuration
      }
    }
    .onChange(of: duration) { _, value in
      if endSeconds <= 0 || endSeconds > value { endSeconds = value }
    }
    .onChange(of: jobManager.state) { _, state in
      if case .failed(let message) = state { errorMessage = message }
      else if case .completed = state { errorMessage = nil }
    }
  }

  private var configurationIssue: String? {
    guard sourceURL != nil else { return "Choose a local camera asset to export." }
    guard sourceIsSupported else { return "Export supports local MOV, MP4, M4V, or MPEG-TS camera media." }
    guard duration > 0 else { return "Media duration is unavailable." }
    guard endSeconds > startSeconds, endSeconds <= duration, startSeconds >= 0 else {
      return "Choose a valid time range within the camera media."
    }
    guard let cameraStreamID, cameraPanelStreams.contains(cameraStreamID) else {
      return "Add a visible camera panel for the selected source."
    }
    guard document.panels.filter({ $0.kind == .camera && $0.isHidden != true }).count == 1 else {
      return "This export path supports one camera stream and text overlays per job."
    }
    return nil
  }

  private func loadDuration() async {
    guard let sourceURL else { return }
    let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
    defer { if didStartAccess { sourceURL.stopAccessingSecurityScopedResource() } }
    do {
      let asset = AVURLAsset(url: sourceURL)
      let value = try await asset.load(.duration).seconds
      guard value.isFinite, value > 0 else { return }
      duration = value
      if initialDuration <= 0 { endSeconds = value }
    } catch {
      errorMessage = "Could not read media duration: \(error.localizedDescription)"
    }
  }

  private func beginSavePanel() {
    errorMessage = nil
    guard let sourceURL, let cameraStreamID,
          let scene = try? LayoutSceneSnapshot(
            document: document,
            canvasPixelSize: CanvasPixelSize(width: outputSize.width, height: outputSize.height)
          ) else {
      errorMessage = configurationIssue ?? "The layout could not be frozen for export."
      return
    }

    // Capture all mutable export inputs before displaying the save panel.
    let frozenSource = sourceURL
    let frozenStream = cameraStreamID
    let frozenScene = scene
    let frozenStart = startSeconds
    let frozenEnd = endSeconds
    let frozenCodec = codec
    let frozenBitrate = bitrateMbps == 0 ? nil : bitrateMbps * 1_000_000
    let frozenFrameRate = framesPerSecond == 0 ? nil : framesPerSecond
    let panel = NSSavePanel()
    panel.title = "Save Exported Video"
    panel.nameFieldStringValue = "\(routeTitle)-export.mov"
    panel.allowedContentTypes = [.quickTimeMovie]
    panel.canCreateDirectories = true
    savePanelIsPresented = true
    panel.begin { response in
      savePanelIsPresented = false
      guard response == .OK, let destinationURL = panel.url else { return }
      do {
        let request = try OfflineVideoExportRequest(
          sourceURL: frozenSource,
          cameraStreamID: frozenStream,
          scene: frozenScene,
          startSeconds: frozenStart,
          endSeconds: frozenEnd,
          destinationURL: destinationURL,
          codec: frozenCodec,
          bitrate: frozenBitrate,
          framesPerSecond: frozenFrameRate
        )
        Task { @MainActor in jobManager.start(request) }
      } catch {
        Task { @MainActor in errorMessage = error.localizedDescription }
      }
    }
  }

  private func timeString(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "--:--" }
    let total = Int(seconds.rounded(.down))
    return String(format: "%02d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
  }
}
