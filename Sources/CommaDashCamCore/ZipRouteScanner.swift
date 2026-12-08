import Foundation

public struct ZipRouteScanner {
  private static let maximumEntries = 1_000_000

  public init() {}

  /// Reads only ZIP directory records. It does not decompress, extract, or rewrite archive members.
  public func scan(_ archiveURL: URL) throws -> LocalRouteScan {
    let archive = archiveURL.standardizedFileURL.resolvingSymlinksInPath()
    let attributes = try FileManager.default.attributesOfItem(atPath: archive.path)
    guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
      throw RouteLibraryError.unsupportedSourceItem(archive)
    }

    let handle = try FileHandle(forReadingFrom: archive)
    defer { try? handle.close() }
    let archiveSize = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
    let directory = try locateDirectory(handle: handle, archiveSize: archiveSize)
    guard directory.entryCount <= UInt64(Self.maximumEntries) else {
      throw ZipRouteScannerError.entryLimitExceeded(Self.maximumEntries)
    }
    var entries: [FileObservation] = []
    var warnings: [String] = []
    var cursor = directory.offset

    for _ in 0..<directory.entryCount {
      guard cursor <= archiveSize, archiveSize - cursor >= 46 else {
        throw ZipRouteScannerError.malformedCentralDirectory
      }
      guard cursor >= directory.offset,
            cursor - directory.offset <= directory.size,
            directory.size - (cursor - directory.offset) >= 46 else {
        throw ZipRouteScannerError.malformedCentralDirectory
      }
      let fixed = try read(handle, offset: cursor, count: 46)
      guard fixed.u32(at: 0) == 0x0201_4b50 else {
        throw ZipRouteScannerError.malformedCentralDirectory
      }
      let flags = fixed.u16(at: 8)
      let method = fixed.u16(at: 10)
      var compressedSize = UInt64(fixed.u32(at: 20))
      var uncompressedSize = UInt64(fixed.u32(at: 24))
      let nameLength = Int(fixed.u16(at: 28))
      let extraLength = Int(fixed.u16(at: 30))
      let commentLength = Int(fixed.u16(at: 32))
      let externalAttributes = fixed.u32(at: 38)
      let recordSize = 46 + nameLength + extraLength + commentLength
      guard recordSize >= 46, cursor <= archiveSize, UInt64(recordSize) <= archiveSize - cursor else {
        throw ZipRouteScannerError.malformedCentralDirectory
      }
      guard UInt64(recordSize) <= directory.size - (cursor - directory.offset) else {
        throw ZipRouteScannerError.malformedCentralDirectory
      }
      let variable = try read(handle, offset: cursor + 46, count: nameLength + extraLength)
      let rawName = variable.prefix(nameLength)
      guard let name = String(data: rawName, encoding: .utf8) else {
        warnings.append("Skipped an archive entry with a non-UTF-8 name.")
        cursor += UInt64(recordSize)
        continue
      }
      cursor += UInt64(recordSize)

      guard isSafeMemberPath(name) else {
        warnings.append("Skipped an archive entry with an unsafe member path.")
        continue
      }
      guard !name.hasSuffix("/") else { continue }
      // Unix file mode is stored in the upper 16 bits of the external attributes.
      let unixMode = (externalAttributes >> 16) & 0xF000
      guard unixMode != 0xA000 else {
        warnings.append("Skipped a symbolic-link entry in the archive.")
        continue
      }
      if compressedSize == UInt64(UInt32.max) || uncompressedSize == UInt64(UInt32.max) {
        let needsUncompressedSize = uncompressedSize == UInt64(UInt32.max)
        let needsCompressedSize = compressedSize == UInt64(UInt32.max)
        let zip64 = zip64Sizes(
          in: variable.dropFirst(nameLength),
          needsUncompressedSize: needsUncompressedSize,
          needsCompressedSize: needsCompressedSize
        )
        guard (!needsUncompressedSize || zip64.uncompressed != nil),
              (!needsCompressedSize || zip64.compressed != nil) else {
          throw ZipRouteScannerError.malformedCentralDirectory
        }
        if uncompressedSize == UInt64(UInt32.max) { uncompressedSize = zip64.uncompressed ?? 0 }
        if compressedSize == UInt64(UInt32.max) { compressedSize = zip64.compressed ?? 0 }
      }
      guard uncompressedSize <= UInt64(Int64.max), compressedSize <= UInt64(Int64.max) else {
        warnings.append("Skipped an archive entry whose size exceeds the supported integer range.")
        continue
      }

      entries.append(FileObservation(
        relativePath: name,
        filename: URL(fileURLWithPath: name).lastPathComponent,
        kind: RouteAssetKind.classify(filename: URL(fileURLWithPath: name).lastPathComponent),
        byteCount: Int64(uncompressedSize),
        modificationDate: nil,
        sourceURL: archive,
        archiveMemberPath: name,
        archiveCompressedByteCount: Int64(compressedSize),
        archiveCompressionMethod: method,
        archiveIsEncrypted: (flags & 0x0001) != 0,
        sourceContainerByteCount: Int64(clamping: archiveSize),
        sourceContainerModificationDate: attributes[.modificationDate] as? Date
      ))
    }

    guard !entries.isEmpty else { throw RouteLibraryError.noRecognizedFiles(archive) }
    let groups = LocalRouteScanner().group(entries, rootName: archive.deletingPathExtension().lastPathComponent)
    if entries.contains(where: { $0.archiveIsEncrypted }) {
      warnings.append("Encrypted entries were inventoried but are not readable without a password and are not decoded by this adapter.")
    }
    if entries.contains(where: { $0.kind == .unknown }) {
      warnings.append("Unknown file types were retained in the archive member inventory.")
    }
    if groups.contains(where: { $0.groupingConfidence == .unclassifiedFolder }) {
      warnings.append("Some archive folder boundaries were ambiguous. Segment completeness remains unknown.")
    }
    return LocalRouteScan(sourceRoot: archive, routes: groups, skippedSymbolicLinks: [], warnings: warnings)
  }

  private func locateDirectory(handle: FileHandle, archiveSize: UInt64) throws -> ZipDirectory {
    guard archiveSize >= 22 else { throw ZipRouteScannerError.malformedEndRecord }
    let tailLength = Int(min(archiveSize, 65_557))
    let tailOffset = archiveSize - UInt64(tailLength)
    let tail = try read(handle, offset: tailOffset, count: tailLength)
    guard let eocdIndex = tail.lastIndex(ofSignature: 0x0605_4b50), tail.count - eocdIndex >= 22 else {
      throw ZipRouteScannerError.malformedEndRecord
    }
    let diskNumber = tail.u16(at: eocdIndex + 4)
    let directoryDisk = tail.u16(at: eocdIndex + 6)
    let entriesOnDisk = tail.u16(at: eocdIndex + 8)
    let entriesTotal = tail.u16(at: eocdIndex + 10)
    let centralSize32 = tail.u32(at: eocdIndex + 12)
    let centralOffset32 = tail.u32(at: eocdIndex + 16)
    guard diskNumber == 0, directoryDisk == 0, entriesOnDisk == entriesTotal else {
      throw ZipRouteScannerError.multiDiskArchiveUnsupported
    }

    if entriesTotal != UInt16.max, centralSize32 != UInt32.max, centralOffset32 != UInt32.max {
      let offset = UInt64(centralOffset32)
      let size = UInt64(centralSize32)
      guard offset <= archiveSize, size <= archiveSize - offset else {
        throw ZipRouteScannerError.malformedCentralDirectory
      }
      return ZipDirectory(offset: offset, size: size, entryCount: UInt64(entriesTotal))
    }

    guard eocdIndex >= 20 else { throw ZipRouteScannerError.malformedEndRecord }
    let locator = tail.u32(at: eocdIndex - 20)
    guard locator == 0x0706_4b50,
          tail.u32(at: eocdIndex - 16) == 0,
          tail.u32(at: eocdIndex - 4) == 1 else {
      throw ZipRouteScannerError.zip64RecordMissing
    }
    let zip64Offset = tail.u64(at: eocdIndex - 12)
    let zip64 = try read(handle, offset: zip64Offset, count: 56)
    guard zip64.u32(at: 0) == 0x0606_4b50,
          zip64.u32(at: 16) == 0,
          zip64.u32(at: 20) == 0,
          zip64.u64(at: 24) == zip64.u64(at: 32) else {
      throw ZipRouteScannerError.malformedZip64Record
    }
    let entryCount = zip64.u64(at: 32)
    let size = zip64.u64(at: 40)
    let offset = zip64.u64(at: 48)
    guard offset <= archiveSize, size <= archiveSize - offset else {
      throw ZipRouteScannerError.malformedCentralDirectory
    }
    return ZipDirectory(offset: offset, size: size, entryCount: entryCount)
  }

  private func zip64Sizes(
    in data: Data.SubSequence,
    needsUncompressedSize: Bool,
    needsCompressedSize: Bool
  ) -> (uncompressed: UInt64?, compressed: UInt64?) {
    let bytes = Data(data)
    var cursor = 0
    while cursor + 4 <= bytes.count {
      let fieldID = bytes.u16(at: cursor)
      let fieldSize = Int(bytes.u16(at: cursor + 2))
      cursor += 4
      guard cursor + fieldSize <= bytes.count else { return (nil, nil) }
      if fieldID == 0x0001 {
        let fieldEnd = cursor + fieldSize
        var valueOffset = cursor
        var uncompressed: UInt64?
        var compressed: UInt64?
        if needsUncompressedSize, valueOffset + 8 <= fieldEnd {
          uncompressed = bytes.u64(at: valueOffset)
          valueOffset += 8
        }
        if needsCompressedSize, valueOffset + 8 <= fieldEnd {
          compressed = bytes.u64(at: valueOffset)
        }
        return (uncompressed, compressed)
      }
      cursor += fieldSize
    }
    return (nil, nil)
  }

  private func read(_ handle: FileHandle, offset: UInt64, count: Int) throws -> Data {
    try handle.seek(toOffset: offset)
    guard let data = try handle.read(upToCount: count), data.count == count else {
      throw ZipRouteScannerError.unexpectedEndOfFile
    }
    return data
  }

  private func isSafeMemberPath(_ path: String) -> Bool {
    guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("\\"), !path.contains("\\"), !path.contains("\0") else {
      return false
    }
    if path.count >= 2, path[path.index(after: path.startIndex)] == ":" { return false }
    return !path.split(separator: "/", omittingEmptySubsequences: false).contains("..")
  }

}

private struct ZipDirectory {
  let offset: UInt64
  let size: UInt64
  let entryCount: UInt64
}

public enum ZipRouteScannerError: Error, LocalizedError, Sendable {
  case malformedEndRecord
  case malformedCentralDirectory
  case multiDiskArchiveUnsupported
  case zip64RecordMissing
  case malformedZip64Record
  case entryLimitExceeded(Int)
  case unexpectedEndOfFile

  public var errorDescription: String? {
    switch self {
    case .malformedEndRecord: return "The ZIP end-of-directory record is missing or malformed."
    case .malformedCentralDirectory: return "The ZIP central directory is malformed or outside the archive bounds."
    case .multiDiskArchiveUnsupported: return "Multi-disk ZIP archives are not supported."
    case .zip64RecordMissing: return "ZIP64 metadata is required but its locator is missing."
    case .malformedZip64Record: return "The ZIP64 end-of-directory record is malformed."
    case .entryLimitExceeded(let limit): return "The archive exceeds the supported entry limit of \(limit)."
    case .unexpectedEndOfFile: return "The archive ended before the expected metadata could be read."
    }
  }
}

private extension Data {
  func u16(at offset: Int) -> UInt16 {
    UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
  }

  func u32(at offset: Int) -> UInt32 {
    UInt32(u16(at: offset)) | (UInt32(u16(at: offset + 2)) << 16)
  }

  func u64(at offset: Int) -> UInt64 {
    UInt64(u32(at: offset)) | (UInt64(u32(at: offset + 4)) << 32)
  }

  func lastIndex(ofSignature signature: UInt32) -> Int? {
    guard count >= 4 else { return nil }
    for offset in stride(from: count - 4, through: 0, by: -1) where u32(at: offset) == signature {
      return offset
    }
    return nil
  }
}
