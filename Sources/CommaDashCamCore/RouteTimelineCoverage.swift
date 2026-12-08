import Foundation

/// The observed timestamp extent for one segment's decoded log stream.
/// These values must come from the segment itself; the builder never infers a segment duration.
public struct RouteSegmentClockSummary: Sendable {
  public let segmentID: SegmentID
  public let sourceSegmentKey: String?
  public let minimum: RawTimelineTimestamp
  public let maximum: RawTimelineTimestamp
  public let eventCount: UInt64?

  public init(
    segmentID: SegmentID,
    sourceSegmentKey: String? = nil,
    minimum: RawTimelineTimestamp,
    maximum: RawTimelineTimestamp,
    eventCount: UInt64? = nil
  ) {
    self.segmentID = segmentID
    self.sourceSegmentKey = sourceSegmentKey
    self.minimum = minimum
    self.maximum = maximum
    self.eventCount = eventCount
  }

  /// Convenience initializer for `LogAnalysisSummary.timestampRange` when the parser has
  /// reported its `clockField` and `clockUnit` alongside the range.
  public init(
    segmentID: SegmentID,
    sourceSegmentKey: String? = nil,
    timestampRange: LogTimestampRange,
    clockField: String,
    clockUnit: String,
    eventCount: UInt64? = nil
  ) throws {
    guard let lower = timestampRange.min, let upper = timestampRange.max else {
      throw RouteTimelineCoverageError.incompleteRange(segmentID)
    }
    let unit: TimestampUnit
    switch clockUnit.lowercased() {
    case "nanosecond", "nanoseconds", "ns": unit = .nanoseconds
    case "microsecond", "microseconds", "us", "µs": unit = .microseconds
    case "millisecond", "milliseconds", "ms": unit = .milliseconds
    default: throw RouteTimelineCoverageError.unsupportedUnit(clockUnit)
    }
    let minimum = RawTimelineTimestamp(
      value: lower,
      unit: unit,
      domain: .eventLogMonotonic,
      meaning: .published,
      sourceField: clockField
    )
    let maximum = RawTimelineTimestamp(
      value: upper,
      unit: unit,
      domain: .eventLogMonotonic,
      meaning: .published,
      sourceField: clockField
    )
    self.init(
      segmentID: segmentID,
      sourceSegmentKey: sourceSegmentKey,
      minimum: minimum,
      maximum: maximum,
      eventCount: eventCount
    )
  }
}

/// A segment's measured log coverage mapped onto the route-relative playback coordinate.
public struct RouteSegmentTimelineCoverage: Codable, Hashable, Sendable {
  public let segmentID: SegmentID
  public let sourceSegmentKey: String?
  public let sourceStart: RawTimelineTimestamp
  public let sourceEnd: RawTimelineTimestamp
  public let routeStart: RouteTimelineTime
  public let routeEnd: RouteTimelineTime
  public let eventCount: UInt64?
}

/// A real gap between observed event-log ranges. The interval is expressed using the
/// source clock and route coordinate; no segment duration is synthesized to fill it.
public struct RouteTimelineGap: Codable, Hashable, Sendable {
  public let precedingSegmentID: SegmentID
  public let followingSegmentID: SegmentID
  public let sourceStart: RawTimelineTimestamp
  public let sourceEnd: RawTimelineTimestamp
  public let routeStart: RouteTimelineTime
  public let routeEnd: RouteTimelineTime

  public var durationNanoseconds: Int64 { routeEnd.nanoseconds - routeStart.nanoseconds }
}

public struct RouteTimelineCoverage: Sendable {
  public let timeline: CanonicalRouteTimeline
  public let segments: [RouteSegmentTimelineCoverage]
  public let gaps: [RouteTimelineGap]
  /// Segment extents can overlap while sharing a monotonic source clock. They remain
  /// independently represented; neither interval is trimmed and no gap is inferred.
  public let overlaps: [RouteTimelineOverlap]

  /// Map a measured Event.logMonoTime only within the selected Segment bounds.
  public func routeTime(forLogMonoTime nanoseconds: UInt64, segmentID: SegmentID) -> RouteTimelineTime? {
    guard let timestamp = Int64(exactly: nanoseconds),
          let segment = segments.first(where: { $0.segmentID == segmentID }),
          segment.sourceStart.sourceField == "Event.logMonoTime",
          segment.sourceStart.unit == .nanoseconds,
          segment.sourceEnd.unit == .nanoseconds,
          segment.sourceStart.value <= timestamp && timestamp <= segment.sourceEnd.value else { return nil }
    let (delta, deltaOverflow) = timestamp.subtractingReportingOverflow(segment.sourceStart.value)
    let (value, valueOverflow) = segment.routeStart.nanoseconds.addingReportingOverflow(delta)
    guard !deltaOverflow, !valueOverflow, value <= segment.routeEnd.nanoseconds else { return nil }
    return RouteTimelineTime(nanoseconds: value)
  }
}

public struct RouteTimelineOverlap: Codable, Hashable, Sendable {
  public let precedingSegmentID: SegmentID
  public let followingSegmentID: SegmentID
  public let overlapStart: RouteTimelineTime
  public let overlapEnd: RouteTimelineTime
}

public enum RouteTimelineCoverageError: Error, LocalizedError, Sendable {
  case noSegments
  case incompleteRange(SegmentID)
  case invalidRange(SegmentID)
  case incompatibleClock(SegmentID)
  case unsupportedUnit(String)
  case timestampOverflow(SegmentID)
  case clockReset(previous: SegmentID, next: SegmentID)

  public var errorDescription: String? {
    switch self {
    case .noSegments:
      return "No segment log timestamp summaries were provided."
    case .incompleteRange(let segment):
      return "Segment \(segment) has no complete log timestamp range."
    case .invalidRange(let segment):
      return "Segment \(segment) has a reversed or negative log timestamp range."
    case .incompatibleClock(let segment):
      return "Segment \(segment) uses a different log clock from the other segments."
    case .unsupportedUnit(let unit):
      return "The log timestamp unit '\(unit)' cannot be converted to nanoseconds safely."
    case .timestampOverflow(let segment):
      return "Segment \(segment) timestamps exceed the supported route coordinate range."
    case .clockReset(let previous, let next):
      return "The log clock resets between segments \(previous) and \(next); route coordinates are ambiguous."
    }
  }
}

/// Builds a route coordinate from each segment's measured `Event.logMonoTime` bounds.
/// Input order must be the Route's known segment order. Decreasing starts reject mapping
/// as a clock reset; monotonic overlapping extents are preserved and reported separately.
public enum RouteTimelineCoverageBuilder {
  public static func build(
    routeID: RouteID,
    segments summaries: [RouteSegmentClockSummary]
  ) throws -> RouteTimelineCoverage {
    guard !summaries.isEmpty else { throw RouteTimelineCoverageError.noSegments }

    let normalized = try summaries.map(normalize)
    for index in normalized.indices {
      guard normalized[index].start >= 0, normalized[index].end >= normalized[index].start else {
        throw RouteTimelineCoverageError.invalidRange(normalized[index].summary.segmentID)
      }
      if index > 0 {
        let previous = normalized[index - 1]
        let current = normalized[index]
        guard previous.domain == current.domain,
              previous.sourceField == current.sourceField else {
          throw RouteTimelineCoverageError.incompatibleClock(current.summary.segmentID)
        }
        if current.start < previous.start {
          throw RouteTimelineCoverageError.clockReset(
            previous: previous.summary.segmentID,
            next: current.summary.segmentID
          )
        }
      }
    }

    let origin = normalized[0].start
    var coverage: [RouteSegmentTimelineCoverage] = []
    var gaps: [RouteTimelineGap] = []
    var overlaps: [RouteTimelineOverlap] = []
    for index in normalized.indices {
      let current = normalized[index]
      let routeStart = try routeOffset(current.start, origin: origin, segmentID: current.summary.segmentID)
      let routeEnd = try routeOffset(current.end, origin: origin, segmentID: current.summary.segmentID)
      coverage.append(RouteSegmentTimelineCoverage(
        segmentID: current.summary.segmentID,
        sourceSegmentKey: current.summary.sourceSegmentKey,
        sourceStart: current.summary.minimum,
        sourceEnd: current.summary.maximum,
        routeStart: RouteTimelineTime(nanoseconds: routeStart),
        routeEnd: RouteTimelineTime(nanoseconds: routeEnd),
        eventCount: current.summary.eventCount
      ))

      if index > 0 {
        let previousIndices = 0..<index
        let priorMaximumIndex = previousIndices.max { normalized[$0].end < normalized[$1].end }!
        let priorMaximum = normalized[priorMaximumIndex]
        if current.start > priorMaximum.end {
          let previousRouteEnd = try routeOffset(priorMaximum.end, origin: origin, segmentID: priorMaximum.summary.segmentID)
          gaps.append(RouteTimelineGap(
            precedingSegmentID: priorMaximum.summary.segmentID,
            followingSegmentID: current.summary.segmentID,
            sourceStart: priorMaximum.summary.maximum,
            sourceEnd: current.summary.minimum,
            routeStart: RouteTimelineTime(nanoseconds: previousRouteEnd),
            routeEnd: RouteTimelineTime(nanoseconds: routeStart)
          ))
        } else {
          for previous in normalized[..<index] where previous.end >= current.start {
            let overlapStart = routeStart
            let overlapEnd = try routeOffset(min(previous.end, current.end), origin: origin, segmentID: current.summary.segmentID)
            overlaps.append(RouteTimelineOverlap(
              precedingSegmentID: previous.summary.segmentID,
              followingSegmentID: current.summary.segmentID,
              overlapStart: RouteTimelineTime(nanoseconds: overlapStart),
              overlapEnd: RouteTimelineTime(nanoseconds: overlapEnd)
            ))
          }
        }
      }
    }

    let finalEnd = coverage.map(\.routeEnd.nanoseconds).max() ?? 0
    return RouteTimelineCoverage(
      timeline: CanonicalRouteTimeline(routeID: routeID, durationNanoseconds: finalEnd),
      segments: coverage,
      gaps: gaps,
      overlaps: overlaps
    )
  }

  private struct NormalizedRange {
    let summary: RouteSegmentClockSummary
    let start: Int64
    let end: Int64
    let domain: TimelineClockDomain
    let sourceField: String?
  }

  private static func normalize(_ summary: RouteSegmentClockSummary) throws -> NormalizedRange {
    guard summary.minimum.unit == summary.maximum.unit,
          summary.minimum.domain == summary.maximum.domain,
          summary.minimum.sourceField == summary.maximum.sourceField,
          summary.minimum.domain == .eventLogMonotonic else {
      throw RouteTimelineCoverageError.incompatibleClock(summary.segmentID)
    }
    let multiplier: Int64
    switch summary.minimum.unit {
    case .nanoseconds: multiplier = 1
    case .microseconds: multiplier = 1_000
    case .milliseconds: multiplier = 1_000_000
    case .ticks, .unknown: throw RouteTimelineCoverageError.unsupportedUnit(summary.minimum.unit.rawValue)
    }
    let (start, startOverflow) = summary.minimum.value.multipliedReportingOverflow(by: multiplier)
    let (end, endOverflow) = summary.maximum.value.multipliedReportingOverflow(by: multiplier)
    guard !startOverflow, !endOverflow else {
      throw RouteTimelineCoverageError.timestampOverflow(summary.segmentID)
    }
    return NormalizedRange(
      summary: summary,
      start: start,
      end: end,
      domain: summary.minimum.domain,
      sourceField: summary.minimum.sourceField
    )
  }

  private static func routeOffset(_ value: Int64, origin: Int64, segmentID: SegmentID) throws -> Int64 {
    let (offset, overflow) = value.subtractingReportingOverflow(origin)
    guard !overflow, offset >= 0 else { throw RouteTimelineCoverageError.timestampOverflow(segmentID) }
    return offset
  }
}
