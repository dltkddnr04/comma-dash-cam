import CommaDashCamCore
import SwiftUI

/// On-demand, read-only scan of one Route's segment log timestamp ranges.
struct RouteCoverageView: View {
  let route: CanonicalRoute
  let libraryRoot: URL?
  var onCoverageChange: (RouteTimelineCoverage?) -> Void = { _ in }

  @State private var outcomes: [SegmentScanOutcome] = []
  @State private var scanTask: Task<Void, Never>?
  @State private var isScanning = false
  @State private var completedCount = 0
  @State private var currentSegmentID: SegmentID?
  @State private var coverage: RouteTimelineCoverage?
  @State private var coverageZoom: CGFloat = 1
  @State private var selectedSegmentID: SegmentID?
  @State private var mappingError: String?
  @State private var wasCancelled = false

  private var segmentCount: Int { route.segments.count }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Divider()
      if route.segments.isEmpty {
        ContentUnavailableView("No Segments", systemImage: "square.stack.3d.up.slash",
          description: Text("This Route has no segments to scan."))
      } else {
        List {
          if isScanning || completedCount > 0 {
            Section("Scan") {
              VStack(alignment: .leading, spacing: 7) {
                ProgressView(value: Double(completedCount), total: Double(max(1, segmentCount)))
                HStack {
                  Text(isScanning ? "Scanned \(completedCount) of \(segmentCount) segments" : scanSummary)
                  Spacer()
                  if let currentSegmentID,
                     let current = route.segments.first(where: { $0.id == currentSegmentID }) {
                    Text("Reading \(segmentTitle(current))…")
                      .foregroundStyle(.secondary)
                  } else if wasCancelled {
                    Text("Canceled").foregroundStyle(.secondary)
                  }
                }
                .font(.caption)
                if isScanning {
                  Button("Cancel Scan", role: .destructive) { scanTask?.cancel() }
                }
              }
              .padding(.vertical, 3)
            }
          }

          if let coverage {
            Section("Canonical Route Timeline") {
              LabeledContent("Observed duration", value: duration(coverage.timeline.durationNanoseconds))
              LabeledContent("Mapped segments", value: coverage.segments.count.formatted())
              LabeledContent("Observed gaps", value: coverage.gaps.count.formatted())
              LabeledContent("Overlapping extents", value: coverage.overlaps.count.formatted())
              Text("Route coordinates use the first observed Event.logMonoTime as zero. Only measured log ranges are mapped; camera synchronization has not been established.")
                .font(.caption)
                .foregroundStyle(.secondary)
              measuredCoverageTimeline(coverage)
              ForEach(Array(coverage.gaps.enumerated()), id: \.offset) { _, gap in
                Label("Gap between \(segmentTitle(gap.precedingSegmentID)) and \(segmentTitle(gap.followingSegmentID)): \(duration(gap.durationNanoseconds))", systemImage: "arrow.left.and.right")
                  .font(.caption.monospacedDigit())
              }
              ForEach(Array(coverage.overlaps.enumerated()), id: \.offset) { _, overlap in
                Label("Overlapping bounds: \(segmentTitle(overlap.precedingSegmentID)) and \(segmentTitle(overlap.followingSegmentID)) · \(overlap.overlapStart.nanoseconds)–\(overlap.overlapEnd.nanoseconds) ns", systemImage: "square.stack.3d.up")
                  .font(.caption.monospacedDigit())
              }
            }
          } else if let mappingError {
            Section("Timeline Mapping") {
              Label(mappingError, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
              Text("Per-segment source ranges remain visible below. Playback seeking is unavailable until an unambiguous Route coordinate mapping can be built.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          } else {
            Section("Timeline Mapping") {
              Text("Not mapped. Scan the Route logs to build coordinates from measured segment ranges.")
                .foregroundStyle(.secondary)
              Text("Playback seeking stays unavailable until the log clocks can be mapped without missing or ambiguous segments.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }

          Section("Segment Source Bounds") {
            ForEach(route.segments) { segment in
              segmentRow(segment, outcome: outcome(for: segment.id))
            }
          }
        }
        .listStyle(.inset)
      }
    }
    .frame(minWidth: 650, minHeight: 420)
    .onDisappear { scanTask?.cancel() }
  }

  @ViewBuilder
  private func measuredCoverageTimeline(_ coverage: RouteTimelineCoverage) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("Measured segment extents")
          .font(.subheadline.weight(.medium))
        Spacer()
        Button("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { coverageZoom = 1 }
          .labelStyle(.titleAndIcon)
          .help("Fit all measured extents")
        Button("Zoom Out", systemImage: "minus.magnifyingglass") {
          coverageZoom = max(0.5, coverageZoom / 1.25)
        }
        .help("Zoom out the measured timeline")
        Button("Zoom In", systemImage: "plus.magnifyingglass") {
          coverageZoom = min(8, coverageZoom * 1.25)
        }
        .help("Zoom in the measured timeline")
      }

      GeometryReader { viewport in
        let chartWidth = max(240, viewport.size.width * coverageZoom)
        ScrollView(.horizontal) {
          VStack(alignment: .leading, spacing: 5) {
            HStack {
              Text("0 s")
              Spacer()
              Text(duration(coverage.timeline.durationNanoseconds))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: chartWidth)

            ForEach(coverage.segments, id: \.segmentID) { segment in
              coverageRow(segment, duration: coverage.timeline.durationNanoseconds ?? 0, width: chartWidth)
            }
          }
          .padding(.vertical, 2)
        }
      }
      .frame(height: CGFloat(coverage.segments.count) * 25 + 24)

      if let selectedSegmentID,
         let selected = coverage.segments.first(where: { $0.segmentID == selectedSegmentID }),
         let outcome = outcome(for: selectedSegmentID), let raw = outcome.range {
        VStack(alignment: .leading, spacing: 3) {
          Text("Selected: \(segmentTitle(selectedSegmentID))")
            .font(.caption.weight(.semibold))
          Text("Source \(raw.clockField) (\(raw.clockUnit)): \(raw.minimum) – \(raw.maximum)")
          Text("Route coordinate: \(duration(selected.routeStart.nanoseconds)) – \(duration(selected.routeEnd.nanoseconds))")
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.vertical, 5)
  }

  private func coverageRow(_ segment: RouteSegmentTimelineCoverage, duration total: Int64, width: CGFloat) -> some View {
    let isSelected = selectedSegmentID == segment.segmentID
    let title = segmentTitle(segment.segmentID)
    let start = segment.routeStart.nanoseconds
    let end = segment.routeEnd.nanoseconds
    let barWidth = measuredWidth(start: start, end: end, duration: total, width: width)
    let barOffset = measuredOffset(start: start, duration: total, width: width)
    return Button {
      selectedSegmentID = segment.segmentID
    } label: {
      HStack(spacing: 8) {
        Text(title)
          .font(.caption.monospacedDigit())
          .lineLimit(1)
          .frame(width: 74, alignment: .trailing)
        ZStack(alignment: .leading) {
          Rectangle().fill(Color.secondary.opacity(0.08))
          Rectangle()
            .fill(Color.accentColor.opacity(isSelected ? 1 : 0.58))
            .frame(width: barWidth)
            .offset(x: barOffset)
          Rectangle().strokeBorder(Color.secondary.opacity(0.2), lineWidth: 0.5)
        }
        .frame(width: width, height: 18)
        .clipped()
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
    .accessibilityLabel("\(title), measured Route bounds \(duration(start)) to \(duration(end))")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private func measuredOffset(start: Int64, duration: Int64, width: CGFloat) -> CGFloat {
    guard duration > 0 else { return 0 }
    return width * CGFloat(Double(start) / Double(duration))
  }

  private func measuredWidth(start: Int64, end: Int64, duration: Int64, width: CGFloat) -> CGFloat {
    guard duration > 0, end >= start else { return 0 }
    return max(1, width * CGFloat(Double(end - start) / Double(duration)))
  }

  private var header: some View {
    HStack(alignment: .center, spacing: 14) {
      VStack(alignment: .leading, spacing: 3) {
        Text("Route Timeline Coverage").font(.headline)
        Text(route.sourceRouteKey).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer()
      if isScanning {
        Button("Cancel", role: .destructive) { scanTask?.cancel() }
      } else {
        Button(completedCount > 0 ? "Rescan Route" : "Scan Route Logs", action: beginScan)
          .buttonStyle(.borderedProminent)
          .disabled(route.segments.isEmpty)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }

  @ViewBuilder
  private func segmentRow(_ segment: RouteSegment, outcome: SegmentScanOutcome?) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(segmentTitle(segment)).font(.body.weight(.medium))
        Spacer()
        outcomeLabel(outcome)
      }
      if let range = outcome?.range {
        Text("\(range.clockField) · \(range.clockUnit) · \(range.minimum) – \(range.maximum)")
          .font(.caption.monospacedDigit())
          .textSelection(.enabled)
        if let coverageSegment = coverage?.segments.first(where: { $0.segmentID == segment.id }) {
          Text("Route coordinate \(coverageSegment.routeStart.nanoseconds) – \(coverageSegment.routeEnd.nanoseconds) ns")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      } else if let message = outcome?.message {
        Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
      } else {
        Text("\(logFiles(in: segment).count) candidate log file(s) · not scanned")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 3)
  }

  @ViewBuilder
  private func outcomeLabel(_ outcome: SegmentScanOutcome?) -> some View {
    switch outcome?.status {
    case .scanned: Label("Scanned", systemImage: "checkmark.circle").foregroundStyle(.green)
    case .skipped: Label("Skipped", systemImage: "minus.circle").foregroundStyle(.secondary)
    case .failed: Label("Failed", systemImage: "xmark.octagon").foregroundStyle(.red)
    case .pending, .none: EmptyView()
    }
  }

  private var scanSummary: String {
    let scanned = outcomes.filter { $0.status == .scanned }.count
    let skipped = outcomes.filter { $0.status == .skipped }.count
    let failed = outcomes.filter { $0.status == .failed }.count
    return "\(scanned) scanned · \(skipped) skipped · \(failed) failed"
  }

  private func beginScan() {
    guard !isScanning else { return }
    outcomes = route.segments.map { SegmentScanOutcome(segmentID: $0.id, status: .pending) }
    coverage = nil
    onCoverageChange(nil)
    mappingError = nil
    wasCancelled = false
    completedCount = 0
    currentSegmentID = nil
    isScanning = true
    scanTask = Task {
      do {
        let client = try LogWorkerClient()
        for segment in route.segments {
          try Task.checkCancellation()
          currentSegmentID = segment.id
          let candidates = preferredLogFiles(in: segment)
          guard let file = candidates.first else {
            updateOutcome(SegmentScanOutcome(segmentID: segment.id, status: .skipped,
              message: "No RLOG or QLOG file is indexed for this segment."))
            completedCount += 1
            continue
          }
          guard let url = sourceURL(for: file), FileManager.default.isReadableFile(atPath: url.path) else {
            updateOutcome(SegmentScanOutcome(segmentID: segment.id, status: .skipped,
              message: "The selected \(file.kind == .rlog ? "RLOG" : "QLOG") source is unavailable."))
            completedCount += 1
            continue
          }
          do {
            let summary = try await client.analyze(sourceURL: url, archiveMemberPath: file.archiveMemberPath)
            let range: SegmentRawBounds?
            if let minimum = summary.timestampRange.min, let maximum = summary.timestampRange.max {
              range = SegmentRawBounds(minimum: minimum, maximum: maximum,
                clockField: summary.clockField, clockUnit: summary.clockUnit)
            } else {
              range = nil
            }
            updateOutcome(SegmentScanOutcome(segmentID: segment.id, status: .scanned,
              summary: summary, range: range,
              message: range == nil ? "Log decoded, but it contains no complete timestamp range." : nil))
          } catch is CancellationError {
            throw CancellationError()
          } catch {
            updateOutcome(SegmentScanOutcome(segmentID: segment.id, status: .failed,
              message: "\(file.filename): \(error.localizedDescription)"))
          }
          completedCount += 1
        }
        finishMapping()
      } catch is CancellationError {
        wasCancelled = true
        finishMapping(allowPartial: false)
      } catch {
        mappingError = error.localizedDescription
      }
      currentSegmentID = nil
      isScanning = false
      scanTask = nil
    }
  }

  private func finishMapping(allowPartial: Bool = true) {
    let validIDs = outcomes.filter { $0.status == .scanned && $0.range != nil }.map(\.segmentID)
    guard allowPartial, outcomes.allSatisfy({ $0.status == .scanned && $0.range != nil }),
          validIDs.count == route.segments.count else {
      coverage = nil
      if !wasCancelled {
        mappingError = "Every Route segment needs a readable log with a complete timestamp range before a single Route coordinate can be assigned."
      } else {
        mappingError = "Scan canceled. Completed raw bounds are retained, but the Route timeline was not mapped."
      }
      return
    }
    do {
      let summaries = try route.segments.map { segment -> RouteSegmentClockSummary in
        guard let result = outcome(for: segment.id), let summary = result.summary else {
          throw RouteTimelineCoverageError.incompleteRange(segment.id)
        }
        return try RouteSegmentClockSummary(
          segmentID: segment.id,
          sourceSegmentKey: segment.sourceSegmentKey,
          timestampRange: summary.timestampRange,
          clockField: summary.clockField,
          clockUnit: summary.clockUnit,
          eventCount: summary.eventCount
        )
      }
      coverage = try RouteTimelineCoverageBuilder.build(routeID: route.id, segments: summaries)
      onCoverageChange(coverage)
      mappingError = nil
    } catch {
      coverage = nil
      mappingError = error.localizedDescription
    }
  }

  private func updateOutcome(_ outcome: SegmentScanOutcome) {
    if let index = outcomes.firstIndex(where: { $0.segmentID == outcome.segmentID }) {
      outcomes[index] = outcome
    }
  }

  private func outcome(for segmentID: SegmentID) -> SegmentScanOutcome? {
    outcomes.first { $0.segmentID == segmentID }
  }

  private func logFiles(in segment: RouteSegment) -> [FileObservation] {
    segment.files.filter { $0.kind == .rlog || $0.kind == .qlog }
  }

  private func preferredLogFiles(in segment: RouteSegment) -> [FileObservation] {
    let files = logFiles(in: segment)
    let rlogs = files.filter { $0.kind == .rlog }.sorted { $0.filename < $1.filename }
    let qlogs = files.filter { $0.kind == .qlog }.sorted { $0.filename < $1.filename }
    return rlogs.isEmpty ? qlogs : rlogs
  }

  private func sourceURL(for file: FileObservation) -> URL? {
    if let relative = file.libraryRelativePath {
      return libraryRoot?.appendingPathComponent(relative)
    }
    return file.sourceURL
  }

  private func segmentTitle(_ segment: RouteSegment) -> String {
    segment.sourceSegmentKey.map { "Segment \($0)" } ?? segment.sourceDirectory
  }

  private func segmentTitle(_ segmentID: SegmentID) -> String {
    route.segments.first(where: { $0.id == segmentID }).map(segmentTitle) ?? segmentID.description
  }

  private func duration(_ nanoseconds: Int64?) -> String {
    guard let nanoseconds else { return "Unavailable" }
    return String(format: "%.3f s", Double(nanoseconds) / 1_000_000_000)
  }
}

private struct SegmentRawBounds {
  let minimum: Int64
  let maximum: Int64
  let clockField: String
  let clockUnit: String
}

private struct SegmentScanOutcome {
  enum Status: Equatable { case pending, scanned, skipped, failed }
  let segmentID: SegmentID
  let status: Status
  var summary: LogAnalysisSummary? = nil
  var range: SegmentRawBounds? = nil
  var message: String? = nil
}
