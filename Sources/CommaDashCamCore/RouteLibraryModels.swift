import Foundation

public struct RouteID: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UUID

  public init(rawValue: UUID) { self.rawValue = rawValue }
  public init() { self.rawValue = UUID() }
  public var description: String { rawValue.uuidString.lowercased() }
}

public struct SegmentID: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UUID

  public init(rawValue: UUID) { self.rawValue = rawValue }
  public init() { self.rawValue = UUID() }
  public var description: String { rawValue.uuidString.lowercased() }
}

public enum ImportOwnership: String, Codable, Sendable {
  /// The library stores a reference and never writes to the referenced source.
  case externalReference
  /// The library owns a copy under its managed `Objects` directory.
  case managedCopy
}

public enum RouteGroupingConfidence: String, Codable, Sendable {
  /// A route/segment boundary was found from an explicit segment-directory suffix.
  case inferredFromSegmentDirectory
  /// Files were grouped conservatively because no supported boundary was recognized.
  case unclassifiedFolder
}

public enum SegmentRecordingState: String, Codable, Sendable {
  /// Local file presence alone cannot prove the remote writer has closed the segment.
  case unknown
  case inProgress
  case complete
}

public enum FileIntegrity: Codable, Sendable, Equatable {
  case notChecked
  case copiedWithStableSourceMetadata
}

public enum RouteAssetKind: String, Codable, CaseIterable, Sendable {
  case rlog
  case qlog
  case roadCamera
  case wideCamera
  case driverCamera
  case qcamera
  case metadata
  case unknown

  public static func classify(filename: String) -> Self {
    let name = filename.lowercased()
    if name.hasPrefix("rlog.") || name == "rlog" { return .rlog }
    if name.hasPrefix("qlog.") || name == "qlog" { return .qlog }
    if name == "fcamera.hevc" || name == "fcamera" { return .roadCamera }
    if name == "ecamera.hevc" || name == "ecamera" { return .wideCamera }
    if name == "dcamera.hevc" || name == "dcamera" { return .driverCamera }
    if name == "qcamera.ts" || name == "qcamera" { return .qcamera }
    if ["manifest.json", "metadata.json", "route.json", "segment.json"].contains(name) {
      return .metadata
    }
    return .unknown
  }
}

public struct FileObservation: Codable, Identifiable, Sendable {
  /// Stable within this import root; it is not a content identity.
  public var id: String { relativePath }
  public let relativePath: String
  public let filename: String
  public let kind: RouteAssetKind
  public let byteCount: Int64
  public let modificationDate: Date?
  /// For ordinary files this is the file URL. For archive members this is the immutable container URL.
  public let sourceURL: URL
  public let archiveMemberPath: String?
  public let archiveCompressedByteCount: Int64?
  public let archiveCompressionMethod: UInt16?
  public let archiveIsEncrypted: Bool
  public let sourceContainerByteCount: Int64?
  public let sourceContainerModificationDate: Date?
  public let libraryRelativePath: String?
  public let integrity: FileIntegrity

  public init(
    relativePath: String,
    filename: String,
    kind: RouteAssetKind,
    byteCount: Int64,
    modificationDate: Date?,
    sourceURL: URL,
    archiveMemberPath: String? = nil,
    archiveCompressedByteCount: Int64? = nil,
    archiveCompressionMethod: UInt16? = nil,
    archiveIsEncrypted: Bool = false,
    sourceContainerByteCount: Int64? = nil,
    sourceContainerModificationDate: Date? = nil,
    libraryRelativePath: String? = nil,
    integrity: FileIntegrity = .notChecked
  ) {
    self.relativePath = relativePath
    self.filename = filename
    self.kind = kind
    self.byteCount = byteCount
    self.modificationDate = modificationDate
    self.sourceURL = sourceURL
    self.archiveMemberPath = archiveMemberPath
    self.archiveCompressedByteCount = archiveCompressedByteCount
    self.archiveCompressionMethod = archiveCompressionMethod
    self.archiveIsEncrypted = archiveIsEncrypted
    self.sourceContainerByteCount = sourceContainerByteCount
    self.sourceContainerModificationDate = sourceContainerModificationDate
    self.libraryRelativePath = libraryRelativePath
    self.integrity = integrity
  }
}

public struct RouteSegment: Codable, Identifiable, Sendable {
  public let id: SegmentID
  /// Segment identifier as observed in the folder name, if recognized.
  public let sourceSegmentKey: String?
  public let sourceDirectory: String
  public let recordingState: SegmentRecordingState
  public let files: [FileObservation]

  public init(
    id: SegmentID = SegmentID(),
    sourceSegmentKey: String?,
    sourceDirectory: String,
    recordingState: SegmentRecordingState = .unknown,
    files: [FileObservation]
  ) {
    self.id = id
    self.sourceSegmentKey = sourceSegmentKey
    self.sourceDirectory = sourceDirectory
    self.recordingState = recordingState
    self.files = files
  }
}

public struct CanonicalRoute: Codable, Identifiable, Sendable {
  public let id: RouteID
  /// The name or relative route key observed by the importer. It is not treated as globally unique.
  public let sourceRouteKey: String
  public let sourceRoot: URL
  public let sourceAdapterIdentity: String
  public let importedAt: Date
  public let ownership: ImportOwnership
  public let groupingConfidence: RouteGroupingConfidence
  public let segments: [RouteSegment]

  public init(
    id: RouteID = RouteID(),
    sourceRouteKey: String,
    sourceRoot: URL,
    sourceAdapterIdentity: String = "unknown",
    importedAt: Date = Date(),
    ownership: ImportOwnership,
    groupingConfidence: RouteGroupingConfidence,
    segments: [RouteSegment]
  ) {
    self.id = id
    self.sourceRouteKey = sourceRouteKey
    self.sourceRoot = sourceRoot
    self.sourceAdapterIdentity = sourceAdapterIdentity
    self.importedAt = importedAt
    self.ownership = ownership
    self.groupingConfidence = groupingConfidence
    self.segments = segments
  }
}

public struct RouteLibrarySnapshot: Codable, Sendable {
  public let schemaVersion: Int
  public let createdAt: Date
  public let updatedAt: Date
  public let routes: [CanonicalRoute]

  public init(
    schemaVersion: Int = 1,
    createdAt: Date = Date(),
    updatedAt: Date = Date(),
    routes: [CanonicalRoute] = []
  ) {
    self.schemaVersion = schemaVersion
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.routes = routes
  }
}

public enum RouteLibraryError: Error, LocalizedError, Sendable {
  case sourceIsNotDirectory(URL)
  case libraryContainsSource(URL)
  case unsupportedSourceItem(URL)
  case sourceChangedDuringCopy(URL)
  case archiveMemberCopyUnsupported
  case catalogVersionUnsupported(Int)
  case noRecognizedFiles(URL)

  public var errorDescription: String? {
    switch self {
    case .sourceIsNotDirectory(let url): return "The selected import source is not a directory: \(url.path)"
    case .libraryContainsSource(let url): return "An import source cannot be inside the library's managed area: \(url.path)"
    case .unsupportedSourceItem(let url): return "The source item is not a regular file: \(url.path)"
    case .sourceChangedDuringCopy(let url): return "The source changed while it was being copied: \(url.path)"
    case .archiveMemberCopyUnsupported: return "Archive member copy is not supported yet; import the archive as an immutable reference."
    case .catalogVersionUnsupported(let version): return "Unsupported route library catalog version: \(version)"
    case .noRecognizedFiles(let url): return "No regular files were found under: \(url.path)"
    }
  }
}
