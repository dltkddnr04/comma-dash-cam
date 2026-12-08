import Charts
import CommaDashCamCore
import SwiftUI

/// Plots one scalar field from the selected Segment log. The x axis is relative
/// to the earliest returned raw logMonoTime; the original clocks remain visible
/// in the sample inspector so the plot never becomes the source of timestamp truth.
struct SignalSeriesView: View {
  let file: FileObservation
  let libraryRoot: URL?

  @State private var signalPath = "carState.vEgo"
  @State private var plottedPath = ""
  @State private var samples: [LogScalarSample]?
  @State private var errorMessage: String?
  @State private var isLoading = false
  @State private var loadTask: Task<Void, Never>?
  @State private var selectedRawTime: UInt64?
  @State private var rangeStartRawTime: UInt64?
  @State private var rangeEndRawTime: UInt64?
  @State private var exportSnapshot = SignalCSVDocument(path: "", samples: [], rawTimeRange: nil, segmentLabel: "")
  @State private var isExportingCSV = false
  @State private var exportErrorMessage: String?

  private var sourceURL: URL? {
    if let relative = file.libraryRelativePath {
      return libraryRoot?.appendingPathComponent(relative)
    }
    return file.sourceURL
  }

  private var plotSamples: [SignalPlotSample] {
    guard let samples, let origin = samples.map(\.logMonoTime).min() else { return [] }
    var run = 0
    var previousTime: UInt64?
    return samples.enumerated().compactMap { index, sample in
      guard sample.valid, let value = sample.value, value.isFinite else {
        run += 1
        previousTime = nil
        return nil
      }
      if let previousTime, sample.logMonoTime < previousTime { run += 1 }
      previousTime = sample.logMonoTime
      return SignalPlotSample(
        id: index,
        run: run,
        rawTime: sample.logMonoTime,
        seconds: Double(sample.logMonoTime - origin) / 1_000_000_000,
        value: value
      )
    }
  }

  private var rawRange: String {
    guard let samples, let low = samples.map(\.logMonoTime).min(), let high = samples.map(\.logMonoTime).max() else {
      return "Unavailable"
    }
    return "\(low) – \(high)"
  }

  private var selectedRawRange: ClosedRange<UInt64>? {
    guard let rangeStartRawTime, let rangeEndRawTime else { return nil }
    return min(rangeStartRawTime, rangeEndRawTime)...max(rangeStartRawTime, rangeEndRawTime)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Scalar Signal")
            .font(.headline)
          Text("\(file.filename) · one selected Segment log")
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer()
        if isLoading {
          Button("Cancel", role: .cancel) { loadTask?.cancel() }
        } else if samples != nil {
          Button("Export CSV", systemImage: "square.and.arrow.up", action: beginCSVExport)
            .disabled(samples?.isEmpty != false)
        }
      }

      HStack(spacing: 8) {
        TextField("Schema path (for example, carState.vEgo)", text: $signalPath)
          .textFieldStyle(.roundedBorder)
          .onSubmit(loadSignal)
        Button(samples == nil ? "Plot Signal" : "Reload", systemImage: "waveform.path.ecg", action: loadSignal)
          .buttonStyle(.borderedProminent)
          .disabled(isLoading || signalPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }

      Divider()

      if isLoading {
        VStack(alignment: .leading, spacing: 10) {
          ProgressView()
          Text("Reading the selected scalar field from the log…")
            .foregroundStyle(.secondary)
          Text("The worker returns after reaching the end of this Segment log. No percentage estimate is available.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      } else if let errorMessage {
        ContentUnavailableView("Signal Read Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
        Button("Retry", action: loadSignal)
      } else if let samples {
        let points = plotSamples
        if points.isEmpty {
          ContentUnavailableView(
            "No Valid Samples",
            systemImage: "waveform.path",
            description: Text("The selected path produced no finite, valid scalar samples in this log.")
          )
          .frame(maxHeight: .infinity)
        } else {
          sampleMetrics(samples: samples, points: points)
          rangeMetrics(points: points)
          scalarChart(points)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(8)
            .background(.quaternary.opacity(0.22))
            .accessibilityLabel("Scalar signal plot for \(plottedPath). Invalid samples are omitted and break the line.")
          Text("Only valid finite samples are drawn. Lines stop at invalid samples and timestamp reversals; no values are interpolated.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      } else {
        ContentUnavailableView(
          "Choose a Scalar Field",
          systemImage: "waveform.path.ecg",
          description: Text("Enter a schema field path and plot its values from this RLOG or QLOG. Results are limited to the selected Segment log.")
        )
        .frame(maxHeight: .infinity)
      }
      Spacer(minLength: 0)
    }
    .padding(20)
    .frame(minWidth: 520, minHeight: 400)
    .onDisappear { loadTask?.cancel() }
    .fileExporter(
      isPresented: $isExportingCSV,
      document: exportSnapshot,
      contentType: .commaSeparatedText,
      defaultFilename: csvFilename
    ) { result in
      if case let .failure(error) = result, (error as? CocoaError)?.code != .userCancelled {
        exportErrorMessage = error.localizedDescription
      }
    }
    .alert("CSV Export Failed", isPresented: Binding(
      get: { exportErrorMessage != nil },
      set: { if !$0 { exportErrorMessage = nil } }
    )) {
      Button("OK", role: .cancel) { exportErrorMessage = nil }
    } message: {
      Text(exportErrorMessage ?? "The CSV could not be saved.")
    }
  }

  private var csvFilename: String {
    let safePath = plottedPath
      .replacingOccurrences(of: ".", with: "-")
      .replacingOccurrences(of: "/", with: "-")
    return "\(file.filename)-\(safePath)"
  }

  private func beginCSVExport() {
    guard let samples else { return }
    exportSnapshot = SignalCSVDocument(
      path: plottedPath,
      samples: samples,
      rawTimeRange: selectedRawRange,
      segmentLabel: file.relativePath
    )
    isExportingCSV = true
  }

  private func rangeMetrics(points: [SignalPlotSample]) -> some View {
    let selectedPoints: [SignalPlotSample] = {
      guard let rangeStartRawTime, let rangeEndRawTime else { return [] }
      let low = min(rangeStartRawTime, rangeEndRawTime)
      let high = max(rangeStartRawTime, rangeEndRawTime)
      return points.filter { $0.rawTime >= low && $0.rawTime <= high }
    }()
    let statistics = ScalarRangeStatistics.calculate(selectedPoints.map(\.value))

    return VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text("Selected range")
          .font(.caption.weight(.semibold))
        if let rangeStartRawTime, let rangeEndRawTime {
          Text("logMonoTime \(min(rangeStartRawTime, rangeEndRawTime)) – \(max(rangeStartRawTime, rangeEndRawTime))")
            .font(.caption.monospacedDigit())
            .textSelection(.enabled)
          Spacer()
          Button("Clear") {
            self.rangeStartRawTime = nil
            self.rangeEndRawTime = nil
          }
          .buttonStyle(.borderless)
        } else {
          Text("Drag across the plot to select existing samples")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      if let statistics {
        HStack(spacing: 16) {
          LabeledContent("Count", value: statistics.count.formatted())
          LabeledContent("Min", value: statistics.minimum.formatted())
          LabeledContent("Max", value: statistics.maximum.formatted())
          LabeledContent("Mean", value: statistics.mean.formatted())
          LabeledContent("RMS", value: statistics.rms.formatted())
          LabeledContent("Sample SD", value: statistics.sampleStandardDeviation?.formatted() ?? "—")
        }
        .font(.caption.monospacedDigit())
      } else if rangeStartRawTime != nil {
        Text("No valid samples in the selected range.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
  }

  private func sampleMetrics(samples: [LogScalarSample], points: [SignalPlotSample]) -> some View {
    HStack(spacing: 20) {
      LabeledContent("Valid samples", value: points.count.formatted())
      LabeledContent("Invalid / non-finite", value: (samples.count - points.count).formatted())
      VStack(alignment: .leading, spacing: 2) {
        Text("Raw logMonoTime range")
          .font(.caption)
          .foregroundStyle(.secondary)
        Text(rawRange)
          .font(.caption.monospacedDigit())
          .textSelection(.enabled)
      }
    }
    .font(.callout)
  }

  private func scalarChart(_ points: [SignalPlotSample]) -> some View {
    let countsByRun = Dictionary(grouping: points, by: \.run).mapValues(\.count)
    let isolatedPoints = points.filter { countsByRun[$0.run] == 1 }
    return Chart {
      if let rangeStartRawTime, let rangeEndRawTime,
         let start = points.first(where: { $0.rawTime == rangeStartRawTime }),
         let end = points.first(where: { $0.rawTime == rangeEndRawTime }) {
        RuleMark(x: .value("Range start", start.seconds))
          .foregroundStyle(.secondary.opacity(0.7))
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        RuleMark(x: .value("Range end", end.seconds))
          .foregroundStyle(.secondary.opacity(0.7))
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
      }
      ForEach(points) { point in
        LineMark(
          x: .value("Seconds from first sample", point.seconds),
          y: .value(plottedPath, point.value),
          series: .value("Continuous valid run", point.run)
        )
        .foregroundStyle(.tint)
      }
      ForEach(isolatedPoints) { point in
        PointMark(
          x: .value("Seconds from first sample", point.seconds),
          y: .value(plottedPath, point.value)
        )
        .foregroundStyle(.tint)
      }
    }
    .chartXAxisLabel("Seconds from earliest raw sample")
    .chartYAxisLabel(plottedPath)
    .chartLegend(.hidden)
    .chartXScale(domain: 0...max(points.map(\.seconds).max() ?? 0, 0.000_001))
    .chartOverlay { proxy in
      GeometryReader { geometry in
        Rectangle().fill(.clear).contentShape(Rectangle())
          .onTapGesture { location in
            guard let plotFrame = proxy.plotFrame else { return }
            let origin = geometry[plotFrame].origin
            let position = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
            guard let seconds: Double = proxy.value(atX: position.x) else { return }
            // This only inspects existing samples; it does not create or interpolate one.
            if let nearest = points.min(by: { abs($0.seconds - seconds) < abs($1.seconds - seconds) }) {
              selectedRawTime = nearest.rawTime
            }
          }
          .simultaneousGesture(
            DragGesture(minimumDistance: 4)
              .onChanged { value in
                guard let plotFrame = proxy.plotFrame else { return }
                let origin = geometry[plotFrame].origin
                let startX = value.startLocation.x - origin.x
                let currentX = value.location.x - origin.x
                guard let startSeconds: Double = proxy.value(atX: startX),
                      let endSeconds: Double = proxy.value(atX: currentX),
                      let start = points.min(by: { abs($0.seconds - startSeconds) < abs($1.seconds - startSeconds) }),
                      let end = points.min(by: { abs($0.seconds - endSeconds) < abs($1.seconds - endSeconds) }) else { return }
                rangeStartRawTime = start.rawTime
                rangeEndRawTime = end.rawTime
              }
          )
      }
    }
    .overlay(alignment: .topTrailing) {
      if let selectedRawTime {
        Text("logMonoTime \(selectedRawTime)")
          .font(.caption.monospacedDigit())
          .padding(6)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
          .padding(8)
      }
    }
  }

  private func loadSignal() {
    guard !isLoading else { return }
    samples = nil
    errorMessage = nil
    selectedRawTime = nil
    rangeStartRawTime = nil
    rangeEndRawTime = nil
    isLoading = true
    let requestedPath = signalPath.trimmingCharacters(in: .whitespacesAndNewlines)
    loadTask = Task {
      defer {
        isLoading = false
        loadTask = nil
      }
      do {
        guard let sourceURL else { throw CocoaError(.fileNoSuchFile) }
        let client = try LogWorkerClient()
        plottedPath = requestedPath
        samples = try await client.signalSamples(
          path: requestedPath,
          sourceURL: sourceURL,
          archiveMemberPath: file.archiveMemberPath
        )
      } catch is CancellationError {
        errorMessage = "Signal read was canceled. The source file was not changed."
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }
}

private struct SignalPlotSample: Identifiable {
  let id: Int
  let run: Int
  let rawTime: UInt64
  let seconds: Double
  let value: Double
}
