import CommaDashCamCore
import SwiftUI
import UniformTypeIdentifiers

/// Portable layout presets use the same validated format as saved canvas state.
struct WorkbenchLayoutFile: FileDocument {
  static let readableContentTypes: [UTType] = [.json]
  private static let maximumBytes = 4 * 1024 * 1024

  var layout: LayoutDocument

  init(layout: LayoutDocument) {
    self.layout = layout
  }

  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents, data.count <= Self.maximumBytes else {
      throw CocoaError(.fileReadCorruptFile)
    }
    layout = try LayoutDocument.load(from: data)
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    let data = try layout.encoded()
    guard data.count <= Self.maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
    return FileWrapper(regularFileWithContents: data)
  }
}
