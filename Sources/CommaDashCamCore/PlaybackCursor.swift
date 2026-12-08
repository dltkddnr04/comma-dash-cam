import Foundation

public enum PlaybackStatus: String, Codable, Sendable {
  case paused
  case playing
}

/// One Route-scoped playhead shared by every preview and data panel.
/// A renderer advances it from its chosen clock; panels must observe this cursor instead of owning clocks.
public actor PlaybackCursor {
  public nonisolated let routeID: RouteID
  private let durationNanoseconds: Int64?
  private var time: RouteTimelineTime
  private var status: PlaybackStatus
  private var rate: Double

  public init(routeID: RouteID, durationNanoseconds: Int64? = nil, initialTime: RouteTimelineTime = .zero) {
    self.routeID = routeID
    self.durationNanoseconds = durationNanoseconds.map { max(0, $0) }
    let maximum = durationNanoseconds.map { max(0, $0) }
    let start = max(0, initialTime.nanoseconds)
    self.time = RouteTimelineTime(nanoseconds: maximum.map { min(start, $0) } ?? start)
    self.status = .paused
    self.rate = 1.0
  }

  public func snapshot() -> PlaybackCursorSnapshot {
    PlaybackCursorSnapshot(routeID: routeID, time: time, status: status, rate: rate, durationNanoseconds: durationNanoseconds)
  }

  public func play() { status = .playing }
  public func pause() { status = .paused }

  public func setRate(_ value: Double) throws {
    guard value.isFinite, value > 0 else { throw PlaybackCursorError.invalidRate }
    rate = value
  }

  /// Set the single shared playhead. Values beyond a known Route duration are clamped.
  public func seek(to requested: RouteTimelineTime) {
    let nonnegative = max(0, requested.nanoseconds)
    let bounded = durationNanoseconds.map { min(nonnegative, $0) } ?? nonnegative
    time = RouteTimelineTime(nanoseconds: bounded)
  }

  /// Called by the playback scheduler with elapsed wall-clock nanoseconds. No panel owns a separate timer.
  public func advance(wallClockNanoseconds: UInt64) {
    guard status == .playing, wallClockNanoseconds > 0 else { return }
    let scaled = Double(wallClockNanoseconds) * rate
    let delta = scaled >= Double(Int64.max) ? Int64.max : Int64(scaled.rounded())
    let (sum, overflow) = time.nanoseconds.addingReportingOverflow(delta)
    let next = overflow ? Int64.max : sum
    if let durationNanoseconds, next >= durationNanoseconds {
      time = RouteTimelineTime(nanoseconds: durationNanoseconds)
      status = .paused
    } else {
      time = RouteTimelineTime(nanoseconds: next)
    }
  }
}

public struct PlaybackCursorSnapshot: Codable, Sendable {
  public let routeID: RouteID
  public let time: RouteTimelineTime
  public let status: PlaybackStatus
  public let rate: Double
  public let durationNanoseconds: Int64?
}

public enum PlaybackCursorError: Error, LocalizedError, Sendable {
  case invalidRate
  public var errorDescription: String? { "Playback rate must be a finite positive number." }
}
