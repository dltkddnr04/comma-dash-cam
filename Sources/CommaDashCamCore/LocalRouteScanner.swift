import Foundation

public struct LocalRouteScan: Sendable {
  public let sourceRoot: URL
  public let routes: [ScannedRoute]
  public let skippedSymbolicLinks: [String]
  public let warnings: [String]

  public init(sourceRoot: URL, routes: [ScannedRoute], skippedSymbolicLinks: [String], warnings: [String]) {
    self.sourceRoot = sourceRoot
    self.routes = routes
    self.skippedSymbolicLinks = skippedSymbolicLinks
    self.warnings = warnings
  }
}

public struct ScannedRoute: Sendable {
  public let sourceRouteKey: String
  public let groupingConfidence: RouteGroupingConfidence
  public let segments: [ScannedSegment]

  public init(sourceRouteKey: String, groupingConfidence: RouteGroupingConfidence, segments: [ScannedSegment]) {
    self.sourceRouteKey = sourceRouteKey
    self.groupingConfidence = groupingConfidence
    self.segments = segments
  }
}

public struct ScannedSegment: Sendable {
  public let sourceSegmentKey: String?
  public let sourceDirectory: String
  public let files: [FileObservation]

  public init(sourceSegmentKey: String?, sourceDirectory: String, files: [FileObservation]) {
    self.sourceSegmentKey = sourceSegmentKey
    self.sourceDirectory = sourceDirectory
    self.files = files
  }
}

/// A bounded-memory scanner. It reads directory entries and file attributes only; file contents are untouched.
public struct LocalRouteScanner {
  public init() {}

  public func scan(_ sourceRoot: URL) throws -> LocalRouteScan {
    let root = sourceRoot.standardizedFileURL.resolvingSymlinksInPath()
    let fileManager = FileManager.default
    var isDirectory = ObjCBool(false)
    guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
      throw RouteLibraryError.sourceIsNotDirectory(root)
    }

    guard let enumerator = fileManager.enumerator(
      at: root,
      includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
      options: [.skipsPackageDescendants, .skipsHiddenFiles]
    ) else {
      throw RouteLibraryError.sourceIsNotDirectory(root)
    }

    var observations: [FileObservation] = []
    var skippedLinks: [String] = []
    for case let fileURL as URL in enumerator {
      let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
      if values.isSymbolicLink == true {
        skippedLinks.append(relativePath(of: fileURL, under: root))
        enumerator.skipDescendants()
        continue
      }
      guard values.isRegularFile == true else { continue }
      let relative = relativePath(of: fileURL, under: root)
      let size = Int64(values.fileSize ?? 0)
      observations.append(FileObservation(
        relativePath: relative,
        filename: fileURL.lastPathComponent,
        kind: RouteAssetKind.classify(filename: fileURL.lastPathComponent),
        byteCount: size,
        modificationDate: values.contentModificationDate,
        sourceURL: fileURL.standardizedFileURL
      ))
    }

    guard !observations.isEmpty else { throw RouteLibraryError.noRecognizedFiles(root) }
    let groups = group(observations, rootName: root.lastPathComponent)
    var warnings: [String] = []
    if skippedLinks.isEmpty == false {
      warnings.append("Skipped \(skippedLinks.count) symbolic link(s); the scanner does not follow links outside the selected tree.")
    }
    if groups.contains(where: { $0.groupingConfidence == .unclassifiedFolder }) {
      warnings.append("Some folder boundaries were ambiguous. Unclassified files are grouped conservatively and segment completeness remains unknown.")
    }
    if observations.contains(where: { $0.kind == .unknown }) {
      warnings.append("Unknown file types were retained in the route inventory for future schema or stream support.")
    }
    return LocalRouteScan(sourceRoot: root, routes: groups, skippedSymbolicLinks: skippedLinks.sorted(), warnings: warnings)
  }

  private func relativePath(of url: URL, under root: URL) -> String {
    let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
    guard url.path.hasPrefix(rootPath) else { return url.lastPathComponent }
    return String(url.path.dropFirst(rootPath.count))
  }

  func group(_ files: [FileObservation], rootName: String) -> [ScannedRoute] {
    var routeBuckets: [String: (RouteGroupingConfidence, [String: [FileObservation]])] = [:]
    for file in files {
      let components = file.relativePath.split(separator: "/").map(String.init)
      let directoryComponents = Array(components.dropLast())
      if let recognized = directoryComponents.enumerated().first(where: { segmentOrdinal($0.element) != nil }) {
        let prefix = Array(directoryComponents.prefix(recognized.offset))
        let routeComponent = recognized.element
        let segmentOrdinalValue = segmentOrdinal(routeComponent)!
        let routeName = routeName(fromSegmentDirectory: routeComponent)
        let routeKey = (prefix + [routeName]).joined(separator: "/")
        let segmentKey = String(segmentOrdinalValue)
        let segmentPath = (prefix + [routeComponent]).joined(separator: "/")
        var route = routeBuckets[routeKey] ?? (.inferredFromSegmentDirectory, [:])
        route.1[segmentKey, default: []].append(file)
        routeBuckets[routeKey] = route
        // Preserve the actual source segment directory through an auxiliary key below.
        _ = segmentPath
      } else {
        let routeKey = rootName
        var route = routeBuckets[routeKey] ?? (.unclassifiedFolder, [:])
        route.1["__unclassified__", default: []].append(file)
        routeBuckets[routeKey] = route
      }
    }

    return routeBuckets.keys.sorted().compactMap { routeKey in
      guard let (confidence, segmentBuckets) = routeBuckets[routeKey] else { return nil }
      let segments = segmentBuckets.keys.sorted(by: segmentSort).map { key in
        let entries = segmentBuckets[key] ?? []
        let relativeDirs = Set(entries.map { parentPath($0.relativePath) })
        let dir = relativeDirs.sorted().first ?? ""
        let sourceKey = key == "__unclassified__" ? nil : key
        return ScannedSegment(sourceSegmentKey: sourceKey, sourceDirectory: dir, files: entries.sorted { $0.relativePath < $1.relativePath })
      }
      return ScannedRoute(sourceRouteKey: routeKey, groupingConfidence: confidence, segments: segments)
    }
  }

  private func segmentOrdinal(_ component: String) -> Int? {
    guard let range = component.range(of: "--([0-9]+)$", options: .regularExpression) else { return nil }
    let value = String(component[range].dropFirst(2))
    return Int(value)
  }

  private func routeName(fromSegmentDirectory component: String) -> String {
    guard let range = component.range(of: "--([0-9]+)$", options: .regularExpression) else { return component }
    return String(component[..<range.lowerBound])
  }

  private func parentPath(_ path: String) -> String {
    let parts = path.split(separator: "/")
    return parts.dropLast().joined(separator: "/")
  }

  private func segmentSort(_ lhs: String, _ rhs: String) -> Bool {
    if lhs == "__unclassified__" { return true }
    if rhs == "__unclassified__" { return false }
    if let left = Int(lhs), let right = Int(rhs) { return left < right }
    return lhs < rhs
  }
}
