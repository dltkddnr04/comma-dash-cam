import CommaDashCamCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class RouteLibraryViewModel: ObservableObject {
  @Published private(set) var routes: [CanonicalRoute] = []
  @Published private(set) var message: String?
  @Published private(set) var warnings: [String] = []
  @Published private(set) var isReady = false
  @Published private(set) var importMode: RouteImportMode = .reference

  private var library: CanonicalRouteLibrary?
  private(set) var libraryRootURL: URL?

  var importModeKey: String { importMode == .copy ? "copy" : "reference" }

  func setImportMode(_ key: String) {
    importMode = key == "copy" ? .copy : .reference
  }

  func report(_ message: String) { self.message = message }

  func open() async {
    do {
      let appSupport = try FileManager.default.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      )
      let libraryURL = appSupport
        .appendingPathComponent("comma-dash-cam", isDirectory: true)
        .appendingPathComponent("Library", isDirectory: true)
      let library = try CanonicalRouteLibrary.open(at: libraryURL)
      self.library = library
      libraryRootURL = libraryURL
      routes = await library.routes().sorted { $0.importedAt > $1.importedAt }
      isReady = true
      message = nil
    } catch {
      message = "Could not open the local route library: \(error.localizedDescription)"
    }
  }

  func importFolder(_ url: URL) async {
    await withSecurityScope(for: url) {
      guard let library else { return }
      do {
        let receipt = try await library.importFolder(at: url, mode: importMode)
        warnings = receipt.warnings
        let count = receipt.importedRoutes.count
        let duplicates = receipt.alreadyImportedRouteKeys.count
        message = count == 0
          ? "No new routes were added. Already present: \(duplicates)."
          : "Added \(count) route(s) as \(importMode == .copy ? "library copies" : "external references")."
        routes = await library.routes().sorted { $0.importedAt > $1.importedAt }
      } catch {
        message = "Folder import failed: \(error.localizedDescription)"
      }
    }
  }

  func importArchive(_ url: URL) async {
    await withSecurityScope(for: url) {
      guard let library else { return }
      do {
        let receipt = try await library.importZip(at: url)
        warnings = receipt.warnings
        let count = receipt.importedRoutes.count
        let duplicates = receipt.alreadyImportedRouteKeys.count
        message = count == 0
          ? "No new routes were added. Already present: \(duplicates)."
          : "Added \(count) route(s) as references to the ZIP archive. Members were not extracted."
        routes = await library.routes().sorted { $0.importedAt > $1.importedAt }
      } catch {
        message = "ZIP inventory failed: \(error.localizedDescription)"
      }
    }
  }

  private func withSecurityScope(for url: URL, operation: @MainActor () async -> Void) async {
    let didStart = url.startAccessingSecurityScopedResource()
    defer {
      if didStart { url.stopAccessingSecurityScopedResource() }
    }
    await operation()
  }
}

struct RouteLibraryWindow: View {
  @StateObject private var model = RouteLibraryViewModel()
  @State private var selectedRouteID: RouteID?
  @State private var showingFolderImporter = false
  @State private var showingArchiveImporter = false
  @State private var selectedVideo: FileObservation?
  @State private var selectedLog: FileObservation?

  var body: some View {
    NavigationSplitView {
      routeSidebar
        .navigationSplitViewColumnWidth(min: 280, ideal: 330)
    } detail: {
      routeDetail
        .sheet(item: $selectedLog) { file in
          NavigationStack {
            LogAnalysisView(file: file, libraryRoot: model.libraryRootURL)
          }
        }
    }
    .toolbar {
      ToolbarItemGroup {
        Picker(
          "Folder import",
          selection: Binding(get: { model.importModeKey }, set: { model.setImportMode($0) })
        ) {
          Text("Reference").tag("reference")
          Text("Copy").tag("copy")
        }
        .pickerStyle(.segmented)
        .frame(width: 170)
        .help("Choose whether imported folder files remain external references or are copied into the library.")

        Button {
          showingFolderImporter = true
        } label: {
          Label("Add Folder", systemImage: "folder.badge.plus")
        }
        .disabled(!model.isReady)

        Button {
          showingArchiveImporter = true
        } label: {
          Label("Add ZIP", systemImage: "archivebox")
        }
        .disabled(!model.isReady)
      }
    }
    .fileImporter(
      isPresented: $showingFolderImporter,
      allowedContentTypes: [.folder],
      allowsMultipleSelection: false,
      onCompletion: handleFolderSelection
    )
    .fileImporter(
      isPresented: $showingArchiveImporter,
      allowedContentTypes: [.zip],
      allowsMultipleSelection: false,
      onCompletion: handleArchiveSelection
    )
    .task { await model.open() }
    .sheet(item: $selectedVideo) { file in
      NavigationStack {
        LocalCameraPlaybackView(file: file, libraryRoot: model.libraryRootURL)
      }
    }
  }

  private var routeSidebar: some View {
    Group {
      if !model.isReady {
        ProgressView("Opening local library…")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if model.routes.isEmpty {
        ContentUnavailableView(
          "No Routes Yet",
          systemImage: "externaldrive",
          description: Text("Add a local Route folder or a ZIP archive to build your library.")
        )
      } else {
        List(selection: $selectedRouteID) {
          ForEach(model.routes) { route in
            VStack(alignment: .leading, spacing: 4) {
              Text(route.sourceRouteKey)
                .font(.headline)
                .lineLimit(1)
              Text("\(route.segments.count) segments · \(assetCount(in: route)) files")
                .font(.caption)
                .foregroundStyle(.secondary)
              Text(route.ownership == .managedCopy ? "Library copy" : "External reference")
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
            .tag(route.id)
          }
        }
        .listStyle(.sidebar)
      }
    }
    .navigationTitle("Route Library")
    .safeAreaInset(edge: .bottom) {
      if let message = model.message {
        Text(message)
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .background(.bar)
      }
    }
  }

  @ViewBuilder
  private var routeDetail: some View {
    if let route = model.routes.first(where: { $0.id == selectedRouteID }) {
      RouteDetailView(
        route: route,
        warnings: model.warnings,
        libraryRoot: model.libraryRootURL,
        onPlayVideo: { selectedVideo = $0 },
        onAnalyzeLog: { selectedLog = $0 }
      )
    } else if let error = model.message, !model.isReady {
      ContentUnavailableView("Library Unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
    } else {
      ContentUnavailableView(
        "Select a Route",
        systemImage: "point.3.connected.trianglepath.dotted",
        description: Text("Route metadata and source assets will appear here.")
      )
    }
  }

  private func handleFolderSelection(_ result: Result<[URL], Error>) {
    switch result {
    case .success(let urls):
      guard let url = urls.first else { return }
      Task { await model.importFolder(url) }
    case .failure(let error):
      model.report("Folder selection failed: \(error.localizedDescription)")
    }
  }

  private func handleArchiveSelection(_ result: Result<[URL], Error>) {
    switch result {
    case .success(let urls):
      guard let url = urls.first else { return }
      Task { await model.importArchive(url) }
    case .failure(let error):
      model.report("ZIP selection failed: \(error.localizedDescription)")
    }
  }

  private func assetCount(in route: CanonicalRoute) -> Int {
    route.segments.reduce(0) { $0 + $1.files.count }
  }
}

private struct RouteDetailView: View {
  let route: CanonicalRoute
  let warnings: [String]
  let libraryRoot: URL?
  let onPlayVideo: (FileObservation) -> Void
  let onAnalyzeLog: (FileObservation) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if !warnings.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(warnings.enumerated()), id: \.offset) { item in
            Label(item.element, systemImage: "exclamationmark.triangle")
              .font(.callout)
          }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.yellow.opacity(0.12))
      }
      List {
        ForEach(route.segments) { segment in
          Section {
            ForEach(segment.files) { file in
              fileRow(file)
            }
          } header: {
            HStack {
              Text(segment.sourceSegmentKey.map { "Segment \($0)" } ?? "Unclassified files")
              Spacer()
              Text("\(segment.files.count) assets · recording state unknown")
                .foregroundStyle(.secondary)
            }
          }
        }
      }
      .listStyle(.inset)
    }
    .navigationTitle(route.sourceRouteKey)
    .toolbar {
      ToolbarItem(placement: .principal) {
        Text(route.sourceRouteKey)
          .font(.headline)
      }
    }
  }

  private var header: some View {
    Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 10) {
      GridRow {
        metadata("Source", route.sourceRoot.path)
        metadata("Imported", route.importedAt.formatted(date: .abbreviated, time: .shortened))
      }
      GridRow {
        metadata("Ownership", route.ownership == .managedCopy ? "Library copy" : "External reference")
        metadata("Grouping", route.groupingConfidence == .inferredFromSegmentDirectory ? "Segment folders recognized" : "Folder grouping uncertain")
      }
    }
    .padding()
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.35))
  }

  private func metadata(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label.uppercased())
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
      Text(value)
        .font(.callout)
        .lineLimit(1)
        .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func fileRow(_ file: FileObservation) -> some View {
    if file.kind == .rlog || file.kind == .qlog {
      Button { onAnalyzeLog(file) } label: {
        fileRowContent(file, actionLabel: "Analyze")
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Analyze \(file.filename)")
      .help("Stream this local RLOG/QLOG and summarize its event types and original timestamps.")
    } else if canPlay(file) {
      Button { onPlayVideo(file) } label: {
        fileRowContent(file, actionLabel: "Play")
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Play camera \(file.filename)")
      .help("Open this local container in AVFoundation. Route/log synchronization is unavailable.")
    } else {
      fileRowContent(file)
    }
  }

  private func fileRowContent(_ file: FileObservation, actionLabel: String? = nil) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon(for: file.kind))
        .foregroundStyle(.secondary)
        .frame(width: 18)
      VStack(alignment: .leading, spacing: 3) {
        Text(file.filename)
          .font(.body.monospaced())
        Text(file.archiveMemberPath ?? file.relativePath)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      Spacer(minLength: 12)
      Text(ByteCountFormatter.string(fromByteCount: file.byteCount, countStyle: .file))
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
      if let actionLabel {
        Label(actionLabel, systemImage: actionLabel == "Analyze" ? "waveform.path.ecg" : "play.fill")
          .foregroundStyle(.tint)
      } else if file.archiveMemberPath != nil {
        Label("ZIP", systemImage: "archivebox")
          .font(.caption)
          .foregroundStyle(.secondary)
          .help("Archive members are not extracted for playback.")
      } else if file.kind == .roadCamera || file.kind == .wideCamera || file.kind == .driverCamera {
        Label("Raw HEVC unavailable", systemImage: "video.slash")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 2)
  }

  private func canPlay(_ file: FileObservation) -> Bool {
    file.archiveMemberPath == nil
      && ["ts", "mp4", "m4v", "mov"].contains(URL(fileURLWithPath: file.filename).pathExtension.lowercased())
  }

  private func icon(for kind: RouteAssetKind) -> String {
    switch kind {
    case .rlog, .qlog: "waveform.path"
    case .roadCamera, .wideCamera, .driverCamera, .qcamera: "video"
    case .metadata: "doc.text"
    case .unknown: "doc"
    }
  }
}
