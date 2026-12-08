import CommaDashCamCore
import SwiftUI

/// Route and log browser for the Analysis workspace.
/// Selection is owned by the application shell so switching workspaces does not
/// discard the user's current Route, Segment, or log.
struct AnalysisWorkspace: View {
  let routes: [CanonicalRoute]
  let libraryRoot: URL?
  @Binding var selectedRouteID: RouteID?
  @Binding var selectedSegmentID: SegmentID?
  @Binding var selectedFileID: String?
  var onCoverageChange: (RouteID, RouteTimelineCoverage?) -> Void = { _, _ in }

  private var selectedRoute: CanonicalRoute? {
    routes.first { $0.id == selectedRouteID }
  }

  private var segments: [RouteSegment] { selectedRoute?.segments ?? [] }

  private var selectedSegment: RouteSegment? {
    segments.first { $0.id == selectedSegmentID }
  }

  private var logFiles: [FileObservation] {
    (selectedSegment?.files ?? [])
      .filter { $0.kind == .rlog || $0.kind == .qlog }
      .sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
  }

  private var selectedFile: FileObservation? {
    logFiles.first { $0.id == selectedFileID }
  }

  var body: some View {
    HStack(spacing: 0) {
      routeAndSegmentBrowser
        .frame(minWidth: 220, idealWidth: 270, maxWidth: 330)

      Divider()

      logAndAnalysis
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background(.background)
    .onAppear(perform: normalizeSelection)
    .onChange(of: routes.map(\.id)) { _, _ in normalizeSelection() }
    .onChange(of: selectedRouteID) { _, _ in
      selectedSegmentID = nil
      selectedFileID = nil
      normalizeSelection()
    }
    .onChange(of: selectedSegmentID) { _, _ in
      selectedFileID = nil
      normalizeSelection()
    }
    .onChange(of: logFiles.map(\.id)) { _, _ in normalizeSelection() }
  }

  private var routeAndSegmentBrowser: some View {
    VStack(alignment: .leading, spacing: 0) {
      if routes.isEmpty {
        ContentUnavailableView(
          "No Local Routes",
          systemImage: "point.3.connected.trianglepath.dotted",
          description: Text("Import a local Route in Library before analyzing its logs.")
        )
      } else {
        Picker("Route", selection: $selectedRouteID) {
          Text("Choose a Route").tag(nil as RouteID?)
          ForEach(routes) { route in
            Text(route.sourceRouteKey).tag(route.id as RouteID?)
          }
        }
        .labelsHidden()
        .padding(10)

        Divider()

        if let selectedRoute {
          HStack {
            Text("Segments")
              .font(.headline)
            Spacer()
            Text("\(selectedRoute.segments.count)")
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)

          if segments.isEmpty {
            ContentUnavailableView(
              "No Segments",
              systemImage: "square.stack.3d.up.slash",
              description: Text("This Route has no indexed Segments.")
            )
          } else {
            List(selection: $selectedSegmentID) {
              ForEach(segments) { segment in
                VStack(alignment: .leading, spacing: 3) {
                  Text(segment.sourceSegmentKey.map { "Segment \($0)" } ?? segment.sourceDirectory)
                    .lineLimit(1)
                  Text("\(segment.files.filter { $0.kind == .rlog || $0.kind == .qlog }.count) log files · \(segment.recordingState.label)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(segment.id)
              }
            }
            .listStyle(.sidebar)
          }
        } else {
          ContentUnavailableView(
            "Select a Route",
            systemImage: "point.3.connected.trianglepath.dotted",
            description: Text("Choose a local Route to browse its Segment logs.")
          )
        }
      }
    }
    .frame(maxHeight: .infinity)
  }

  private var logAndAnalysis: some View {
    TabView {
      logBrowser
        .tabItem { Label("Logs", systemImage: "doc.text.magnifyingglass") }

      if let selectedRoute {
        RouteCoverageView(route: selectedRoute, libraryRoot: libraryRoot) { coverage in
          onCoverageChange(selectedRoute.id, coverage)
        }
          .id(selectedRoute.id)
          .tabItem { Label("Route Timeline", systemImage: "timeline.selection") }
      } else {
        ContentUnavailableView("Select a Route", systemImage: "point.3.connected.trianglepath.dotted",
          description: Text("Choose a local Route to scan segment log timestamps."))
          .tabItem { Label("Route Timeline", systemImage: "timeline.selection") }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var logBrowser: some View {
    VStack(spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(selectedRoute?.sourceRouteKey ?? "Analysis")
            .font(.headline)
            .lineLimit(1)
          Text(selectedSegment.map(segmentTitle) ?? "Select a Segment to inspect its RLOG or QLOG")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer()
        if let selectedFile {
          Text(ByteCountFormatStyle().format(selectedFile.byteCount))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)

      Divider()

      if selectedSegment == nil {
        ContentUnavailableView(
          "Select a Segment",
          systemImage: "waveform.path",
          description: Text("RLOG and QLOG files are listed for the selected Segment.")
        )
      } else if logFiles.isEmpty {
        ContentUnavailableView(
          "No RLOG or QLOG",
          systemImage: "doc.text.magnifyingglass",
          description: Text("This Segment contains no indexed RLOG or QLOG files.")
        )
      } else {
        HStack(spacing: 0) {
          List(selection: $selectedFileID) {
            ForEach(logFiles) { file in
              VStack(alignment: .leading, spacing: 3) {
                Label(file.filename, systemImage: file.kind == .rlog ? "doc.text" : "doc.text.magnifyingglass")
                  .lineLimit(1)
                Text(ByteCountFormatStyle().format(file.byteCount))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
              .padding(.vertical, 3)
              .tag(file.id)
            }
          }
          .listStyle(.inset)
          .frame(minWidth: 190, idealWidth: 230, maxWidth: 280)

          Divider()

          Group {
            if let selectedFile {
              TabView {
                LogAnalysisView(file: selectedFile, libraryRoot: libraryRoot)
                  .id("log-\(selectedFile.id)")
                  .tabItem { Label("Log", systemImage: "doc.text.magnifyingglass") }
                SegmentGPSView(file: selectedFile, libraryRoot: libraryRoot)
                  .id("gps-\(selectedFile.id)")
                  .tabItem { Label("GPS", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                SignalSeriesView(file: selectedFile, libraryRoot: libraryRoot)
                  .id("signal-\(selectedFile.id)")
                  .tabItem { Label("Signal", systemImage: "waveform.path.ecg") }
                if let selectedSegment {
                  SegmentCameraTimingView(
                    segment: selectedSegment,
                    logFile: selectedFile,
                    cameraFile: selectedSegment.files.first { $0.kind == .qcamera },
                    libraryRoot: libraryRoot
                  )
                  .id("camera-timing-\(selectedSegment.id)-\(selectedFile.id)")
                  .tabItem { Label("Camera Timing", systemImage: "video.badge.waveform") }
                }
              }
            } else {
              ContentUnavailableView(
                "Select a Log",
                systemImage: "waveform.path",
                description: Text("Choose an RLOG or QLOG to run the available streaming inspection.")
              )
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func normalizeSelection() {
    guard !routes.isEmpty else {
      selectedRouteID = nil
      selectedSegmentID = nil
      selectedFileID = nil
      return
    }

    if !routes.contains(where: { $0.id == selectedRouteID }) {
      selectedRouteID = routes[0].id
    }

    guard let route = selectedRoute else {
      selectedSegmentID = nil
      selectedFileID = nil
      return
    }

    if !route.segments.contains(where: { $0.id == selectedSegmentID }) {
      selectedSegmentID = route.segments.first?.id
    }

    guard let segment = selectedSegment else {
      selectedFileID = nil
      return
    }

    let logs = segment.files.filter { $0.kind == .rlog || $0.kind == .qlog }
    if !logs.contains(where: { $0.id == selectedFileID }) {
      selectedFileID = logs.first?.id
    }
  }

  private func segmentTitle(_ segment: RouteSegment) -> String {
    segment.sourceSegmentKey.map { "Segment \($0)" } ?? segment.sourceDirectory
  }
}

private extension SegmentRecordingState {
  var label: String {
    switch self {
    case .unknown: return "state unknown"
    case .inProgress: return "in progress"
    case .complete: return "complete"
    }
  }
}
