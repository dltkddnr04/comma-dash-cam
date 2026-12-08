import Foundation

public struct LogServiceSummary: Codable, Identifiable, Sendable {
  public var id: String { name }
  public let name: String
  public let count: UInt64
  /// Raw `Event.logMonoTime` values from the first events for this service.
  public let timestampSamples: [Int64]
}

public struct LogTimestampRange: Codable, Sendable {
  public let min: Int64?
  public let max: Int64?
}

public struct CameraEncodeIndexRecord: Decodable, Sendable {
  public let service: String
  public let logMonoTime: UInt64
  public let frameId: UInt32
  public let encodeId: UInt32
  public let segmentNum: Int32
  public let segmentId: UInt32
  public let segmentIdEncode: UInt32?
  public let timestampSof: UInt64?
  public let timestampEof: UInt64?
}

public struct LogAnalysisSummary: Codable, Sendable {
  public let schemaCommit: String
  public let clockField: String
  public let clockUnit: String
  public let eventCount: UInt64
  public let timestampCount: UInt64
  public let timestampRange: LogTimestampRange
  public let services: [LogServiceSummary]
}

public enum LogWorkerError: Error, LocalizedError, Sendable {
  case workerNotBundled
  case invalidInput(URL)
  case sourceChanged(URL)
  case outputTooLarge(UInt64)
  case workerFailed(status: Int32, detail: String)
  case invalidSummary(String)
  case launchFailed(String)

  public var errorDescription: String? {
    switch self {
    case .workerNotBundled:
      return "The RLOG decoder is not included in this app bundle. Rebuild the app with the bundled parser worker."
    case .invalidInput(let url):
      return "The selected log source is unavailable: \(url.path)"
    case .sourceChanged(let url):
      return "The log source changed while it was being parsed: \(url.path). Wait for the Segment to close or import a stable copy."
    case .outputTooLarge(let bytes):
      return "The parser returned an unexpectedly large summary (\(bytes) bytes)."
    case .workerFailed(let status, let detail):
      return "The parser exited with status \(status): \(detail)"
    case .invalidSummary(let detail):
      return "The parser returned an invalid summary: \(detail)"
    case .launchFailed(let detail):
      return "The parser could not be launched: \(detail)"
    }
  }
}

/// Runs the bundled, standalone Python parser. No system Python or Homebrew tool is used.
public struct LogWorkerClient: Sendable {
  public let workerURL: URL

  public init(workerURL: URL? = nil) throws {
    if let workerURL {
      guard FileManager.default.isExecutableFile(atPath: workerURL.path) else {
        throw LogWorkerError.workerNotBundled
      }
      self.workerURL = workerURL
      return
    }

    let bundledHelper = Bundle.main.bundleURL
      .appendingPathComponent("Contents", isDirectory: true)
      .appendingPathComponent("Helpers", isDirectory: true)
      .appendingPathComponent("comma-rlog-worker", isDirectory: false)
    guard FileManager.default.isExecutableFile(atPath: bundledHelper.path) else {
      throw LogWorkerError.workerNotBundled
    }
    self.workerURL = bundledHelper
  }

  public func analyze(sourceURL: URL, archiveMemberPath: String? = nil) async throws -> LogAnalysisSummary {
    let data = try await read(sourceURL: sourceURL, archiveMemberPath: archiveMemberPath, cameraIndex: false)
    do {
      return try JSONDecoder().decode(LogAnalysisSummary.self, from: data)
    } catch {
      throw LogWorkerError.invalidSummary(error.localizedDescription)
    }
  }

  public func cameraEncodeIndex(sourceURL: URL, archiveMemberPath: String? = nil) async throws -> [CameraEncodeIndexRecord] {
    let data = try await read(sourceURL: sourceURL, archiveMemberPath: archiveMemberPath, cameraIndex: true)
    let decoder = JSONDecoder()
    do {
      return try data.split(separator: 0x0A).map { try decoder.decode(CameraEncodeIndexRecord.self, from: Data($0)) }
    } catch {
      throw LogWorkerError.invalidSummary(error.localizedDescription)
    }
  }

  private func read(sourceURL: URL, archiveMemberPath: String?, cameraIndex: Bool) async throws -> Data {
    let workerURL = self.workerURL
    let control = LogWorkerProcessControl()
    return try await withTaskCancellationHandler {
      try await Task.detached(priority: .userInitiated) {
        try Self.run(workerURL: workerURL, sourceURL: sourceURL, archiveMemberPath: archiveMemberPath, cameraIndex: cameraIndex, control: control)
      }.value
    } onCancel: {
      control.cancel()
    }
  }

  private static func run(
    workerURL: URL,
    sourceURL: URL,
    archiveMemberPath: String?,
    cameraIndex: Bool,
    control: LogWorkerProcessControl
  ) throws -> Data {
    let source = sourceURL.standardizedFileURL
    guard FileManager.default.isReadableFile(atPath: source.path) else {
      throw LogWorkerError.invalidInput(source)
    }
    let sourceMetadataBefore = try LogSourceMetadata.read(source)

    let temporaryDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("comma-rlog-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
    let stdoutURL = temporaryDirectory.appendingPathComponent("summary.json")
    let stderrURL = temporaryDirectory.appendingPathComponent("diagnostic.txt")
    let cameraIndexURL = temporaryDirectory.appendingPathComponent("camera-index.ndjson")
    guard FileManager.default.createFile(atPath: stdoutURL.path, contents: nil),
          FileManager.default.createFile(atPath: stderrURL.path, contents: nil) else {
      throw LogWorkerError.launchFailed("Could not create temporary output files.")
    }

    let output = try FileHandle(forWritingTo: stdoutURL)
    let diagnostic = try FileHandle(forWritingTo: stderrURL)
    defer {
      try? output.close()
      try? diagnostic.close()
    }

    let process = Process()
    process.executableURL = workerURL
    if let archiveMemberPath {
      process.arguments = ["--archive", source.path, "--member", archiveMemberPath]
    } else {
      process.arguments = ["--input", source.path]
    }
    if cameraIndex { process.arguments?.append(contentsOf: ["--camera-index-output", cameraIndexURL.path]) }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = diagnostic
    control.attach(process)

    do {
      try process.run()
      if control.isCancelled { process.terminate() }
      process.waitUntilExit()
    } catch {
      throw LogWorkerError.launchFailed(error.localizedDescription)
    }

    if control.isCancelled { throw CancellationError() }

    let sourceMetadataAfter: LogSourceMetadata
    do {
      sourceMetadataAfter = try LogSourceMetadata.read(source)
    } catch {
      throw LogWorkerError.sourceChanged(source)
    }
    guard sourceMetadataBefore == sourceMetadataAfter else {
      throw LogWorkerError.sourceChanged(source)
    }

    try output.synchronize()
    try diagnostic.synchronize()
    let diagnosticAttributes = try FileManager.default.attributesOfItem(atPath: stderrURL.path)
    let diagnosticByteCount = (diagnosticAttributes[.size] as? NSNumber)?.uint64Value ?? 0
    let diagnosticReader = try FileHandle(forReadingFrom: stderrURL)
    if diagnosticByteCount > 8_192 {
      try diagnosticReader.seek(toOffset: diagnosticByteCount - 8_192)
    }
    let diagnosticData = try diagnosticReader.read(upToCount: 8_192) ?? Data()
    try diagnosticReader.close()
    let detail = String(decoding: diagnosticData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      throw LogWorkerError.workerFailed(status: process.terminationStatus, detail: detail)
    }
    let resultURL = cameraIndex ? cameraIndexURL : stdoutURL
    let outputAttributes = try FileManager.default.attributesOfItem(atPath: resultURL.path)
    let outputByteCount = (outputAttributes[.size] as? NSNumber)?.uint64Value ?? 0
    let outputLimit: UInt64 = cameraIndex ? 8 * 1_048_576 : 1_048_576
    guard outputByteCount <= outputLimit else { throw LogWorkerError.outputTooLarge(outputByteCount) }
    return try Data(contentsOf: resultURL)
  }
}

private struct LogSourceMetadata: Equatable {
  let byteCount: UInt64?
  let modificationDate: Date?
  let systemNumber: UInt64?
  let systemFileNumber: UInt64?

  static func read(_ url: URL) throws -> LogSourceMetadata {
    let attributes: [FileAttributeKey: Any]
    do {
      attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    } catch {
      throw LogWorkerError.invalidInput(url)
    }
    guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
      throw LogWorkerError.invalidInput(url)
    }
    return LogSourceMetadata(
      byteCount: (attributes[.size] as? NSNumber)?.uint64Value,
      modificationDate: attributes[.modificationDate] as? Date,
      systemNumber: (attributes[.systemNumber] as? NSNumber)?.uint64Value,
      systemFileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
    )
  }
}

private final class LogWorkerProcessControl: @unchecked Sendable {
  private let lock = NSLock()
  private var child: Process?
  private var cancelled = false

  var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  func attach(_ process: Process) {
    lock.lock()
    child = process
    lock.unlock()
  }

  func cancel() {
    lock.lock()
    cancelled = true
    let runningChild = child?.isRunning == true ? child : nil
    lock.unlock()
    runningChild?.terminate()
  }
}
