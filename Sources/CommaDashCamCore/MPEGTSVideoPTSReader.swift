import Foundation

/// Reads original 90 kHz presentation timestamps from video PES packets in an MPEG-TS file.
/// The reader only retains a small input buffer; it does not load the media file into memory.
public enum MPEGTSVideoPTSReader {
  public static let transportPacketSize = 188
  public static let ptsModulus: UInt64 = 1 << 33

  public struct Sample: Sendable, Equatable {
    public let fileOffset: UInt64
    public let pid: UInt16
    public let rawPTS33: UInt64
    public let unwrappedPTS90k: Int64
    /// True when the transport stream explicitly signaled a discontinuity or a PID continuity gap
    /// since the preceding video sample.
    public let discontinuityBefore: Bool
  }

  public struct ReadResult: Sendable, Equatable {
    public let samples: [Sample]
    public let videoPIDs: [UInt16]
    public let selectedPID: UInt16?
    public let packetCount: Int
    public let skippedByteCount: UInt64
    public let warnings: [String]
  }

  public enum ReaderError: Error, LocalizedError {
    case cannotOpen(URL, String)
    case invalidPID(UInt16)
    case noVideoPID

    public var errorDescription: String? {
      switch self {
      case let .cannotOpen(url, reason): return "Cannot read MPEG-TS at \(url.path): \(reason)"
      case let .invalidPID(pid): return "PID \(pid) is outside the MPEG-TS PID range."
      case .noVideoPID: return "No supported video PID was found in the MPEG-TS program tables."
      }
    }
  }

  /// `videoPID` can be supplied when the stream PID is already known. Otherwise PAT/PMT tables
  /// are inspected and the first H.264, HEVC, or MPEG-2 video PID is selected.
  /// `maxPackets` is useful for quick probes and keeps work bounded for callers.
  public static func read(
    url: URL, videoPID: UInt16? = nil, maxPackets: Int? = nil
  ) throws -> ReadResult {
    if let videoPID, videoPID >= 0x1fff { throw ReaderError.invalidPID(videoPID) }
    let handle: FileHandle
    do { handle = try FileHandle(forReadingFrom: url) }
    catch { throw ReaderError.cannotOpen(url, error.localizedDescription) }
    defer { try? handle.close() }

    var buffer = Data()
    buffer.reserveCapacity(1024 * 1024 + transportPacketSize)
    var inputEOF = false
    var absoluteOffset: UInt64 = 0
    var packetCount = 0
    var skippedByteCount: UInt64 = 0
    var warnings: [String] = []
    var warningSet = Set<String>()
    var patPrograms: [UInt16: UInt16] = [:]
    var discoveredVideoPIDs = Set<UInt16>()
    var pmtPIDs = Set<UInt16>()
    var continuity: [UInt16: UInt8] = [:]
    var pendingDiscontinuity = Set<UInt16>()
    var lastRawPTS: UInt64?
    var wrapBase: UInt64 = 0
    var samples: [Sample] = []

    func warn(_ message: String) {
      if warningSet.insert(message).inserted { warnings.append(message) }
    }

    while maxPackets == nil || packetCount < maxPackets! {
      try Task.checkCancellation()
      if buffer.count < transportPacketSize * 3, !inputEOF {
        let chunk: Data
        do { chunk = try handle.read(upToCount: 1024 * 1024) ?? Data() }
        catch { warn("Input read failed: \(error.localizedDescription)"); break }
        if chunk.isEmpty { inputEOF = true }
        else { buffer.append(chunk) }
      }
      if inputEOF, buffer.count < transportPacketSize { break }

      // Require sync at this packet and two subsequent packet boundaries where possible.
      var syncIndex: Int?
      if buffer.count >= transportPacketSize * 3 {
        for index in 0..<(buffer.count - transportPacketSize * 2) {
          let base = buffer.startIndex
          if buffer[base + index] == 0x47,
             buffer[base + index + transportPacketSize] == 0x47,
             buffer[base + index + transportPacketSize * 2] == 0x47 {
            syncIndex = index
            break
          }
        }
      } else if let index = buffer.firstIndex(of: 0x47), buffer.count - index >= transportPacketSize {
        syncIndex = index
      }

      if syncIndex == nil {
        if buffer.count > transportPacketSize * 2 {
          let discard = buffer.count - transportPacketSize * 2
          buffer.removeFirst(discard)
          absoluteOffset += UInt64(discard)
          skippedByteCount += UInt64(discard)
        } else if inputEOF {
          if let index = buffer.firstIndex(of: 0x47), buffer.endIndex - index >= transportPacketSize {
            syncIndex = index - buffer.startIndex
          } else {
            skippedByteCount += UInt64(buffer.count)
            buffer.removeAll(keepingCapacity: false)
            break
          }
        } else {
          continue
        }
      }
      guard let start = syncIndex else { continue }
      if start > 0 {
        buffer.removeFirst(start)
        absoluteOffset += UInt64(start)
        skippedByteCount += UInt64(start)
        if skippedByteCount > 0 { warn("Skipped \(skippedByteCount) byte(s) while finding transport packet sync.") }
      }
      guard buffer.count >= transportPacketSize else { continue }

      let packetOffset = absoluteOffset
      let packet = buffer.prefix(transportPacketSize)
      buffer.removeFirst(transportPacketSize)
      absoluteOffset += UInt64(transportPacketSize)
      packetCount += 1
      guard packet[packet.startIndex] == 0x47 else { continue }

      let b1 = packet[packet.startIndex + 1]
      let b2 = packet[packet.startIndex + 2]
      let b3 = packet[packet.startIndex + 3]
      if b1 & 0x80 != 0 { warn("Transport error indicator was set on one or more packets."); continue }
      let pid = (UInt16(b1 & 0x1f) << 8) | UInt16(b2)
      let payloadUnitStart = b1 & 0x40 != 0
      let adaptationControl = (b3 >> 4) & 0x03
      guard adaptationControl != 0 else { warn("Invalid adaptation-field control encountered."); continue }
      var cursor = 4
      if adaptationControl == 2 || adaptationControl == 3 {
        guard cursor < packet.count else { continue }
        let adaptationLength = Int(packet[packet.startIndex + cursor])
        cursor += 1
        if adaptationLength > 0, cursor < packet.count {
          let flags = packet[packet.startIndex + cursor]
          if flags & 0x80 != 0 { pendingDiscontinuity.insert(pid) }
        }
        cursor += adaptationLength
      }
      guard cursor <= transportPacketSize else { warn("Invalid adaptation field length encountered."); continue }
      let hasPayload = adaptationControl == 1 || adaptationControl == 3
      guard hasPayload, cursor < transportPacketSize else { continue }

      let cc = b3 & 0x0f
      if let previous = continuity[pid], cc != ((previous &+ 1) & 0x0f) {
        pendingDiscontinuity.insert(pid)
      }
      continuity[pid] = cc
      let payload = packet.dropFirst(cursor)

      if payloadUnitStart, pid == 0 {
        if let section = psiSection(payload), section.count >= 12, section[0] == 0x00 {
          var index = 8
          let end = section.count - 4
          while index + 4 <= end {
            let program = (UInt16(section[index]) << 8) | UInt16(section[index + 1])
            let pmtPID = (UInt16(section[index + 2] & 0x1f) << 8) | UInt16(section[index + 3])
            if program != 0 { patPrograms[program] = pmtPID; pmtPIDs.insert(pmtPID) }
            index += 4
          }
        }
      } else if payloadUnitStart, pmtPIDs.contains(pid) {
        if let section = psiSection(payload), section.count >= 16, section[0] == 0x02 {
          let programInfoLength = (Int(section[10] & 0x0f) << 8) | Int(section[11])
          var index = 12 + programInfoLength
          let end = section.count - 4
          while index + 5 <= end {
            let streamType = section[index]
            let elementaryPID = (UInt16(section[index + 1] & 0x1f) << 8) | UInt16(section[index + 2])
            let infoLength = (Int(section[index + 3] & 0x0f) << 8) | Int(section[index + 4])
            if [0x01, 0x02, 0x10, 0x1b, 0x24, 0x42].contains(streamType) {
              discoveredVideoPIDs.insert(elementaryPID)
            }
            index += 5 + infoLength
          }
        }
      }

      guard let selected = videoPID ?? discoveredVideoPIDs.sorted().first, pid == selected,
            payloadUnitStart, payload.count >= 9,
            payload[payload.startIndex] == 0, payload[payload.startIndex + 1] == 0,
            payload[payload.startIndex + 2] == 1 else { continue }

      let pesFlags = payload[payload.startIndex + 7]
      let ptsDtsFlags = (pesFlags >> 6) & 0x03
      let headerLength = Int(payload[payload.startIndex + 8])
      guard (ptsDtsFlags == 2 || ptsDtsFlags == 3), headerLength >= 5,
            payload.count >= 9 + headerLength else { continue }
      let ptsStart = payload.startIndex + 9
      let p0 = payload[ptsStart], p1 = payload[ptsStart + 1], p2 = payload[ptsStart + 2]
      let p3 = payload[ptsStart + 3], p4 = payload[ptsStart + 4]
      let expectedPTSPrefix: UInt8 = ptsDtsFlags == 2 ? 0x2 : 0x3
      guard p0 >> 4 == expectedPTSPrefix, p0 & 1 == 1, p2 & 1 == 1, p4 & 1 == 1 else {
        warn("A PES packet contained an invalid PTS marker bit.")
        pendingDiscontinuity.insert(pid)
        continue
      }
      let raw = (UInt64((p0 >> 1) & 0x07) << 30)
        | (UInt64(p1) << 22)
        | (UInt64((p2 >> 1) & 0x7f) << 15)
        | (UInt64(p3) << 7)
        | UInt64((p4 >> 1) & 0x7f)

      if let previous = lastRawPTS, previous > ptsModulus * 3 / 4, raw < ptsModulus / 4 {
        wrapBase += ptsModulus
      }
      guard wrapBase + raw <= UInt64(Int64.max) else {
        warn("Unwrapped PTS exceeded the supported signed timestamp range.")
        continue
      }
      let discontinuity = pendingDiscontinuity.remove(pid) != nil
      samples.append(Sample(fileOffset: packetOffset, pid: pid, rawPTS33: raw,
        unwrappedPTS90k: Int64(wrapBase + raw), discontinuityBefore: discontinuity))
      lastRawPTS = raw
    }

    if samples.isEmpty, videoPID == nil { warn("No PTS samples were found; PAT/PMT may be absent or unsupported.") }
    if samples.isEmpty, videoPID != nil { warn("No PTS samples were found for the requested video PID.") }
    return ReadResult(samples: samples, videoPIDs: discoveredVideoPIDs.sorted(),
      selectedPID: videoPID ?? discoveredVideoPIDs.sorted().first,
      packetCount: packetCount, skippedByteCount: skippedByteCount, warnings: warnings)
  }

  private static func psiSection(_ payload: Data.SubSequence) -> [UInt8]? {
    guard payload.count >= 4 else { return nil }
    let pointer = Int(payload[payload.startIndex])
    let start = payload.startIndex + 1 + pointer
    guard start + 3 <= payload.endIndex else { return nil }
    let sectionLength = (Int(payload[start + 1] & 0x0f) << 8) | Int(payload[start + 2])
    let end = start + 3 + sectionLength
    guard sectionLength >= 4, end <= payload.endIndex else { return nil }
    return Array(payload[start..<end])
  }
}
