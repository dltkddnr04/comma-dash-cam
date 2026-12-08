/// Matches original MPEG-TS presentation timestamps at 90 kHz to logged frame EOF times.
/// Supply unwrapped packet PTS, not a player-relative timestamp.
public enum QCameraPacketClock {
  public static func match(
    presentationTicks: [Int64], segmentNumber: Int32, records: [CameraEncodeIndexRecord]
  ) -> [CameraEncodeIndexRecord?] {
    var byTick: [Int64: [CameraEncodeIndexRecord]] = [:]
    for record in records where record.service == "qNarrowRoadEncodeIdx" && record.segmentNum == segmentNumber {
      guard let eof = record.timestampEof, eof > 0, let nanoseconds = Int64(exactly: eof) else { continue }
      let seconds = nanoseconds / 1_000_000_000
      let remainder = nanoseconds % 1_000_000_000
      let tick = seconds * 90_000 + remainder * 90_000 / 1_000_000_000
      byTick[tick, default: []].append(record)
    }
    let multiplicity = Dictionary(grouping: presentationTicks, by: { $0 }).mapValues(\.count)
    let candidates = presentationTicks.map { tick -> CameraEncodeIndexRecord? in
      guard tick >= 0, tick < Int64.max, multiplicity[tick] == 1 else { return nil }
      let nearby = (tick - 1...tick + 1).flatMap { byTick[$0, default: []] }
      let exact = nearby.filter { record in
        guard let eof = record.timestampEof, let ns = Int64(exactly: eof) else { return false }
        let wholeSeconds = ns / 1_000_000_000
        let delta = tick - wholeSeconds * 90_000
        guard (0...90_000).contains(delta) else { return false }
        let error = delta * 1_000_000_000 - (ns % 1_000_000_000) * 90_000
        return abs(error) <= 1_000_000_000
      }
      return exact.count == 1 ? exact.first : nil
    }
    let uses = Dictionary(grouping: candidates.compactMap { $0 }, by: \.frameId).mapValues(\.count)
    return candidates.map { record in record.flatMap { uses[$0.frameId] == 1 ? $0 : nil } }
  }
}
