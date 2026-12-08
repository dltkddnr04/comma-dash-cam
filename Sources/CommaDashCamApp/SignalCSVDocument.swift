import CommaDashCamCore
import SwiftUI
import UniformTypeIdentifiers

struct SignalCSVDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.commaSeparatedText]

  let path: String
  let samples: [LogScalarSample]
  let rawTimeRange: ClosedRange<UInt64>?
  let segmentLabel: String

  init(path: String, samples: [LogScalarSample], rawTimeRange: ClosedRange<UInt64>?, segmentLabel: String) {
    self.path = path
    self.samples = samples
    self.rawTimeRange = rawTimeRange
    self.segmentLabel = segmentLabel
  }

  init(configuration: ReadConfiguration) throws {
    throw CocoaError(.fileReadUnsupportedScheme)
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: csvData())
  }

  func csvData() -> Data {
    let signal = Self.csvLabel(path)
    let segment = Self.csvLabel(segmentLabel)
    var data = Data("signal,source,log_mono_time_ns,event_valid,value\r\n".utf8)
    for sample in samples where rawTimeRange?.contains(sample.logMonoTime) ?? true {
      let value = sample.valid ? sample.csvValue ?? "" : ""
      let row = "\(signal),\(segment),\(sample.logMonoTime),\(sample.valid),\(value)\r\n"
      data.append(contentsOf: row.utf8)
    }
    return data
  }

  private static func csvLabel(_ label: String) -> String {
    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
    let safeLabel = trimmed.first.map { "=+-@".contains($0) } == true ? "'" + label : label
    return "\"" + safeLabel.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
}
