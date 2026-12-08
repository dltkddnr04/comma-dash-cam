import Foundation

public struct QCameraTimingReport: Sendable {
  public let packetCount: Int
  public let indexCount: Int
  public let matchedCount: Int
  public let discontinuityCount: Int
  public let maximumAbsoluteResidualNanoseconds: Double?
  public let firstMatchedLogMonoTime: UInt64?
  public let lastMatchedLogMonoTime: UInt64?
  fileprivate let observations: [QCameraTimingObservation]
  fileprivate let transportSamples: [MPEGTSVideoPTSReader.Sample]
  fileprivate let videoFingerprint: VideoFingerprint
}

fileprivate struct QCameraTimingObservation: Sendable {
  let transportTick: Int64
  let frameID: UInt32
  let cameraEOF: UInt64
  let logMonoTime: UInt64
}

fileprivate struct VideoFingerprint: Equatable, Sendable {
  let url: URL
  let size: Int
  let modifiedAt: Date?

  static func read(_ source: URL, maximumBytes: Int) throws -> Self {
    let url = URL(fileURLWithPath: source.standardizedFileURL.path)
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
    guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= maximumBytes else {
      throw CocoaError(.fileReadTooLarge)
    }
    return Self(url: url, size: size, modifiedAt: values.contentModificationDate)
  }
}

public struct QCameraPlaybackAnchor: Sendable {
  public let mediaPresentationTicks: Int64
  public let frameID: UInt32
  public let cameraEOF: UInt64
  public let logMonoTime: UInt64

  public var mediaSeconds: Double { Double(mediaPresentationTicks) / 90_000 }
}

public struct QCameraPlaybackMapping: Sendable {
  public let anchors: [QCameraPlaybackAnchor]
  public let maximumAbsoluteResidualNanoseconds: Double
  public var matchedFrameCount: Int { anchors.count }
  public var firstMediaSeconds: Double { anchors.first?.mediaSeconds ?? 0 }
  public var lastMediaSeconds: Double { anchors.last?.mediaSeconds ?? 0 }

  /// Picks the latest verified presented frame inside the measured interval.
  /// Do not extend a frame's clock indefinitely through holes in the source.
  public func anchor(atMediaSeconds seconds: Double) -> QCameraPlaybackAnchor? {
    guard seconds.isFinite, seconds >= firstMediaSeconds, seconds <= lastMediaSeconds,
          !anchors.isEmpty else { return nil }
    var low = 0
    var high = anchors.count
    while low < high {
      let middle = low + (high - low) / 2
      if anchors[middle].mediaSeconds <= seconds {
        low = middle + 1
      } else {
        high = middle
      }
    }
    guard low > 0 else { return nil }
    let frame = anchors[low - 1]
    if low < anchors.count, anchors[low].mediaSeconds - frame.mediaSeconds > 0.25,
       seconds - frame.mediaSeconds > 0.05 { return nil }
    return frame
  }
}

public enum QCameraTimingInspection {
  private static let maximumVideoBytes = 128 * 1024 * 1024

  /// Establishes frame anchors only after the complete decoded track passes validation.
  public static func verifyMediaClock(videoURL: URL, report: QCameraTimingReport) async throws -> QCameraPlaybackMapping {
    guard report.packetCount >= 2, report.matchedCount == report.packetCount,
          report.discontinuityCount == 0 else {
      throw MappingError.incompletePacketEvidence
    }
    guard try VideoFingerprint.read(videoURL, maximumBytes: maximumVideoBytes) == report.videoFingerprint else {
      throw LogWorkerError.sourceChanged(videoURL)
    }
    let clock = try await QCameraMediaClock.verify(videoURL: videoURL, transportSamples: report.transportSamples)
    guard try VideoFingerprint.read(videoURL, maximumBytes: maximumVideoBytes) == report.videoFingerprint else {
      throw LogWorkerError.sourceChanged(videoURL)
    }
    let observations = report.observations.sorted { $0.transportTick < $1.transportTick }
    guard clock.mediaPresentationTicks.count == observations.count else {
      throw MappingError.incompletePacketEvidence
    }
    let anchors = zip(clock.mediaPresentationTicks, observations).map { time, observation in
      QCameraPlaybackAnchor(mediaPresentationTicks: time, frameID: observation.frameID,
                            cameraEOF: observation.cameraEOF, logMonoTime: observation.logMonoTime)
    }
    // The media and log comparisons are sequential stages. Add the two residual bounds.
    let residual = Double(clock.maximumResidualTicks) * 1_000_000_000 / 90_000
      + (report.maximumAbsoluteResidualNanoseconds ?? 0)
    return QCameraPlaybackMapping(anchors: anchors, maximumAbsoluteResidualNanoseconds: residual)
  }

  private enum MappingError: LocalizedError {
    case incompletePacketEvidence

    var errorDescription: String? {
      "A complete, unambiguous packet-to-log match without transport discontinuities is required."
    }
  }
  /// Compares raw transport timestamps and the selected segment's encoder metadata.
  /// The result does not map AVFoundation presentation time.
  public static func inspect(
    videoURL: URL, logURL: URL, archiveMemberPath: String? = nil,
    segmentNumber: Int32, worker: LogWorkerClient? = nil
  ) async throws -> QCameraTimingReport {
    let worker = try worker ?? LogWorkerClient()
    let fingerprint = try VideoFingerprint.read(videoURL, maximumBytes: maximumVideoBytes)
    async let index = worker.cameraEncodeIndex(sourceURL: logURL, archiveMemberPath: archiveMemberPath)
    let packetTask = Task.detached(priority: .userInitiated) {
      try MPEGTSVideoPTSReader.read(url: videoURL)
    }
    let packetReport = try await withTaskCancellationHandler {
      try await packetTask.value
    } onCancel: {
      packetTask.cancel()
    }
    guard try VideoFingerprint.read(videoURL, maximumBytes: maximumVideoBytes) == fingerprint else {
      throw LogWorkerError.sourceChanged(videoURL)
    }
    guard packetReport.videoPIDs.count == 1 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let records = try await index.filter { $0.service == "qNarrowRoadEncodeIdx" && $0.segmentNum == segmentNumber }
    try Task.checkCancellation()
    let ticks = packetReport.samples.map { Int64($0.rawPTS33) }
    let matched = QCameraPacketClock.match(presentationTicks: ticks, segmentNumber: segmentNumber, records: records)
    var first: UInt64?
    var last: UInt64?
    var maxResidual: Double?
    var observations: [QCameraTimingObservation] = []
    for (packet, match) in zip(packetReport.samples, matched) {
      guard let match, let eof = match.timestampEof,
            let residual = QCameraPacketClock.residualNanoseconds(presentationTick: Int64(packet.rawPTS33), timestampEOF: eof) else { continue }
      observations.append(QCameraTimingObservation(
        transportTick: packet.unwrappedPTS90k, frameID: match.frameId,
        cameraEOF: eof, logMonoTime: match.logMonoTime
      ))
      first = min(first ?? match.logMonoTime, match.logMonoTime)
      last = max(last ?? match.logMonoTime, match.logMonoTime)
      maxResidual = max(maxResidual ?? 0, abs(residual))
    }
    return QCameraTimingReport(
      packetCount: ticks.count, indexCount: records.count, matchedCount: observations.count,
      discontinuityCount: packetReport.samples.filter(\.discontinuityBefore).count,
      maximumAbsoluteResidualNanoseconds: maxResidual,
      firstMatchedLogMonoTime: first, lastMatchedLogMonoTime: last,
      observations: observations, transportSamples: packetReport.samples, videoFingerprint: fingerprint
    )
  }
}
