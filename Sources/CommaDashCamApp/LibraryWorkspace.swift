import CommaDashCamCore
import SwiftUI

/// Central catalog for routes already present in the Canonical Route Library.
/// Import and device-transfer actions belong to the application shell.
struct LibraryWorkspace: View {
  enum CatalogScope: String, CaseIterable, Identifiable {
    case all = "All Routes"
    case recent = "Recent"
    case favorites = "Favorites"

    var id: String { rawValue }
    var symbol: String {
      switch self {
      case .all: "point.3.connected.trianglepath.dotted"
      case .recent: "clock.arrow.circlepath"
      case .favorites: "star"
      }
    }
  }

  enum CatalogSort: String, CaseIterable, Identifiable {
    case newest = "Date Added"
    case oldest = "Oldest"
    case name = "Name"
    case size = "Size"

    var id: String { rawValue }
  }

  enum CatalogPresentation: String, CaseIterable, Identifiable {
    case list = "List"
    case gallery = "Gallery"

    var id: String { rawValue }
    var symbol: String { self == .list ? "list.bullet" : "square.grid.2x2" }
  }

  let routes: [CanonicalRoute]
  @Binding var selectedRouteID: RouteID?
  let onOpenRoute: (CanonicalRoute) -> Void
  let routeCoverage: RouteTimelineCoverage?

  @AppStorage("library.favoriteRouteIDs") private var favoriteRouteIDs = ""
  @AppStorage("library.catalog.scope") private var scopeRawValue = CatalogScope.all.rawValue
  @AppStorage("library.catalog.sort") private var sortRawValue = CatalogSort.newest.rawValue
  @AppStorage("library.catalog.presentation") private var presentationRawValue = CatalogPresentation.list.rawValue
  @State private var query = ""

  private var scope: CatalogScope {
    get { CatalogScope(rawValue: scopeRawValue) ?? .all }
    nonmutating set { scopeRawValue = newValue.rawValue }
  }

  private var sort: CatalogSort {
    get { CatalogSort(rawValue: sortRawValue) ?? .newest }
    nonmutating set { sortRawValue = newValue.rawValue }
  }

  private var presentation: CatalogPresentation {
    get { CatalogPresentation(rawValue: presentationRawValue) ?? .list }
    nonmutating set { presentationRawValue = newValue.rawValue }
  }

  private var favorites: Set<String> {
    Set(favoriteRouteIDs.split(separator: ",").map(String.init))
  }

  private var visibleRoutes: [CanonicalRoute] {
    let favoriteIDs = favorites
    let matching = routes.filter { route in
      let matchesScope: Bool
      switch scope {
      case .all: matchesScope = true
      case .recent: matchesScope = route.importedAt >= (Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .distantPast)
      case .favorites: matchesScope = favoriteIDs.contains(route.id.description)
      }
      guard matchesScope else { return false }
      guard !query.isEmpty else { return true }
      let needle = query.localizedLowercase
      return route.sourceRouteKey.localizedLowercase.contains(needle)
        || route.sourceRoot.path.localizedLowercase.contains(needle)
        || route.segments.contains { segment in
          segment.files.contains { $0.filename.localizedLowercase.contains(needle) }
        }
    }

    switch sort {
    case .newest: return matching.sorted { $0.importedAt > $1.importedAt }
    case .oldest: return matching.sorted { $0.importedAt < $1.importedAt }
    case .name: return matching.sorted { $0.sourceRouteKey.localizedStandardCompare($1.sourceRouteKey) == .orderedAscending }
    case .size: return matching.sorted { totalBytes(in: $0) > totalBytes(in: $1) }
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      catalogToolbar
      Divider()
      if visibleRoutes.isEmpty {
        emptyState
      } else if presentation == .list {
        routeList
      } else {
        routeGallery
      }
    }
    .background(Color(nsColor: .controlBackgroundColor))
    .onChange(of: routes.map(\.id)) { _, ids in
      if let selectedRouteID, ids.contains(selectedRouteID) { return }
      selectedRouteID = visibleRoutes.first?.id ?? routes.first?.id
    }
    .onChange(of: visibleRoutes.map(\.id)) { _, ids in
      if let selectedRouteID, ids.contains(selectedRouteID) { return }
      selectedRouteID = ids.first
    }
    .accessibilityIdentifier("library.workspace")
  }

  private var catalogToolbar: some View {
    HStack(spacing: 12) {
      Label(scope.rawValue, systemImage: scope.symbol)
        .font(.headline)

      Text("\(visibleRoutes.count) routes")
        .font(.callout.monospacedDigit())
        .foregroundStyle(.secondary)

      Spacer(minLength: 12)

      Picker("Sort", selection: Binding(get: { sort }, set: { sort = $0 })) {
        ForEach(CatalogSort.allCases) { value in Text(value.rawValue).tag(value) }
      }
      .pickerStyle(.menu)
      .fixedSize()

      Picker("Presentation", selection: Binding(get: { presentation }, set: { presentation = $0 })) {
        ForEach(CatalogPresentation.allCases) { value in
          Label(value.rawValue, systemImage: value.symbol).tag(value)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  private var routeList: some View {
    List(selection: $selectedRouteID) {
      ForEach(visibleRoutes) { route in
        RouteCatalogRow(
          route: route,
          isFavorite: favorites.contains(route.id.description),
          onToggleFavorite: { toggleFavorite(route) }
        )
        .tag(route.id)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onOpenRoute(route) }
        .contextMenu {
          Button {
            onOpenRoute(route)
          } label: {
            Label("Open in Viewer", systemImage: "play.rectangle")
          }
          Button {
            toggleFavorite(route)
          } label: {
            Label(
              favorites.contains(route.id.description) ? "Remove Favorite" : "Add to Favorites",
              systemImage: favorites.contains(route.id.description) ? "star.slash" : "star"
            )
          }
        }
      }
    }
    .listStyle(.inset(alternatesRowBackgrounds: true))
    .searchable(text: $query, prompt: "Search routes, files, or source folders")
  }

  private var routeGallery: some View {
    ScrollView {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 245, maximum: 360), spacing: 12)], spacing: 12) {
        ForEach(visibleRoutes) { route in
          RouteCatalogTile(
            route: route,
            isSelected: selectedRouteID == route.id,
            isFavorite: favorites.contains(route.id.description),
            onSelect: { selectedRouteID = route.id },
            onOpen: { onOpenRoute(route) },
            onToggleFavorite: { toggleFavorite(route) }
          )
        }
      }
      .padding(16)
    }
    .searchable(text: $query, prompt: "Search routes, files, or source folders")
  }

  @ViewBuilder
  private var emptyState: some View {
    if routes.isEmpty {
      ContentUnavailableView(
        "No Routes in Library",
        systemImage: "point.3.connected.trianglepath.dotted",
        description: Text("Import a local Route folder or archive to see its recorded assets here.")
      )
    } else if scope == .favorites && favorites.isEmpty {
      ContentUnavailableView(
        "No Favorites",
        systemImage: "star",
        description: Text("Mark a Route as a favorite to keep it easy to find.")
      )
    } else {
      ContentUnavailableView.search(text: query)
    }
  }

  private func toggleFavorite(_ route: CanonicalRoute) {
    var ids = favorites
    if ids.contains(route.id.description) {
      ids.remove(route.id.description)
    } else {
      ids.insert(route.id.description)
    }
    favoriteRouteIDs = ids.sorted().joined(separator: ",")
  }
}

/// Detail content for the app shell's single contextual Inspector.
struct LibraryRouteInspector: View {
  let route: CanonicalRoute?
  let onOpenRoute: (CanonicalRoute) -> Void
  let routeCoverage: RouteTimelineCoverage?

  var body: some View {
    Group {
      if let route {
        inspector(route)
      } else {
        ContentUnavailableView("No Route Selected", systemImage: "point.3.connected.trianglepath.dotted")
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func inspector(_ route: CanonicalRoute) -> some View {
    let files = route.segments.flatMap(\.files)
    let counts = Dictionary(grouping: files, by: \.kind)
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 4) {
            Text(route.sourceRouteKey)
              .font(.title3.weight(.semibold))
              .textSelection(.enabled)
            Text(route.ownership == .managedCopy ? "Library copy" : "External reference")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
          Button { onOpenRoute(route) } label: {
            Label("Open", systemImage: "play.rectangle")
          }
          .help("Open this Route in Viewer")
        }

        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
          inspectorRow("Imported", route.importedAt.formatted(date: .abbreviated, time: .shortened))
          inspectorRow("Observed log span", Self.durationText(routeCoverage?.timeline.durationNanoseconds))
          inspectorRow("Distance", "Unavailable from current catalog metadata")
          inspectorRow("Segments", "\(route.segments.count)")
          inspectorRow("Files", "\(files.count) · \(ByteCountFormatter.string(fromByteCount: Self.totalBytes(files), countStyle: .file))")
          inspectorRow("Grouping", route.groupingConfidence == .inferredFromSegmentDirectory ? "Segment folders recognized" : "Unclassified folder")
          inspectorRow("Source", route.sourceRoot.path)
        }

        Divider()
        Text("Recorded Assets").font(.headline)
        ForEach(RouteAssetKind.allCases, id: \.self) { kind in
          let count = counts[kind]?.count ?? 0
          if count > 0 {
            Label("\(kind.displayName) · \(count)", systemImage: kind.symbol)
              .font(.callout)
          }
        }

        Divider()
        Text("Camera Preview").font(.headline)
        Label("Preview unavailable", systemImage: "video.slash")
          .font(.callout)
          .foregroundStyle(.secondary)
        Text("Camera files are indexed. Representative thumbnails are not generated yet.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func inspectorRow(_ title: String, _ value: String) -> some View {
    GridRow(alignment: .top) {
      Text(title).foregroundStyle(.secondary)
      Text(value).textSelection(.enabled)
    }
    .font(.caption)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private static func durationText(_ nanoseconds: Int64?) -> String {
    guard let nanoseconds, nanoseconds >= 0 else { return "Not scanned" }
    let totalSeconds = nanoseconds / 1_000_000_000
    let hours = totalSeconds / 3_600
    let minutes = (totalSeconds / 60) % 60
    let seconds = totalSeconds % 60
    return hours > 0
      ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
      : String(format: "%d:%02d", minutes, seconds)
  }

  private static func totalBytes(_ files: [FileObservation]) -> Int64 {
    files.reduce(into: Int64.zero) { total, file in
      let (next, overflow) = total.addingReportingOverflow(file.byteCount)
      total = overflow ? Int64.max : next
    }
  }
}

private struct RouteCatalogRow: View {
  let route: CanonicalRoute
  let isFavorite: Bool
  let onToggleFavorite: () -> Void

  private var files: [FileObservation] { route.segments.flatMap(\.files) }

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "video.slash")
        .font(.title2)
        .foregroundStyle(.secondary)
        .frame(width: 54, height: 42)
        .background(.quaternary.opacity(0.5))
        .help("Camera thumbnail unavailable")

      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 6) {
          Text(route.sourceRouteKey).font(.headline).lineLimit(1)
          if isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel("Favorite") }
        }
        HStack(spacing: 8) {
          Text(route.importedAt.formatted(date: .abbreviated, time: .shortened))
          Text("\(route.segments.count) segments")
          Text("\(files.count) files")
          Text(ByteCountFormatter.string(fromByteCount: totalBytes(in: route), countStyle: .file))
          Text(route.ownership == .managedCopy ? "Library copy" : "External reference")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        HStack(spacing: 5) {
          ForEach(RouteAssetKind.allCases.filter { kind in files.contains { $0.kind == kind } }, id: \.self) { kind in
            Label(kind.displayName, systemImage: kind.symbol)
              .labelStyle(.titleAndIcon)
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
          if route.groupingConfidence == .unclassifiedFolder {
            Label("Grouping uncertain", systemImage: "questionmark.folder")
              .font(.caption2)
              .foregroundStyle(.orange)
          }
        }
      }

      Spacer(minLength: 8)
      Button(action: onToggleFavorite) {
        Image(systemName: isFavorite ? "star.fill" : "star")
      }
      .buttonStyle(.borderless)
      .foregroundStyle(isFavorite ? Color.yellow : Color.secondary)
      .help(isFavorite ? "Remove Favorite" : "Add to Favorites")
    }
    .padding(.vertical, 5)
  }
}

private struct RouteCatalogTile: View {
  let route: CanonicalRoute
  let isSelected: Bool
  let isFavorite: Bool
  let onSelect: () -> Void
  let onOpen: () -> Void
  let onToggleFavorite: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ZStack(alignment: .topTrailing) {
        Rectangle()
          .fill(Color(nsColor: .underPageBackgroundColor))
          .overlay {
            VStack(spacing: 8) {
              Image(systemName: "video.slash").font(.system(size: 28)).foregroundStyle(.secondary)
              Text("Preview unavailable").font(.caption).foregroundStyle(.secondary)
            }
          }
          .frame(height: 130)
        Button(action: onToggleFavorite) {
          Image(systemName: isFavorite ? "star.fill" : "star")
            .padding(8)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(isFavorite ? Color.yellow : Color.primary)
        .help(isFavorite ? "Remove Favorite" : "Add to Favorites")
      }
      VStack(alignment: .leading, spacing: 6) {
        Text(route.sourceRouteKey).font(.headline).lineLimit(1)
        Text(route.importedAt.formatted(date: .abbreviated, time: .shortened))
          .font(.caption).foregroundStyle(.secondary)
        Text("\(route.segments.count) segments · \(route.segments.reduce(0) { $0 + $1.files.count }) files · \(ByteCountFormatter.string(fromByteCount: totalBytes(in: route), countStyle: .file))")
          .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        Text(route.ownership == .managedCopy ? "Library copy" : "External reference")
          .font(.caption2).foregroundStyle(.secondary)
      }
      .padding(12)
    }
    .background(Color(nsColor: .controlBackgroundColor))
    .clipShape(RoundedRectangle(cornerRadius: 5))
    .overlay {
      RoundedRectangle(cornerRadius: 5)
        .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: isSelected ? 2 : 1)
    }
    .contentShape(Rectangle())
    .onTapGesture(count: 2, perform: onOpen)
    .onTapGesture(count: 1, perform: onSelect)
    .accessibilityElement(children: .contain)
    .contextMenu {
      Button(action: onOpen) { Label("Open in Viewer", systemImage: "play.rectangle") }
    }
  }
}

private extension RouteAssetKind {
  var displayName: String {
    switch self {
    case .rlog: "RLOG"
    case .qlog: "QLOG"
    case .roadCamera: "Road Camera"
    case .wideCamera: "Wide Camera"
    case .driverCamera: "Driver Camera"
    case .qcamera: "QCamera"
    case .metadata: "Metadata"
    case .unknown: "Other"
    }
  }

  var symbol: String {
    switch self {
    case .rlog, .qlog: "waveform.path"
    case .roadCamera, .wideCamera, .driverCamera, .qcamera: "video"
    case .metadata: "doc.text"
    case .unknown: "doc"
    }
  }
}

private func totalBytes(in route: CanonicalRoute) -> Int64 {
  route.segments.flatMap(\.files).reduce(into: Int64.zero) { total, file in
    let (next, overflow) = total.addingReportingOverflow(file.byteCount)
    total = overflow ? Int64.max : next
  }
}
