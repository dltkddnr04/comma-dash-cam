import Foundation

public struct LogServiceSummary: Codable, Identifiable, Sendable {
  public var id: String { name }
  public let name: String
  public let count: UInt64
  /// Raw `Event.logMonoTime` values from the first events for this service.
  public let timestampSamples: [Int64]
}

public struct LogScalarSample: Decodable, Sendable {
  public let logMonoTime: UInt64
  public let value: Double?
  public let valid: Bool
  public let csvValue: String?

  private enum CodingKeys: String, CodingKey { case logMonoTime, value, valid }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    logMonoTime = try values.decode(UInt64.self, forKey: .logMonoTime)
    valid = try values.decode(Bool.self, forKey: .valid)
    if let boolean = try? values.decode(Bool.self, forKey: .value) {
      value = boolean ? 1 : 0
      csvValue = boolean ? "true" : "false"
    } else if let integer = try? values.decode(Int64.self, forKey: .value) {
      value = Double(integer)
      csvValue = String(integer)
    } else if let integer = try? values.decode(UInt64.self, forKey: .value) {
      value = Double(integer)
      csvValue = String(integer)
    } else {
      value = try values.decodeIfPresent(Double.self, forKey: .value)
      csvValue = value.map { String($0) }
    }
  }
}

public struct RouteGPSFix: Decodable, Sendable {
  public let service: String
  public let logMonoTime: UInt64
  public let unixTimestampMillis: Int64
  public let latitude: Double
  public let longitude: Double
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
    let data = try await read(sourceURL: sourceURL, archiveMemberPath: archiveMemberPath, output: .summary)
    do {
      return try JSONDecoder().decode(LogAnalysisSummary.self, from: data)
    } catch {
      throw LogWorkerError.invalidSummary(error.localizedDescription)
    }
  }

  public func cameraEncodeIndex(sourceURL: URL, archiveMemberPath: String? = nil) async throws -> [CameraEncodeIndexRecord] {
    let data = try await read(sourceURL: sourceURL, archiveMemberPath: archiveMemberPath, output: .cameraIndex)
    let decoder = JSONDecoder()
    do {
      return try data.split(separator: 0x0A).map { try decoder.decode(CameraEncodeIndexRecord.self, from: Data($0)) }
    } catch {
      throw LogWorkerError.invalidSummary(error.localizedDescription)
    }
  }

  public func gpsSamples(sourceURL: URL, archiveMemberPath: String? = nil) async throws -> [RouteGPSFix] {
    let data = try await read(sourceURL: sourceURL, archiveMemberPath: archiveMemberPath, output: .gps)
    let decoder = JSONDecoder()
    return try data.split(separator: 0x0A).map { try decoder.decode(RouteGPSFix.self, from: Data($0)) }
  }

  public func signalSamples(path: String, sourceURL: URL, archiveMemberPath: String? = nil) async throws -> [LogScalarSample] {
    let data = try await read(sourceURL: sourceURL, archiveMemberPath: archiveMemberPath, output: .signal(path))
    return try await Task.detached(priority: .userInitiated) {
      let decoder = JSONDecoder()
      return try data.split(separator: 0x0A).map { try decoder.decode(LogScalarSample.self, from: Data($0)) }
    }.value
  }

  private enum WorkerOutput: Sendable {
    case summary, cameraIndex, gps
    case signal(String)

    func arguments(outputPath: String) -> [String] {
      switch self {
      case .summary: []
      case .cameraIndex: ["--camera-index-output", outputPath]
      case .gps: ["--gps-output", outputPath]
      case .signal(let path): ["--signal-path=\(path)", "--signal-output", outputPath]
      }
    }

    var isSummary: Bool {
      if case .summary = self { return true }
      return false
    }
  }

  private func read(sourceURL: URL, archiveMemberPath: String?, output: WorkerOutput) async throws -> Data {
    let workerURL = self.workerURL
    let control = LogWorkerProcessControl()
    return try await withTaskCancellationHandler {
      try await Task.detached(priority: .userInitiated) {
        try Self.run(workerURL: workerURL, sourceURL: sourceURL, archiveMemberPath: archiveMemberPath, output: output, control: control)
      }.value
    } onCancel: {
      control.cancel()
    }
  }

  private static func run(
    workerURL: URL,
    sourceURL: URL,
    archiveMemberPath: String?,
    output: WorkerOutput,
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
    let indexURL = temporaryDirectory.appendingPathComponent("index.ndjson")
    guard FileManager.default.createFile(atPath: stdoutURL.path, contents: nil),
          FileManager.default.createFile(atPath: stderrURL.path, contents: nil) else {
      throw LogWorkerError.launchFailed("Could not create temporary output files.")
    }

    let stdout = try FileHandle(forWritingTo: stdoutURL)
    let diagnostic = try FileHandle(forWritingTo: stderrURL)
    defer {
      try? stdout.close()
      try? diagnostic.close()
    }

    let process = Process()
    process.executableURL = workerURL
    if let archiveMemberPath {
      process.arguments = ["--archive", source.path, "--member", archiveMemberPath]
    } else {
      process.arguments = ["--input", source.path]
    }
    process.arguments?.append(contentsOf: output.arguments(outputPath: indexURL.path))
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = stdout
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

    try stdout.synchronize()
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
    let resultURL = output.isSummary ? stdoutURL : indexURL
    let outputAttributes = try FileManager.default.attributesOfItem(atPath: resultURL.path)
    let outputByteCount = (outputAttributes[.size] as? NSNumber)?.uint64Value ?? 0
    let outputLimit: UInt64 = output.isSummary ? 1_048_576 : 8 * 1_048_576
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
