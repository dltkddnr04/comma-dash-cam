/// Sample statistics calculated from finite observations with equal weight.
public struct ScalarRangeStatistics: Sendable {
  public let count: Int
  public let minimum: Double
  public let maximum: Double
  public let mean: Double
  public let rms: Double
  public let sampleStandardDeviation: Double?

  /// Dynamic scaling keeps Welford's accumulator and the sum of squares finite
  /// even when a valid field contains very large or very small values.
  public static func calculate(_ values: some Sequence<Double>) -> Self? {
    var count = 0
    var low = Double.infinity
    var high = -Double.infinity
    var scale = 0.0
    var mean = 0.0
    var squaredDeviation = 0.0
    var squaredSum = 0.0

    for value in values where value.isFinite {
      low = min(low, value)
      high = max(high, value)
      let magnitude = abs(value)
      if magnitude > scale {
        let ratio = scale / magnitude
        mean *= ratio
        squaredDeviation *= ratio * ratio
        squaredSum *= ratio * ratio
        scale = magnitude
      }
      let normalized = scale == 0 ? 0 : value / scale
      count += 1
      let delta = normalized - mean
      mean += delta / Double(count)
      squaredDeviation += delta * (normalized - mean)
      squaredSum += normalized * normalized
    }

    guard count > 0 else { return nil }
    let average = max(low, min(high, mean * scale))
    let rms = (min(1, squaredSum / Double(count))).squareRoot() * scale
    let deviation = count > 1
      ? (max(0, squaredDeviation) / Double(count - 1)).squareRoot() * scale
      : .nan
    return Self(count: count, minimum: low, maximum: high, mean: average, rms: rms,
                sampleStandardDeviation: deviation.isFinite ? deviation : nil)
  }
}
