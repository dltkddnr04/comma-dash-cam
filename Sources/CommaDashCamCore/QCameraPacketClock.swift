/// Matches original MPEG-TS presentation timestamps at 90 kHz to logged frame EOF times.
/// Supply original packet PTS (raw or unwrapped), not a player-relative timestamp.
public enum QCameraPacketClock {
  private static let modulus: Int64 = 1 << 33

  private static func clockParts(_ nanoseconds: Int64) -> (tick: Int64, fractional: Int64) {
    let fraction = (nanoseconds % 1_000_000_000) * 90_000
    let ticks = (nanoseconds / 1_000_000_000) * 90_000 + fraction / 1_000_000_000
    return (ticks % modulus, fraction % 1_000_000_000)
  }

  public static func residualNanoseconds(presentationTick: Int64, timestampEOF: UInt64) -> Double? {
    guard presentationTick >= 0, let ns = Int64(exactly: timestampEOF), ns > 0 else { return nil }
    let parts = clockParts(ns)
    var delta = presentationTick % modulus - parts.tick
    if delta < -modulus / 2 { delta += modulus }
    if delta > modulus / 2 { delta -= modulus }
    return Double(delta * 1_000_000_000 - parts.fractional) / 90_000
  }

  public static func match(
    presentationTicks: [Int64], segmentNumber: Int32, records: [CameraEncodeIndexRecord]
  ) -> [CameraEncodeIndexRecord?] {
    var byTick: [Int64: [CameraEncodeIndexRecord]] = [:]
    for record in records where record.service == "qNarrowRoadEncodeIdx" && record.segmentNum == segmentNumber {
      guard let eof = record.timestampEof, eof > 0, let nanoseconds = Int64(exactly: eof) else { continue }
      let tick = clockParts(nanoseconds).tick
      byTick[tick, default: []].append(record)
    }
    let wrapped = presentationTicks.map { $0 % modulus }
    let multiplicity = Dictionary(grouping: wrapped, by: { $0 }).mapValues(\.count)
    let candidates = wrapped.map { tick -> CameraEncodeIndexRecord? in
      guard tick >= 0, multiplicity[tick] == 1 else { return nil }
      let nearby = (tick - 1...tick + 1).flatMap { byTick[($0 + modulus) % modulus, default: []] }
      let exact = nearby.filter { record in
        guard let eof = record.timestampEof,
              let residual = residualNanoseconds(presentationTick: tick, timestampEOF: eof) else { return false }
        return abs(residual) <= 1_000_000_000.0 / 90_000
      }
      return exact.count == 1 ? exact.first : nil
    }
    let uses = Dictionary(grouping: candidates.compactMap { $0 }, by: \.frameId).mapValues(\.count)
    return candidates.map { record in record.flatMap { uses[$0.frameId] == 1 ? $0 : nil } }
  }
}
