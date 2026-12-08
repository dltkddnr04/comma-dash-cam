import Foundation

/// A stable identifier for a panel in a saved canvas layout.
public struct LayoutPanelID: Codable, Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UUID

  public init(_ rawValue: UUID = UUID()) {
    self.rawValue = rawValue
  }

  public var description: String { rawValue.uuidString }
}

/// The output canvas dimensions. Panel geometry is stored independently in normalized coordinates.
public struct LayoutCanvas: Codable, Equatable, Sendable {
  public var width: Int
  public var height: Int

  public init(width: Int, height: Int) {
    self.width = width
    self.height = height
  }

  public var aspectRatio: Double {
    guard height > 0 else { return .nan }
    return Double(width) / Double(height)
  }

  fileprivate func validate() throws {
    guard (1...16_384).contains(width), (1...16_384).contains(height) else {
      throw LayoutDocumentError.invalidCanvasSize(width: width, height: height)
    }
  }
}

/// A rectangle expressed as fractions of the canvas width and height.
/// The origin is the top-left corner; all values must fit within the canvas.
public struct NormalizedRect: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public static let fullCanvas = NormalizedRect(x: 0, y: 0, width: 1, height: 1)

  fileprivate func validate(panelID: LayoutPanelID) throws {
    let values = [x, y, width, height]
    guard values.allSatisfy(\.isFinite),
          x >= 0, y >= 0, width > 0, height > 0,
          x + width <= 1, y + height <= 1 else {
      throw LayoutDocumentError.invalidPanelFrame(panelID)
    }
  }
}

public enum LayoutPanelKind: String, Codable, CaseIterable, Sendable {
  case camera
  case text
}

/// A canvas panel. Exactly one kind-specific value must be present: `cameraStreamID` for
/// camera panels or `text` for text panels.
public struct LayoutPanel: Codable, Equatable, Sendable, Identifiable {
  public var id: LayoutPanelID
  /// Lower values are drawn first. Values must be unique within a document.
  public var zIndex: Int
  public var frame: NormalizedRect
  public var kind: LayoutPanelKind
  public var cameraStreamID: String?
  public var text: String?
  /// Missing flags in existing documents retain the original editable, visible behavior.
  public var isLocked: Bool? = nil
  public var isHidden: Bool? = nil

  public var panelID: LayoutPanelID { id }

  public init(
    id: LayoutPanelID = LayoutPanelID(),
    zIndex: Int,
    frame: NormalizedRect,
    cameraStreamID: String
  ) {
    self.id = id
    self.zIndex = zIndex
    self.frame = frame
    self.kind = .camera
    self.cameraStreamID = cameraStreamID
    self.text = nil
  }

  public init(
    id: LayoutPanelID = LayoutPanelID(),
    zIndex: Int,
    frame: NormalizedRect,
    text: String
  ) {
    self.id = id
    self.zIndex = zIndex
    self.frame = frame
    self.kind = .text
    self.cameraStreamID = nil
    self.text = text
  }

  fileprivate func validate() throws {
    try frame.validate(panelID: id)
    switch kind {
    case .camera:
      guard let cameraStreamID, !cameraStreamID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            text == nil else {
        throw LayoutDocumentError.invalidPanelContent(id)
      }
    case .text:
      guard let text, cameraStreamID == nil, text.count <= 10_000 else {
        throw LayoutDocumentError.invalidPanelContent(id)
      }
    }
  }
}

/// Portable, versioned description of the content canvas used by preview and export.
public struct LayoutDocument: Codable, Equatable, Sendable {
  public static let currentSchemaVersion = 1

  public var schemaVersion: Int
  public var canvas: LayoutCanvas
  public var panels: [LayoutPanel]

  public init(
    canvas: LayoutCanvas,
    panels: [LayoutPanel] = [],
    schemaVersion: Int = LayoutDocument.currentSchemaVersion
  ) {
    self.schemaVersion = schemaVersion
    self.canvas = canvas
    self.panels = panels
  }

  /// Checks invariants required before a document is used or persisted.
  public func validate() throws {
    guard schemaVersion == Self.currentSchemaVersion else {
      throw LayoutDocumentError.unsupportedSchemaVersion(schemaVersion)
    }
    try canvas.validate()

    var ids = Set<LayoutPanelID>()
    var zIndexes = Set<Int>()
    for panel in panels {
      guard ids.insert(panel.id).inserted else {
        throw LayoutDocumentError.duplicatePanelID(panel.id)
      }
      guard zIndexes.insert(panel.zIndex).inserted else {
        throw LayoutDocumentError.duplicateZIndex(panel.zIndex)
      }
      try panel.validate()
    }
  }

  /// Decodes and validates a saved layout document.
  public static func load(from url: URL) throws -> LayoutDocument {
    try load(from: Data(contentsOf: url))
  }

  /// Decodes and validates a layout document from JSON data.
  public static func load(from data: Data) throws -> LayoutDocument {
    let document = try JSONDecoder().decode(LayoutDocument.self, from: data)
    try document.validate()
    return document
  }

  /// Validates and atomically writes this document as sorted, human-readable JSON.
  public func save(to url: URL) throws {
    try validate()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(self).write(to: url, options: .atomic)
  }

  public func encoded() throws -> Data {
    try validate()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(self)
  }
}

public enum LayoutDocumentError: Error, Equatable, LocalizedError, Sendable {
  case unsupportedSchemaVersion(Int)
  case invalidCanvasSize(width: Int, height: Int)
  case duplicatePanelID(LayoutPanelID)
  case duplicateZIndex(Int)
  case invalidPanelFrame(LayoutPanelID)
  case invalidPanelContent(LayoutPanelID)

  public var errorDescription: String? {
    switch self {
    case .unsupportedSchemaVersion(let version):
      return "Unsupported layout schema version: \(version)."
    case .invalidCanvasSize(let width, let height):
      return "Canvas dimensions must be between 1 and 16384 pixels (received \(width) × \(height))."
    case .duplicatePanelID(let id):
      return "Layout contains duplicate panel ID \(id)."
    case .duplicateZIndex(let index):
      return "Layout contains duplicate z-index \(index)."
    case .invalidPanelFrame(let id):
      return "Panel \(id) has a non-finite or out-of-canvas frame."
    case .invalidPanelContent(let id):
      return "Panel \(id) has missing or conflicting content for its kind."
    }
  }
}
