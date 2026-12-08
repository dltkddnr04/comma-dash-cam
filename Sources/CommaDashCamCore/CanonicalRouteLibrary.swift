import Foundation

public enum RouteImportMode: Sendable, Equatable {
  case reference
  case copy

  fileprivate var ownership: ImportOwnership {
    switch self {
    case .reference: .externalReference
    case .copy: .managedCopy
    }
  }
}

public struct RouteImportReceipt: Sendable {
  public let importedRoutes: [CanonicalRoute]
  public let alreadyImportedRouteKeys: [String]
  public let warnings: [String]

  public init(importedRoutes: [CanonicalRoute], alreadyImportedRouteKeys: [String], warnings: [String]) {
    self.importedRoutes = importedRoutes
    self.alreadyImportedRouteKeys = alreadyImportedRouteKeys
    self.warnings = warnings
  }
}

/// A local, persistent catalog. The catalog contains metadata only; source files remain separate.
/// Mutations are serialized by the actor and catalog writes use an atomic file replacement.
public actor CanonicalRouteLibrary {
  public let rootURL: URL
  private let catalogURL: URL
  private let fileManager = FileManager.default
  private var snapshot: RouteLibrarySnapshot

  private init(rootURL: URL, snapshot: RouteLibrarySnapshot) {
    self.rootURL = rootURL
    self.catalogURL = rootURL.appendingPathComponent("route-library.json", isDirectory: false)
    self.snapshot = snapshot
  }

  public static func open(at rootURL: URL) throws -> CanonicalRouteLibrary {
    let fileManager = FileManager.default
    let root = rootURL.standardizedFileURL
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    let catalogURL = root.appendingPathComponent("route-library.json", isDirectory: false)
    let snapshot: RouteLibrarySnapshot
    if fileManager.fileExists(atPath: catalogURL.path) {
      let data = try Data(contentsOf: catalogURL)
      snapshot = try JSONDecoder.routeLibrary.decode(RouteLibrarySnapshot.self, from: data)
      guard snapshot.schemaVersion == 1 else {
        throw RouteLibraryError.catalogVersionUnsupported(snapshot.schemaVersion)
      }
    } else {
      snapshot = RouteLibrarySnapshot()
    }
    return CanonicalRouteLibrary(rootURL: root, snapshot: snapshot)
  }

  public func routes() -> [CanonicalRoute] { snapshot.routes }

  public func importFolder(at sourceURL: URL, mode: RouteImportMode) throws -> RouteImportReceipt {
    try importSource(LocalFolderRouteSource(folderURL: sourceURL), mode: mode)
  }

  /// Indexes ZIP central-directory metadata only. The archive remains the source of truth and is not extracted.
  public func importZip(at archiveURL: URL) throws -> RouteImportReceipt {
    try importSource(LocalZipRouteSource(archiveURL: archiveURL), mode: .reference)
  }

  public func importSource(_ source: any RouteSourceAdapter, mode: RouteImportMode) throws -> RouteImportReceipt {
    let manifest = try source.inventory()
    let sourceRoot = manifest.sourceRoot.standardizedFileURL.resolvingSymlinksInPath()
    let libraryRoot = rootURL.standardizedFileURL.resolvingSymlinksInPath()
    if isSameOrDescendant(sourceRoot, of: libraryRoot) || isSameOrDescendant(libraryRoot, of: sourceRoot) {
      // A library must never import its own managed objects or catalog.
      throw RouteLibraryError.libraryContainsSource(sourceRoot)
    }

    var imported: [CanonicalRoute] = []
    var alreadyPresent: [String] = []
    var createdObjectDirectories: [URL] = []

    do {
      for scanned in manifest.routes {
        if snapshot.routes.contains(where: {
          $0.sourceRoot == sourceRoot && $0.sourceRouteKey == scanned.sourceRouteKey && $0.ownership == mode.ownership
        }) {
          alreadyPresent.append(scanned.sourceRouteKey)
          continue
        }

        let id = RouteID()
        let managedRelativeRoot = "Objects/\(id.description)"
        let managedRoot = rootURL.appendingPathComponent(managedRelativeRoot, isDirectory: true)
        if mode == .copy {
          try fileManager.createDirectory(at: managedRoot, withIntermediateDirectories: true)
          createdObjectDirectories.append(managedRoot)
        }

        let segments = try scanned.segments.map { scannedSegment -> RouteSegment in
          let files = try scannedSegment.files.map { file -> FileObservation in
            guard mode == .copy else { return file }
            guard file.archiveMemberPath == nil else { throw RouteLibraryError.archiveMemberCopyUnsupported }
            let relative = file.relativePath
            let destination = managedRoot.appendingPathComponent(relative, isDirectory: false)
            let destinationDirectory = destination.deletingLastPathComponent()
            try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
            try copyAndCheckSource(file.sourceURL, to: destination)
            return FileObservation(
              relativePath: file.relativePath,
              filename: file.filename,
              kind: file.kind,
              byteCount: file.byteCount,
              modificationDate: file.modificationDate,
              sourceURL: file.sourceURL,
              archiveMemberPath: file.archiveMemberPath,
              archiveCompressedByteCount: file.archiveCompressedByteCount,
              archiveCompressionMethod: file.archiveCompressionMethod,
              archiveIsEncrypted: file.archiveIsEncrypted,
              libraryRelativePath: "\(managedRelativeRoot)/\(relative)",
              integrity: .copiedWithStableSourceMetadata
            )
          }
          return RouteSegment(
            sourceSegmentKey: scannedSegment.sourceSegmentKey,
            sourceDirectory: scannedSegment.sourceDirectory,
            recordingState: .unknown,
            files: files
          )
        }

        imported.append(CanonicalRoute(
          id: id,
          sourceRouteKey: scanned.sourceRouteKey,
          sourceRoot: sourceRoot,
          sourceAdapterIdentity: source.sourceIdentity,
          ownership: mode.ownership,
          groupingConfidence: scanned.groupingConfidence,
          segments: segments
        ))
      }

      guard !imported.isEmpty else {
        return RouteImportReceipt(importedRoutes: [], alreadyImportedRouteKeys: alreadyPresent, warnings: manifest.warnings)
      }
      let prior = snapshot
      snapshot = RouteLibrarySnapshot(
        schemaVersion: 1,
        createdAt: prior.createdAt,
        updatedAt: Date(),
        routes: prior.routes + imported
      )
      do {
        try persistSnapshot()
      } catch {
        snapshot = prior
        throw error
      }
      return RouteImportReceipt(importedRoutes: imported, alreadyImportedRouteKeys: alreadyPresent, warnings: manifest.warnings)
    } catch {
      for directory in createdObjectDirectories.reversed() {
        try? fileManager.removeItem(at: directory)
      }
      throw error
    }
  }

  private func persistSnapshot() throws {
    let encoder = JSONEncoder.routeLibrary
    let data = try encoder.encode(snapshot)
    try data.write(to: catalogURL, options: [.atomic])
  }

  private func copyAndCheckSource(_ source: URL, to destination: URL) throws {
    let before = try fileManager.attributesOfItem(atPath: source.path)
    guard (before[.type] as? FileAttributeType) == .typeRegular else {
      throw RouteLibraryError.unsupportedSourceItem(source)
    }
    do {
      try fileManager.copyItem(at: source, to: destination)
    } catch {
      try? fileManager.removeItem(at: destination)
      throw error
    }
    let after = try fileManager.attributesOfItem(atPath: source.path)
    let destinationAttributes = try fileManager.attributesOfItem(atPath: destination.path)
    let sameSize = (before[.size] as? NSNumber)?.int64Value == (after[.size] as? NSNumber)?.int64Value
    let sameDate = (before[.modificationDate] as? Date) == (after[.modificationDate] as? Date)
    let sameFileIdentity = (before[.systemNumber] as? NSNumber)?.uint64Value == (after[.systemNumber] as? NSNumber)?.uint64Value
      && (before[.systemFileNumber] as? NSNumber)?.uint64Value == (after[.systemFileNumber] as? NSNumber)?.uint64Value
    let destinationSameSize = (before[.size] as? NSNumber)?.int64Value == (destinationAttributes[.size] as? NSNumber)?.int64Value
    guard sameSize, sameDate, sameFileIdentity, destinationSameSize else {
      try? fileManager.removeItem(at: destination)
      throw RouteLibraryError.sourceChangedDuringCopy(source)
    }
  }

  private func isSameOrDescendant(_ candidate: URL, of ancestor: URL) -> Bool {
    let ancestorPath = ancestor.path.hasSuffix("/") ? ancestor.path : ancestor.path + "/"
    return candidate.path == ancestor.path || candidate.path.hasPrefix(ancestorPath)
  }
}

private extension JSONEncoder {
  static var routeLibrary: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }
}

private extension JSONDecoder {
  static var routeLibrary: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}
