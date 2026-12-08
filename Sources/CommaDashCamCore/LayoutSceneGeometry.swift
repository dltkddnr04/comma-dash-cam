import Foundation

/// A size measured in canvas pixels. Fractional values are supported so previews can
/// represent scaled output canvases without rounding panel edges independently.
public struct CanvasPixelSize: Equatable, Sendable {
  public let width: Double
  public let height: Double

  public init(width: Double, height: Double) throws {
    guard width.isFinite, height.isFinite, width > 0, height > 0 else {
      throw LayoutSceneGeometryError.invalidPixelSize(width: width, height: height)
    }
    self.width = width
    self.height = height
  }
}

/// A rectangle in canvas-pixel coordinates with a top-left origin.
public struct CanvasPixelRect: Equatable, Sendable {
  public let x: Double
  public let y: Double
  public let width: Double
  public let height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public var size: CanvasPixelSize? {
    try? CanvasPixelSize(width: width, height: height)
  }

  public var midX: Double { x + width / 2 }
  public var midY: Double { y + height / 2 }
}

/// One visible layout panel and its resolved top-left-origin output rectangle.
public struct LayoutScenePanel: Equatable, Sendable, Identifiable {
  public let panel: LayoutPanel
  public let pixelRect: CanvasPixelRect
  public var id: LayoutPanelID { panel.id }

  /// Returns the source image's aspect-fit display rectangle inside this panel.
  /// Both `sourcePixelSize` and the result use pixel units; the result is positioned
  /// in the output canvas coordinate space and leaves letterbox bars unused.
  public func aspectFitRect(for sourcePixelSize: CanvasPixelSize) -> CanvasPixelRect {
    let scale = min(pixelRect.width / sourcePixelSize.width,
                    pixelRect.height / sourcePixelSize.height)
    let width = sourcePixelSize.width * scale
    let height = sourcePixelSize.height * scale
    return CanvasPixelRect(
      x: pixelRect.x + (pixelRect.width - width) / 2,
      y: pixelRect.y + (pixelRect.height - height) / 2,
      width: width,
      height: height
    )
  }
}

/// Immutable, validated scene geometry shared by canvas preview and offline export.
/// Panels are ordered back-to-front by ascending `zIndex`.
public struct LayoutSceneSnapshot: Equatable, Sendable {
  public let document: LayoutDocument
  public let canvasPixelSize: CanvasPixelSize
  public let visiblePanels: [LayoutScenePanel]

  /// Validates and snapshots a layout, then resolves normalized panel frames to
  /// top-left-origin canvas pixels at `canvasPixelSize`.
  public init(document: LayoutDocument, canvasPixelSize: CanvasPixelSize) throws {
    try document.validate()
    self.document = document
    self.canvasPixelSize = canvasPixelSize
    self.visiblePanels = document.panels
      .filter { $0.isHidden != true }
      .sorted { $0.zIndex < $1.zIndex }
      .map { panel in
        LayoutScenePanel(
          panel: panel,
          pixelRect: CanvasPixelRect(
            x: panel.frame.x * canvasPixelSize.width,
            y: panel.frame.y * canvasPixelSize.height,
            width: panel.frame.width * canvasPixelSize.width,
            height: panel.frame.height * canvasPixelSize.height
          )
        )
      }
  }
}

public enum LayoutSceneGeometryError: Error, Equatable, LocalizedError, Sendable {
  case invalidPixelSize(width: Double, height: Double)

  public var errorDescription: String? {
    switch self {
    case .invalidPixelSize(let width, let height):
      return "Pixel dimensions must be finite and greater than zero (received \(width) × \(height))."
    }
  }
}
