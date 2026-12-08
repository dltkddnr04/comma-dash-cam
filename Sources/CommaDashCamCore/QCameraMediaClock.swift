import AVFoundation
import Foundation

/// A verified conversion between the presentation clock exposed by AVFoundation and the
/// original 90 kHz MPEG-TS presentation clock.
///
/// `mediaPresentationTicks` contains the exact AVAssetReader presentation anchors, sorted in
/// presentation order. It is not synthesized from the transport clock. To map a transport tick
/// into the AVFoundation timebase, add `transportToMediaOffsetTicks`.
public struct QCameraMediaClock: Sendable, Equatable {
  public let mediaPresentationTicks: [Int64]
  public let transportToMediaOffsetTicks: Int64
  public let maximumResidualTicks: Int64

  public var frameCount: Int { mediaPresentationTicks.count }

  public enum VerificationError: Error, LocalizedError {
    case noVideoTrack
    case readerFailed(String)
    case noSamples
    case transportDiscontinuity
    case sampleCountMismatch(media: Int, transport: Int)
    case duplicatePresentationTime(clock: String, tick: Int64)
    case invalidPresentationTime
    case inconsistentOffset(maximumResidualTicks: Int64, toleranceTicks: Int64)

    public var errorDescription: String? {
      switch self {
      case .noVideoTrack:
        return "The camera asset has no video track."
      case let .readerFailed(reason):
        return "AVFoundation could not read the complete camera asset: \(reason)"
      case .noSamples:
        return "The camera asset or transport stream contains no presentation samples."
      case .transportDiscontinuity:
        return "The transport stream has a timestamp or packet discontinuity."
      case let .sampleCountMismatch(media, transport):
        return "Decoded media sample count (\(media)) does not match transport PTS count (\(transport))."
      case let .duplicatePresentationTime(clock, tick):
        return "The \(clock) clock has an ambiguous duplicate presentation time at tick \(tick)."
      case .invalidPresentationTime:
        return "A decoded media sample has an invalid or unrepresentable presentation time."
      case let .inconsistentOffset(maximumResidualTicks, toleranceTicks):
        return "Media and transport clocks do not have a constant offset (residual \(maximumResidualTicks) ticks; tolerance \(toleranceTicks))."
      }
    }
  }

  /// Verifies the entire decoded asset against every video PES PTS from its transport stream.
  ///
  /// This deliberately requires an unambiguous one-to-one correspondence. It rejects missing
  /// samples, duplicate PTS values, stream discontinuities and any clock drift whose accumulated
  /// residual exceeds `toleranceTicks`. It never fabricates media timestamps or silently drops
  /// unmatched frames. Sorting both clocks permits valid decode-order reordering (for example,
  /// B-frames) while retaining strict presentation-time correspondence.
  ///
  /// AVAssetReader emits decoded BGRA frames so verification covers frames actually exposed by
  /// the media decoder, rather than only compressed packet samples.
  public static func verify(
    videoURL: URL,
    transportSamples: [MPEGTSVideoPTSReader.Sample],
    toleranceTicks: Int64 = 1
  ) async throws -> QCameraMediaClock {
    guard toleranceTicks >= 0 else { throw VerificationError.invalidPresentationTime }
    let before = try VideoFileState.read(videoURL)
    let readerTask = Task.detached(priority: .utility) {
      try await Self.readDecodedPresentationTicks(videoURL: videoURL)
    }
    let mediaTicks = try await withTaskCancellationHandler {
      try await readerTask.value
    } onCancel: {
      readerTask.cancel()
    }
    try Task.checkCancellation()
    guard try VideoFileState.read(videoURL) == before else {
      throw VerificationError.readerFailed("the source file changed while it was being verified")
    }
    guard !mediaTicks.isEmpty, !transportSamples.isEmpty else { throw VerificationError.noSamples }
    guard !transportSamples.contains(where: \.discontinuityBefore) else {
      throw VerificationError.transportDiscontinuity
    }
    guard mediaTicks.count == transportSamples.count else {
      throw VerificationError.sampleCountMismatch(media: mediaTicks.count, transport: transportSamples.count)
    }

    let sortedMedia = mediaTicks.sorted()
    let sortedTransport = transportSamples.map(\.unwrappedPTS90k).sorted()
    try rejectDuplicates(sortedMedia, clock: "AVFoundation")
    try rejectDuplicates(sortedTransport, clock: "MPEG-TS")

    guard let mediaFirst = sortedMedia.first, let transportFirst = sortedTransport.first else {
      throw VerificationError.noSamples
    }
    let offset = mediaFirst.subtractingReportingOverflow(transportFirst)
    guard !offset.overflow else { throw VerificationError.invalidPresentationTime }
    var maximumResidual: Int64 = 0
    for (media, transport) in zip(sortedMedia, sortedTransport) {
      let expected = transport.addingReportingOverflow(offset.partialValue)
      guard !expected.overflow else { throw VerificationError.invalidPresentationTime }
      let residual = media.subtractingReportingOverflow(expected.partialValue)
      guard !residual.overflow else { throw VerificationError.invalidPresentationTime }
      maximumResidual = max(maximumResidual, residual.partialValue.magnitude > UInt64(Int64.max)
        ? Int64.max : Int64(residual.partialValue.magnitude))
    }
    guard maximumResidual <= toleranceTicks else {
      throw VerificationError.inconsistentOffset(
        maximumResidualTicks: maximumResidual, toleranceTicks: toleranceTicks
      )
    }
    return Self(
      mediaPresentationTicks: sortedMedia,
      transportToMediaOffsetTicks: offset.partialValue,
      maximumResidualTicks: maximumResidual
    )
  }

  private static func rejectDuplicates(_ ticks: [Int64], clock: String) throws {
    guard ticks.count > 1 else { return }
    for index in 1..<ticks.count where ticks[index] == ticks[index - 1] {
      throw VerificationError.duplicatePresentationTime(clock: clock, tick: ticks[index])
    }
  }

  private static func readDecodedPresentationTicks(videoURL: URL) async throws -> [Int64] {
    let asset = AVURLAsset(url: videoURL)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw VerificationError.noVideoTrack
    }
    let reader: AVAssetReader
    do { reader = try AVAssetReader(asset: asset) }
    catch { throw VerificationError.readerFailed(error.localizedDescription) }
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else {
      throw VerificationError.readerFailed("AVAssetReader rejected the decoded video output.")
    }
    reader.add(output)
    guard reader.startReading() else {
      throw VerificationError.readerFailed(reader.error?.localizedDescription ?? "reader did not start")
    }

    var ticks: [Int64] = []
    while let sample = output.copyNextSampleBuffer() {
      try Task.checkCancellation()
      let time = CMSampleBufferGetPresentationTimeStamp(sample)
      guard time.isValid, time.isNumeric, !time.isIndefinite else {
        reader.cancelReading()
        throw VerificationError.invalidPresentationTime
      }
      let converted = CMTimeConvertScale(time, timescale: 90_000, method: .roundHalfAwayFromZero)
      guard converted.isValid, converted.isNumeric,
            let value = Int64(exactly: converted.value) else {
        reader.cancelReading()
        throw VerificationError.invalidPresentationTime
      }
      ticks.append(value)
    }
    guard reader.status == .completed else {
      throw VerificationError.readerFailed(reader.error?.localizedDescription ?? "reader ended before completion")
    }
    return ticks
  }

  private struct VideoFileState: Equatable {
    let size: Int
    let modifiedAt: Date?

    static func read(_ url: URL) throws -> Self {
      let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
      guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
        throw VerificationError.readerFailed("the source is not a non-empty regular file")
      }
      return Self(size: size, modifiedAt: values.contentModificationDate)
    }
  }
}
