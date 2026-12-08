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
  @Published private(set) var activeImport: String?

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
    guard activeImport == nil else { return }
    activeImport = "Importing folder"
    defer { activeImport = nil }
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
    guard activeImport == nil else { return }
    activeImport = "Reading ZIP catalog"
    defer { activeImport = nil }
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

private enum Workspace: String, CaseIterable, Identifiable {
  case library = "Library"
  case viewer = "Viewer"
  case analysis = "Analysis"

  var id: Self { self }
}

struct RouteLibraryWindow: View {
  @StateObject private var model = RouteLibraryViewModel()
  @State private var selectedRouteID: RouteID?
  @State private var showingFolderImporter = false
  @State private var showingArchiveImporter = false
  @State private var analysisSegmentID: SegmentID?
  @State private var analysisFileID: String?
  @State private var workspace: Workspace = .library
  @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
  @State private var contentFocus = false
  @State private var sidebarScope: LibraryWorkspace.CatalogScope? = .all
  @AppStorage("library.catalog.scope") private var libraryScopeRawValue = LibraryWorkspace.CatalogScope.all.rawValue
  @State private var coverageByRoute: [RouteID: RouteTimelineCoverage] = [:]
  @AppStorage("workbench.inspectorVisible") private var inspectorVisible = true

  private var selectedRoute: CanonicalRoute? {
    model.routes.first { $0.id == selectedRouteID }
  }

  var body: some View {
    NavigationSplitView(columnVisibility: Binding(
      get: { workspace == .viewer && contentFocus ? .detailOnly : columnVisibility },
      set: { if workspace != .viewer || !contentFocus { columnVisibility = $0 } }
    )) {
      routeSidebar
        .navigationSplitViewColumnWidth(min: 280, ideal: 330)
    } detail: {
      routeDetail
        .inspector(isPresented: Binding(
          get: { inspectorVisible && workspace != .viewer },
          set: { if workspace != .viewer { inspectorVisible = $0 } }
        )) {
          routeInspector
            .inspectorColumnWidth(min: 220, ideal: 280, max: 450)
        }
    }
    .navigationTitle(workspace.rawValue)
    .toolbar {
      ToolbarItem(placement: .principal) {
        Picker("Workspace", selection: $workspace) {
          ForEach(Workspace.allCases) { space in Text(space.rawValue).tag(space) }
        }
        .pickerStyle(.segmented)
      }
      if workspace != .viewer {
        ToolbarItem {
          Button { inspectorVisible.toggle() } label: {
            Label("Inspector", systemImage: "sidebar.right")
          }
        }
      } else {
        ToolbarItem {
          Button { contentFocus.toggle() } label: {
            Label(contentFocus ? "Exit Content Focus" : "Content Focus",
                  systemImage: contentFocus ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
          }
          .keyboardShortcut("f", modifiers: [.command, .shift])
        }
      }
      ToolbarItem {
        WorkbenchJobsView(activeImport: model.activeImport)
      }
      if workspace == .library {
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
          .disabled(!model.isReady || model.activeImport != nil)

          Button {
            showingArchiveImporter = true
          } label: {
            Label("Add ZIP", systemImage: "archivebox")
          }
          .disabled(!model.isReady || model.activeImport != nil)
        }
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
    .task {
      sidebarScope = LibraryWorkspace.CatalogScope(rawValue: libraryScopeRawValue) ?? .all
      await model.open()
    }
    .onChange(of: sidebarScope) { _, scope in
      if let scope { libraryScopeRawValue = scope.rawValue }
    }
    .onChange(of: libraryScopeRawValue) { _, rawValue in
      if let scope = LibraryWorkspace.CatalogScope(rawValue: rawValue), scope != sidebarScope {
        sidebarScope = scope
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if workspace == .library && !model.warnings.isEmpty {
        DisclosureGroup("Import notices (\(model.warnings.count))") {
          ForEach(Array(model.warnings.enumerated()), id: \.offset) { notice in
            Text(notice.element).font(.caption)
          }
        }
        .padding(8)
        .background(.bar)
      }
    }
  }

  @ViewBuilder
  private var routeInspector: some View {
    if let route = selectedRoute {
      if workspace == .analysis,
         let segment = route.segments.first(where: { $0.id == analysisSegmentID }),
         let log = segment.files.first(where: { $0.id == analysisFileID }) {
        Form {
          LabeledContent("Route", value: route.sourceRouteKey)
          LabeledContent("Segment", value: segment.sourceSegmentKey ?? segment.sourceDirectory)
          LabeledContent("Log", value: log.filename)
          LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: log.byteCount, countStyle: .file))
          Text(log.archiveMemberPath ?? log.relativePath).textSelection(.enabled)
        }
        .formStyle(.grouped)
      } else {
        LibraryRouteInspector(route: route, onOpenRoute: openRoute, routeCoverage: selectedRouteID.flatMap { coverageByRoute[$0] })
      }
    } else {
      ContentUnavailableView("No Route Selected", systemImage: "sidebar.right")
    }
  }

  private func openRoute(_ route: CanonicalRoute) {
    selectedRouteID = route.id
    workspace = .viewer
  }

  private var routeSidebar: some View {
    List(selection: $sidebarScope) {
      Section("Devices") {
        Label("No Connected Devices", systemImage: "cable.connector.slash")
          .foregroundStyle(.secondary)
          .accessibilityHint("USB and network discovery are not connected in this build.")
      }

      Section("Library") {
        Label("All Routes", systemImage: "point.3.connected.trianglepath.dotted")
          .tag(LibraryWorkspace.CatalogScope.all)
        Label("Recent", systemImage: "clock.arrow.circlepath")
          .tag(LibraryWorkspace.CatalogScope.recent)
        Label("Favorites", systemImage: "star")
          .tag(LibraryWorkspace.CatalogScope.favorites)
      }

      Section("Collections") {
        Label("No Collections", systemImage: "folder")
          .foregroundStyle(.secondary)
      }

      Section("Transfers") {
        Label("No Active Transfers", systemImage: "arrow.down.circle")
          .foregroundStyle(.secondary)
      }
    }
    .listStyle(.sidebar)
  }

  @ViewBuilder
  private var routeDetail: some View {
    if !model.isReady {
      if let error = model.message {
        ContentUnavailableView("Library Unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
      } else {
        ProgressView("Opening local library…")
      }
    } else {
      ZStack {
        LibraryWorkspace(routes: model.routes, selectedRouteID: $selectedRouteID, onOpenRoute: openRoute, routeCoverage: selectedRouteID.flatMap { coverageByRoute[$0] })
          .modifier(WorkspaceVisibility(isVisible: workspace == .library))
        ViewerWorkspace(route: selectedRoute, libraryRoot: model.libraryRootURL,
                        isActive: workspace == .viewer, isContentFocused: contentFocus,
                        routeCoverage: selectedRouteID.flatMap { coverageByRoute[$0] })
          .id(selectedRouteID)
          .modifier(WorkspaceVisibility(isVisible: workspace == .viewer))
        AnalysisWorkspace(
          routes: model.routes,
          libraryRoot: model.libraryRootURL,
          selectedRouteID: $selectedRouteID,
          selectedSegmentID: $analysisSegmentID,
          selectedFileID: $analysisFileID,
          onCoverageChange: { routeID, coverage in coverageByRoute[routeID] = coverage }
        )
        .modifier(WorkspaceVisibility(isVisible: workspace == .analysis))
      }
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

private struct WorkspaceVisibility: ViewModifier {
  let isVisible: Bool

  func body(content: Content) -> some View {
    content
      .opacity(isVisible ? 1 : 0)
      .allowsHitTesting(isVisible)
      .accessibilityHidden(!isVisible)
      .disabled(!isVisible)
  }
}
