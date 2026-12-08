import Foundation

/// Clock a raw timestamp came from. Values from different domains are never comparable without an explicit correspondence.
public enum TimelineClockDomain: Codable, Hashable, Sendable {
  case eventLogMonotonic
  case sensorNative(service: String?)
  case cameraAcquisition(stream: String?)
  case cameraEncoding(stream: String?)
  case utc
  case routeRelative
  case other(String)
}

public enum TimelineTimestampMeaning: String, Codable, Sendable {
  case measured
  case published
  case received
  case acquired
  case encoded
  case routeCoordinate
  case unknown
}

/// Unit and provenance are retained even when their interpretation is not yet known.
public struct RawTimelineTimestamp: Codable, Hashable, Sendable {
  public let value: Int64
  public let unit: TimestampUnit
  public let domain: TimelineClockDomain
  public let meaning: TimelineTimestampMeaning
  /// Identifies the source field (for example `Event.logMonoTime`) without rewriting its value.
  public let sourceField: String?

  public init(
    value: Int64,
    unit: TimestampUnit,
    domain: TimelineClockDomain,
    meaning: TimelineTimestampMeaning = .unknown,
    sourceField: String? = nil
  ) {
    self.value = value
    self.unit = unit
    self.domain = domain
    self.meaning = meaning
    self.sourceField = sourceField
  }
}

public enum TimestampUnit: String, Codable, Sendable {
  case nanoseconds
  case microseconds
  case milliseconds
  case ticks
  case unknown
}

/// Product playback coordinate. Its unit is always nanoseconds from the Route origin.
/// This coordinate does not assert that a source clock has been synchronized to it.
public struct RouteTimelineTime: Codable, Hashable, Comparable, Sendable {
  public let nanoseconds: Int64

  public init(nanoseconds: Int64) { self.nanoseconds = nanoseconds }

  public static let zero = RouteTimelineTime(nanoseconds: 0)
  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.nanoseconds < rhs.nanoseconds }
}

public enum TimelineMappingEvidence: Codable, Hashable, Sendable {
  case explicitMetadata(field: String)
  case matchingFrameIdentifier(field: String)
  case measuredSignalCorrelation(method: String)
  case userPlacedAnchor
  case unresolved(reason: String)
}

/// A single recorded correspondence; the core does not interpolate or extrapolate between records.
public struct TimelineCorrespondence: Codable, Hashable, Sendable {
  public let source: RawTimelineTimestamp
  public let routeTime: RouteTimelineTime
  /// Absolute uncertainty bound in nanoseconds when known; nil means unknown, not zero.
  public let uncertaintyNanoseconds: UInt64?
  public let evidence: TimelineMappingEvidence

  public init(
    source: RawTimelineTimestamp,
    routeTime: RouteTimelineTime,
    uncertaintyNanoseconds: UInt64?,
    evidence: TimelineMappingEvidence
  ) {
    self.source = source
    self.routeTime = routeTime
    self.uncertaintyNanoseconds = uncertaintyNanoseconds
    self.evidence = evidence
  }
}

/// Canonical shared timeline metadata for one Route. Source timestamps remain lossless and separate.
public struct CanonicalRouteTimeline: Codable, Sendable {
  public let routeID: RouteID
  public let durationNanoseconds: Int64?
  public let correspondences: [TimelineCorrespondence]

  public init(routeID: RouteID, durationNanoseconds: Int64? = nil, correspondences: [TimelineCorrespondence] = []) {
    self.routeID = routeID
    self.durationNanoseconds = durationNanoseconds.map { max(0, $0) }
    self.correspondences = correspondences
  }
}
