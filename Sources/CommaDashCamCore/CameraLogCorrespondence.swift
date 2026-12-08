import Foundation

/// Identity written by the camera/log pipeline. Frame numbers are identifiers only and never act as clocks.
public struct CameraFrameIdentity: Codable, Hashable, Sendable {
  public let stream: String
  public let segmentKey: String
  public let frameID: UInt64

  public init(stream: String, segmentKey: String, frameID: UInt64) {
    self.stream = stream
    self.segmentKey = segmentKey
    self.frameID = frameID
  }
}

/// A timestamped log event that explicitly refers to a camera frame.
public struct CameraFrameLogReference: Codable, Hashable, Sendable {
  public let identity: CameraFrameIdentity
  public let eventTimestamp: RawTimelineTimestamp
  public let sourceField: String

  public init(identity: CameraFrameIdentity, eventTimestamp: RawTimelineTimestamp, sourceField: String) {
    self.identity = identity
    self.eventTimestamp = eventTimestamp
    self.sourceField = sourceField
  }
}

extension CameraEncodeIndexRecord {
  /// A log-side reference. The decoder must independently identify the corresponding encoded sample.
  public func logReference() -> CameraFrameLogReference? {
    guard segmentNum >= 0, let timestamp = Int64(exactly: logMonoTime) else { return nil }
    return CameraFrameLogReference(
      identity: CameraFrameIdentity(stream: service, segmentKey: String(segmentNum), frameID: UInt64(frameId)),
      eventTimestamp: RawTimelineTimestamp(
        value: timestamp, unit: .nanoseconds, domain: .eventLogMonotonic, sourceField: "Event.logMonoTime"
      ),
      sourceField: "Event.\(service).frameId"
    )
  }
}

/// A camera frame with a timestamp extracted from camera metadata or its encoded sample.
public struct CameraFrameTimestamp: Codable, Hashable, Sendable {
  public let identity: CameraFrameIdentity
  public let timestamp: RawTimelineTimestamp
  public let sourceField: String

  public init(identity: CameraFrameIdentity, timestamp: RawTimelineTimestamp, sourceField: String) {
    self.identity = identity
    self.timestamp = timestamp
    self.sourceField = sourceField
  }
}

public struct CameraLogFrameMatch: Codable, Hashable, Sendable {
  public let identity: CameraFrameIdentity
  public let logTimestamp: RawTimelineTimestamp
  public let logField: String
  public let cameraTimestamp: RawTimelineTimestamp?
  public let cameraField: String?
  public let evidence: TimelineMappingEvidence
}

public struct CameraLogTimelineResult: Codable, Sendable {
  public let matches: [CameraLogFrameMatch]
  public let unmatchedLogReferences: Int
  public let unmatchedCameraFrames: Int
  public let ambiguousLogIdentities: [CameraFrameIdentity]
  public let ambiguousCameraIdentities: [CameraFrameIdentity]
}

/// Pairs only exact frame identities. It never turns a frame number into elapsed time.
public enum CameraLogTimelineMapper {
  public static func match(
    logReferences: [CameraFrameLogReference],
    cameraFrames: [CameraFrameTimestamp]
  ) -> CameraLogTimelineResult {
    let logsByIdentity = Dictionary(grouping: logReferences, by: \.identity)
    let camerasByIdentity = Dictionary(grouping: cameraFrames, by: \.identity)
    let ambiguousLogs = logsByIdentity.filter { $0.value.count > 1 }.map(\.key).sorted(by: identityOrder)
    let ambiguousCameras = camerasByIdentity.filter { $0.value.count > 1 }.map(\.key).sorted(by: identityOrder)
    let ambiguousLogSet = Set(ambiguousLogs)
    let ambiguousCameraSet = Set(ambiguousCameras)

    let matches = logsByIdentity.keys.sorted(by: identityOrder).compactMap { identity -> CameraLogFrameMatch? in
      guard !ambiguousLogSet.contains(identity),
            let log = logsByIdentity[identity]?.first,
            !ambiguousCameraSet.contains(identity) else { return nil }
      let camera = camerasByIdentity[identity]?.first
      return CameraLogFrameMatch(
        identity: identity,
        logTimestamp: log.eventTimestamp,
        logField: log.sourceField,
        cameraTimestamp: camera?.timestamp,
        cameraField: camera?.sourceField,
        evidence: .matchingFrameIdentifier(field: log.sourceField)
      )
    }

    let resolvedLogCount = matches.count
    let resolvedCameraCount = Set(matches.compactMap { match in
      camerasByIdentity[match.identity]?.isEmpty == false ? match.identity : nil
    }).count
    return CameraLogTimelineResult(
      matches: matches,
      unmatchedLogReferences: logReferences.count - resolvedLogCount,
      unmatchedCameraFrames: cameraFrames.count - resolvedCameraCount,
      ambiguousLogIdentities: ambiguousLogs,
      ambiguousCameraIdentities: ambiguousCameras
    )
  }

  private static func identityOrder(_ lhs: CameraFrameIdentity, _ rhs: CameraFrameIdentity) -> Bool {
    if lhs.stream != rhs.stream { return lhs.stream < rhs.stream }
    if lhs.segmentKey != rhs.segmentKey { return lhs.segmentKey < rhs.segmentKey }
    return lhs.frameID < rhs.frameID
  }
}
