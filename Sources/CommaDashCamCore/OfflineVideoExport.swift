import AppKit
@preconcurrency import AVFoundation
import CoreImage
import CoreVideo
import Foundation

/// Shared canvas text styling for preview and offline export. The raster is sized
/// in output pixels; `scale` maps the 26-point canvas type and 8-point inset to
/// those pixels. Text uses a centered, wrapped white semibold face on translucent
/// black with rounded corners.
public enum CanvasTextRasterizer {
  public static func render(text: String, width: Int, height: Int, scale: CGFloat = 1) -> CGImage? {
    guard width > 0, height > 0, scale.isFinite, scale > 0,
          let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    NSColor.clear.setFill()
    bounds.fill()
    NSColor.black.withAlphaComponent(0.72).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 6 * scale, yRadius: 6 * scale).fill()
    let inset = 8 * scale
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineBreakMode = .byWordWrapping
    let pointSize = max(8, 26 * scale)
    let systemFont = NSFont.systemFont(ofSize: pointSize, weight: .semibold)
    let roundedFont = systemFont.fontDescriptor.withDesign(.rounded).flatMap {
      NSFont(descriptor: $0, size: pointSize)
    } ?? systemFont
    let attributes: [NSAttributedString.Key: Any] = [
      .font: roundedFont,
      .foregroundColor: NSColor.white,
      .paragraphStyle: paragraph
    ]
    let attributed = NSAttributedString(string: text, attributes: attributes)
    let textRect = NSRect(x: inset, y: inset, width: max(1, bounds.width - 2 * inset),
                          height: max(1, bounds.height - 2 * inset))
    let measured = attributed.boundingRect(with: NSSize(width: textRect.width, height: .greatestFiniteMagnitude),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading])
    let drawRect = NSRect(x: textRect.minX, y: textRect.midY - min(textRect.height, measured.height) / 2,
                          width: textRect.width, height: min(textRect.height, measured.height))
    attributed.draw(in: drawRect)
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.cgImage
  }
}

/// Thread-safe cancellation token for an offline export. Pass `cancel` from a UI
/// cancellation action; the worker checks it between decoded frames.
public final class OfflineExportCancellation: @unchecked Sendable {
  private let lock = NSLock()
  private var cancelled = false

  public init() {}

  public func cancel() {
    lock.lock()
    cancelled = true
    lock.unlock()
  }

  fileprivate var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }
}

public struct OfflineExportProgress: Sendable, Equatable {
  public let framesWritten: Int
  public let elapsedSeconds: Double
  public let fractionCompleted: Double

  public init(framesWritten: Int, elapsedSeconds: Double, fractionCompleted: Double) {
    self.framesWritten = framesWritten
    self.elapsedSeconds = elapsedSeconds
    self.fractionCompleted = fractionCompleted
  }
}

/// Video compression format used for the offline export.
public enum OfflineVideoCodec: String, CaseIterable, Sendable {
  case h264
  case hevc

  fileprivate var avCodec: AVVideoCodecType {
    switch self {
    case .h264: return .h264
    case .hevc: return .hevc
    }
  }
}

/// A frozen export request. The `LayoutSceneSnapshot` captures geometry and the
/// document value at job creation so later editor changes cannot affect this job.
public struct OfflineVideoExportRequest: Sendable {
  public let sourceURL: URL
  public let cameraStreamID: String
  public let scene: LayoutSceneSnapshot
  /// Source-media time range, in seconds. Output timestamps are rebased to zero.
  public let startSeconds: Double
  public let endSeconds: Double
  public let destinationURL: URL
  public let codec: OfflineVideoCodec
  /// Optional target average bitrate in bits per second.
  public let bitrate: Int?
  /// Optional constant output cadence. When nil, source timestamps are preserved.
  public let framesPerSecond: Int?

  public init(
    sourceURL: URL,
    cameraStreamID: String,
    scene: LayoutSceneSnapshot,
    startSeconds: Double,
    endSeconds: Double,
    destinationURL: URL,
    codec: OfflineVideoCodec = .h264,
    bitrate: Int? = nil,
    framesPerSecond: Int? = nil
  ) throws {
    guard startSeconds.isFinite, endSeconds.isFinite, startSeconds >= 0,
          endSeconds > startSeconds, !cameraStreamID.isEmpty,
          bitrate.map({ (100_000...500_000_000).contains($0) }) ?? true,
          framesPerSecond.map({ (1...120).contains($0) }) ?? true else {
      throw OfflineVideoExportError.invalidRequest
    }
    self.sourceURL = sourceURL
    self.cameraStreamID = cameraStreamID
    self.scene = scene
    self.startSeconds = startSeconds
    self.endSeconds = endSeconds
    self.destinationURL = destinationURL
    self.codec = codec
    self.bitrate = bitrate
    self.framesPerSecond = framesPerSecond
  }
}

public enum OfflineVideoExportError: Error, LocalizedError, Sendable {
  case invalidRequest
  case destinationAlreadyExists(URL)
  case noVideoTrack(URL)
  case unsupportedVideoTrack
  case missingCameraPanel
  case invalidCanvasDimensions(width: Double, height: Double)
  case invalidTextPanelDimensions(width: Double, height: Double)
  case readerFailed(String)
  case writerFailed(String)
  case cancelled
  case renderFailed

  public var errorDescription: String? {
    switch self {
    case .invalidRequest: return "The export time range or camera identifier is invalid."
    case .destinationAlreadyExists(let url): return "The export destination already exists: \(url.path)"
    case .noVideoTrack(let url): return "No video track was found in \(url.lastPathComponent)."
    case .unsupportedVideoTrack: return "The video track has invalid dimensions or transform."
    case .missingCameraPanel: return "The frozen layout has no visible panel for the selected camera."
    case .invalidCanvasDimensions(let width, let height):
      return "Video export supports even canvas dimensions from 2 × 2 through 4096 × 4096 pixels (received \(width) × \(height))."
    case .invalidTextPanelDimensions(let width, let height):
      return "A text panel exceeds the 4096 × 4096 pixel raster limit (received \(width) × \(height))."
    case .readerFailed(let message): return "Video decoding failed: \(message)"
    case .writerFailed(let message): return "Video encoding failed: \(message)"
    case .cancelled: return "Export was cancelled."
    case .renderFailed: return "A frame could not be rendered."
    }
  }
}

/// Deterministic, frame-driven H.264/HEVC export for one local camera video and the
/// current camera/text panel model. By default, source presentation timestamps
/// are preserved (rebased to zero). An optional fixed cadence samples the source
/// at exact `n / fps` times, holding the previous decoded image for at most 0.5 s
/// and rendering the camera matte for unobserved leading or longer gaps. Audio
/// and multi-source camera compositions are not supported by this first core
/// implementation.
public enum OfflineVideoExporter {
  /// Writes to a unique sibling temporary file and publishes it only after the
  /// writer has finalized successfully. Existing destinations are left untouched.
  /// Run this blocking method on a utility worker, never on the main actor.
  @discardableResult
  public static func export(
    _ request: OfflineVideoExportRequest,
    cancellation: OfflineExportCancellation = OfflineExportCancellation(),
    progress: @Sendable (OfflineExportProgress) -> Void = { _ in }
  ) throws -> URL {
    guard !FileManager.default.fileExists(atPath: request.destinationURL.path) else {
      throw OfflineVideoExportError.destinationAlreadyExists(request.destinationURL)
    }
    let cameraPanels = request.scene.visiblePanels.filter {
      $0.panel.kind == .camera && $0.panel.cameraStreamID == request.cameraStreamID
    }
    guard !cameraPanels.isEmpty else { throw OfflineVideoExportError.missingCameraPanel }

    let temporaryURL = request.destinationURL.deletingLastPathComponent()
      .appendingPathComponent(".\(request.destinationURL.lastPathComponent).\(UUID().uuidString).partial.mov")
    var published = false
    defer {
      if !published { try? FileManager.default.removeItem(at: temporaryURL) }
    }

    let asset = AVURLAsset(url: request.sourceURL)
    guard let track = asset.tracks(withMediaType: .video).first else {
      throw OfflineVideoExportError.noVideoTrack(request.sourceURL)
    }
    let transformedSize = track.naturalSize.applying(track.preferredTransform)
    let sourceWidth = abs(transformedSize.width.rounded())
    let sourceHeight = abs(transformedSize.height.rounded())
    guard sourceWidth > 0, sourceHeight > 0,
          sourceWidth <= 16_384, sourceHeight <= 16_384 else {
      throw OfflineVideoExportError.unsupportedVideoTrack
    }
    let requestedWidth = request.scene.canvasPixelSize.width
    let requestedHeight = request.scene.canvasPixelSize.height
    guard requestedWidth.isFinite, requestedHeight.isFinite,
          (2...4096).contains(requestedWidth), (2...4096).contains(requestedHeight),
          requestedWidth.rounded() == requestedWidth, requestedHeight.rounded() == requestedHeight,
          Int(requestedWidth).isMultiple(of: 2), Int(requestedHeight).isMultiple(of: 2) else {
      throw OfflineVideoExportError.invalidCanvasDimensions(width: requestedWidth, height: requestedHeight)
    }
    let outputWidth = Int(requestedWidth)
    let outputHeight = Int(requestedHeight)

    let reader = try AVAssetReader(asset: asset)
    let timeRange = CMTimeRange(
      start: CMTime(seconds: request.startSeconds, preferredTimescale: 600),
      end: CMTime(seconds: request.endSeconds, preferredTimescale: 600)
    )
    reader.timeRange = timeRange
    let readerOutput = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    readerOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(readerOutput) else { throw OfflineVideoExportError.unsupportedVideoTrack }
    reader.add(readerOutput)

    let writer = try AVAssetWriter(outputURL: temporaryURL, fileType: .mov)
    defer {
      if reader.status == .reading { reader.cancelReading() }
      if writer.status == .writing { writer.cancelWriting() }
    }
    writer.movieTimeScale = 600
    let compressionProperties: [String: Any] = request.bitrate.map {
      [AVVideoAverageBitRateKey: $0]
    } ?? [AVVideoQualityKey: 0.85]
    let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: request.codec.avCodec,
      AVVideoWidthKey: outputWidth,
      AVVideoHeightKey: outputHeight,
      AVVideoCompressionPropertiesKey: compressionProperties
    ])
    writerInput.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: writerInput,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: outputWidth,
        kCVPixelBufferHeightKey as String: outputHeight,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:]
      ]
    )
    guard writer.canAdd(writerInput) else { throw OfflineVideoExportError.unsupportedVideoTrack }
    writer.add(writerInput)

    let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    // Rasterize fixed text once per job; per-frame work is then limited to source
    // decode, compositing and encode.
    var textLayers: [LayoutPanelID: CIImage] = [:]
    for panel in request.scene.visiblePanels where panel.panel.kind == .text {
      guard let text = panel.panel.text else { continue }
      let r = panel.pixelRect
      let rect = CGRect(x: r.x, y: Double(outputHeight) - r.y - r.height,
                        width: r.width, height: r.height)
      let rasterWidth = Int(rect.width.rounded(.up))
      let rasterHeight = Int(rect.height.rounded(.up))
      guard rasterWidth > 0, rasterHeight > 0, rasterWidth <= 4096, rasterHeight <= 4096 else {
        throw OfflineVideoExportError.invalidTextPanelDimensions(width: rect.width, height: rect.height)
      }
      guard let image = CanvasTextRasterizer.render(
        text: text, width: rasterWidth,
        height: rasterHeight,
        scale: CGFloat(outputWidth) / CGFloat(request.scene.canvasPixelSize.width)
      ) else { throw OfflineVideoExportError.renderFailed }
      textLayers[panel.id] = CIImage(cgImage: image)
        .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }
    guard reader.startReading(), writer.startWriting() else {
      throw OfflineVideoExportError.readerFailed(reader.error?.localizedDescription ?? writer.error?.localizedDescription ?? "Could not start media pipeline.")
    }
    writer.startSession(atSourceTime: .zero)

    let totalDuration = request.endSeconds - request.startSeconds
    var framesWritten = 0
    func appendFrame(_ sourceImage: CIImage?, at outputTime: CMTime) throws {
      while !writerInput.isReadyForMoreMediaData {
        if cancellation.isCancelled {
          reader.cancelReading()
          writer.cancelWriting()
          throw OfflineVideoExportError.cancelled
        }
        if writer.status == .failed {
          throw OfflineVideoExportError.writerFailed(writer.error?.localizedDescription ?? "Writer stopped accepting frames.")
        }
        Thread.sleep(forTimeInterval: 0.002)
      }
      var canvas = CIImage(color: CIColor(red: 0.035, green: 0.045, blue: 0.055))
        .cropped(to: CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
      var normalizedImage: CIImage?
      if let sourceImage {
        let transformedImage = sourceImage.transformed(by: track.preferredTransform)
        normalizedImage = transformedImage.transformed(by: CGAffineTransform(
          translationX: -transformedImage.extent.minX, y: -transformedImage.extent.minY
        ))
      }
      // Core Image is bottom-left-origin; LayoutSceneSnapshot is top-left-origin.
      for panel in request.scene.visiblePanels {
        let r = panel.pixelRect
        let panelRect = CGRect(x: r.x, y: Double(outputHeight) - r.y - r.height,
                               width: r.width, height: r.height)
        switch panel.panel.kind {
        case .camera where panel.panel.cameraStreamID == request.cameraStreamID:
          // A nil source deliberately leaves a black camera matte for leading
          // gaps and gaps longer than the bounded hold interval.
          canvas = CIImage(color: .black).cropped(to: panelRect).composited(over: canvas)
          guard let normalizedImage,
                let fitSize = try? CanvasPixelSize(width: abs(normalizedImage.extent.width),
                                                   height: abs(normalizedImage.extent.height)) else { continue }
          let fit = panel.aspectFitRect(for: fitSize)
          let fitRect = CGRect(x: fit.x, y: Double(outputHeight) - fit.y - fit.height,
                               width: fit.width, height: fit.height)
          let sx = fitRect.width / max(1, normalizedImage.extent.width)
          let sy = fitRect.height / max(1, normalizedImage.extent.height)
          let fitted = normalizedImage.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .transformed(by: CGAffineTransform(translationX: fitRect.minX, y: fitRect.minY))
            .cropped(to: fitRect)
          canvas = fitted.composited(over: canvas)
        case .text:
          if let textLayer = textLayers[panel.id] {
            canvas = textLayer.composited(over: canvas)
          }
        case .camera:
          break
        }
      }
      guard let pixelBufferPool = adaptor.pixelBufferPool else {
        throw OfflineVideoExportError.renderFailed
      }
      let outputBuffer = try makePixelBuffer(from: pixelBufferPool)
      ciContext.render(canvas, to: outputBuffer,
                       bounds: CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight),
                       colorSpace: colorSpace)
      guard adaptor.append(outputBuffer, withPresentationTime: outputTime) else {
        throw OfflineVideoExportError.writerFailed(writer.error?.localizedDescription ?? "Could not append an encoded frame.")
      }
      framesWritten += 1
      let elapsed = max(0, CMTimeGetSeconds(outputTime))
      progress(.init(framesWritten: framesWritten, elapsedSeconds: elapsed,
                     fractionCompleted: min(1, max(0, elapsed / totalDuration))))
    }

    if let fps = request.framesPerSecond {
      let frameCountValue = ceil(totalDuration * Double(fps))
      guard frameCountValue.isFinite, frameCountValue >= 1,
            frameCountValue < Double(Int.max) else {
        throw OfflineVideoExportError.invalidRequest
      }
      let frameCount = Int(frameCountValue)
      let maxHoldSeconds = 0.5
      var pendingSample = readerOutput.copyNextSampleBuffer()
      var previousImage: CIImage?
      var previousSourceSeconds: Double?
      var sourceFramesRead = 0

      for frameIndex in 0..<frameCount {
        if cancellation.isCancelled {
          reader.cancelReading()
          writer.cancelWriting()
          throw OfflineVideoExportError.cancelled
        }
        let outputTime = CMTime(value: Int64(frameIndex), timescale: Int32(fps))
        let targetSourceTime = CMTimeAdd(timeRange.start, outputTime)
        while let sampleBuffer = pendingSample,
              CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sampleBuffer), targetSourceTime) <= 0 {
          guard let sourceBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            throw OfflineVideoExportError.renderFailed
          }
          previousImage = CIImage(cvPixelBuffer: sourceBuffer)
          previousSourceSeconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
          sourceFramesRead += 1
          pendingSample = readerOutput.copyNextSampleBuffer()
        }
        let targetSeconds = CMTimeGetSeconds(targetSourceTime)
        let heldImage: CIImage?
        if let previousSourceSeconds, targetSeconds >= previousSourceSeconds,
           targetSeconds - previousSourceSeconds <= maxHoldSeconds {
          heldImage = previousImage
        } else {
          heldImage = nil
        }
        try appendFrame(heldImage, at: outputTime)
      }

      // Drain remaining source samples so reader completion and corrupt tail
      // detection remain authoritative even when the final cadence tick precedes
      // the requested range end.
      while readerOutput.copyNextSampleBuffer() != nil { sourceFramesRead += 1 }
      guard sourceFramesRead > 0 else { throw OfflineVideoExportError.renderFailed }
    } else {
      while let sampleBuffer = readerOutput.copyNextSampleBuffer() {
      if cancellation.isCancelled {
        reader.cancelReading()
        writer.cancelWriting()
        throw OfflineVideoExportError.cancelled
      }
      guard let sourceBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
        throw OfflineVideoExportError.renderFailed
      }
      let originalTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
      let outputTime = CMTimeSubtract(originalTime, timeRange.start)
      try appendFrame(CIImage(cvPixelBuffer: sourceBuffer), at: outputTime)
      }
    }
    guard reader.status == .completed else {
      throw OfflineVideoExportError.readerFailed(reader.error?.localizedDescription ?? "Reader did not complete.")
    }
    guard framesWritten > 0 else { throw OfflineVideoExportError.renderFailed }
    writerInput.markAsFinished()
    if request.framesPerSecond != nil {
      writer.endSession(atSourceTime: CMTime(seconds: totalDuration, preferredTimescale: 600))
    }
    let semaphore = DispatchSemaphore(value: 0)
    writer.finishWriting { semaphore.signal() }
    while semaphore.wait(timeout: .now() + 0.05) == .timedOut {
      if cancellation.isCancelled { writer.cancelWriting(); throw OfflineVideoExportError.cancelled }
    }
    guard writer.status == .completed else {
      throw OfflineVideoExportError.writerFailed(writer.error?.localizedDescription ?? "Writer did not complete.")
    }
    guard !cancellation.isCancelled else { throw OfflineVideoExportError.cancelled }
    guard !FileManager.default.fileExists(atPath: request.destinationURL.path) else {
      throw OfflineVideoExportError.destinationAlreadyExists(request.destinationURL)
    }
    try FileManager.default.moveItem(at: temporaryURL, to: request.destinationURL)
    published = true
    progress(.init(framesWritten: framesWritten, elapsedSeconds: totalDuration, fractionCompleted: 1))
    return request.destinationURL
  }

  private static func makePixelBuffer(from pool: CVPixelBufferPool) throws -> CVPixelBuffer {
    var optionalBuffer: CVPixelBuffer?
    let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &optionalBuffer)
    guard status == kCVReturnSuccess, let buffer = optionalBuffer else {
      throw OfflineVideoExportError.renderFailed
    }
    return buffer
  }
}
