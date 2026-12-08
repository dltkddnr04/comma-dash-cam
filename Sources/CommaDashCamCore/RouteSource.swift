import Foundation

/// Input-adapter boundary for the canonical library. Adapters inventory source assets;
/// the library owns grouping, catalog persistence, reference/copy policy, and later indexing.
/// Device/network acquisition can implement this boundary without changing library models.
public protocol RouteSourceAdapter: Sendable {
  var sourceIdentity: String { get }
  func inventory() throws -> RouteSourceManifest
}

public struct RouteSourceManifest: Sendable {
  public let sourceRoot: URL
  public let routes: [ScannedRoute]
  public let skippedSymbolicLinks: [String]
  public let warnings: [String]

  public init(sourceRoot: URL, routes: [ScannedRoute], skippedSymbolicLinks: [String] = [], warnings: [String] = []) {
    self.sourceRoot = sourceRoot
    self.routes = routes
    self.skippedSymbolicLinks = skippedSymbolicLinks
    self.warnings = warnings
  }
}

public struct LocalFolderRouteSource: RouteSourceAdapter {
  public let folderURL: URL

  public init(folderURL: URL) { self.folderURL = folderURL }

  public var sourceIdentity: String { "folder:\(folderURL.standardizedFileURL.path)" }

  public func inventory() throws -> RouteSourceManifest {
    let scan = try LocalRouteScanner().scan(folderURL)
    return RouteSourceManifest(
      sourceRoot: scan.sourceRoot,
      routes: scan.routes,
      skippedSymbolicLinks: scan.skippedSymbolicLinks,
      warnings: scan.warnings
    )
  }
}

public struct LocalZipRouteSource: RouteSourceAdapter {
  public let archiveURL: URL

  public init(archiveURL: URL) { self.archiveURL = archiveURL }

  public var sourceIdentity: String { "zip:\(archiveURL.standardizedFileURL.path)" }

  public func inventory() throws -> RouteSourceManifest {
    let scan = try ZipRouteScanner().scan(archiveURL)
    return RouteSourceManifest(
      sourceRoot: scan.sourceRoot,
      routes: scan.routes,
      skippedSymbolicLinks: scan.skippedSymbolicLinks,
      warnings: scan.warnings
    )
  }
}
