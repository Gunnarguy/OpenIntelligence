//
//  ZIPArchive.swift
//  OpenIntelligence
//
//  Moved from DocumentProcessor.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import Foundation
import os
import CryptoKit
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers
import Vision
import CoreImage
import Metal
import Tokenizers
import Compression
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - ZIP Archive Helper for Office Documents

/// Lightweight ZIP archive reader for extracting Office XML content
/// Uses Foundation's compression framework for memory-efficient extraction
nonisolated final class ZIPArchive {
    private let fileHandle: FileHandle
    private let fileSize: UInt64
    private var centralDirectory: [String: CentralDirectoryEntry] = [:]
    /// The parts asked for that the archive lists and that could not be read whole. Through 5.9 a damaged part was left
    /// out, or read as far as it went, and nothing said so (2026-12-24).
    private(set) var damagedParts: Set<String> = []

    nonisolated struct CentralDirectoryEntry {
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let localHeaderOffset: UInt64
        let compressionMethod: UInt16
        let checksum: UInt32
    }

    init?(url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        self.fileHandle = handle

        // Get file size
        do {
            let endOffset = try handle.seekToEnd()
            self.fileSize = endOffset
            try handle.seek(toOffset: 0)
        } catch {
            try? handle.close()
            return nil
        }

        // Parse central directory
        if !parseCentralDirectory() {
            try? handle.close()
            return nil
        }
    }

    deinit {
        try? fileHandle.close()
    }

    /// Extract a file from the archive as a string
    func extractString(path: String) -> String? {
        guard let data = extractData(path: path) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else {
            damagedParts.insert(path)
            return nil
        }
        return text
    }

    /// Extract a file from the archive as data. What can be read of a damaged part is returned, and the part is named in
    /// `damagedParts`.
    func extractData(path: String) -> Data? {
        guard let entry = centralDirectory[path] else { return nil }
        let data = readData(of: entry)
        if data.map({ Self.isWhole($0, entry: entry) }) != true {
            damagedParts.insert(path)
            Log.warning("[ZIPArchive] \(path) is damaged", category: .ingestion)
        }
        return data
    }

    private static func isWhole(_ data: Data, entry: CentralDirectoryEntry) -> Bool {
        // A checksum of 0 is one that was not written.
        UInt64(data.count) == entry.uncompressedSize && (entry.checksum == 0 || crc32(data) == entry.checksum)
    }

    private func readData(of entry: CentralDirectoryEntry) -> Data? {
        guard entry.uncompressedSize > 0 else { return Data() }
        guard entry.localHeaderOffset < fileSize else { return nil }
        do {
            try fileHandle.seek(toOffset: entry.localHeaderOffset)

            // Read local file header
            guard let localHeader = try fileHandle.read(upToCount: 30) else { return nil }
            guard localHeader.count >= 30 else { return nil }

            // Parse local header to get filename length and extra field length
            let filenameLength = UInt16(localHeader[26]) | (UInt16(localHeader[27]) << 8)
            let extraLength = UInt16(localHeader[28]) | (UInt16(localHeader[29]) << 8)

            // Skip filename and extra field
            let dataOffset = entry.localHeaderOffset + 30 + UInt64(filenameLength) + UInt64(extraLength)
            guard dataOffset < fileSize else { return nil }
            try fileHandle.seek(toOffset: dataOffset)

            // Read compressed data
            let compressedSize = Int(min(entry.compressedSize, fileSize - dataOffset))
            guard let compressedData = try fileHandle.read(upToCount: compressedSize) else { return nil }

            // Decompress if needed
            if entry.compressionMethod == 0 {
                // Stored (no compression)
                return compressedData
            } else if entry.compressionMethod == 8 {
                // Deflate compression. It makes nothing more than 1,032 times smaller, so a larger stated size is not
                // true, and no buffer is made for it.
                guard entry.uncompressedSize <= UInt64(compressedData.count + 16) * 1_032 else { return nil }
                return decompressDeflate(compressedData, uncompressedSize: Int(entry.uncompressedSize))
            }

            return nil
        } catch {
            return nil
        }
    }

    private func parseCentralDirectory() -> Bool {
        // Find End of Central Directory record (search from end)
        let searchSize = min(65557, Int(fileSize))  // Max comment size + EOCD size
        let searchStart = fileSize - UInt64(searchSize)

        do {
            try fileHandle.seek(toOffset: searchStart)
            guard let searchData = try fileHandle.read(upToCount: searchSize) else { return false }

            // Look for EOCD signature (0x06054b50) from the end
            var eocdOffset: Int?
            for i in stride(from: searchData.count - 22, through: 0, by: -1) {
                if searchData[i] == 0x50 && searchData[i+1] == 0x4b &&
                   searchData[i+2] == 0x05 && searchData[i+3] == 0x06 {
                    eocdOffset = i
                    break
                }
            }

            guard let offset = eocdOffset else { return false }

            // Parse EOCD
            let cdEntries = UInt16(searchData[offset + 10]) | (UInt16(searchData[offset + 11]) << 8)
            let cdSize = UInt32(searchData[offset + 12]) | (UInt32(searchData[offset + 13]) << 8) |
                         (UInt32(searchData[offset + 14]) << 16) | (UInt32(searchData[offset + 15]) << 24)
            let cdOffset = UInt32(searchData[offset + 16]) | (UInt32(searchData[offset + 17]) << 8) |
                           (UInt32(searchData[offset + 18]) << 16) | (UInt32(searchData[offset + 19]) << 24)

            // Read central directory
            try fileHandle.seek(toOffset: UInt64(cdOffset))
            guard let cdData = try fileHandle.read(upToCount: Int(cdSize)) else { return false }

            // Parse central directory entries
            var pos = 0
            for _ in 0..<cdEntries {
                guard pos + 46 <= cdData.count else { break }

                // Check signature
                guard cdData[pos] == 0x50 && cdData[pos+1] == 0x4b &&
                      cdData[pos+2] == 0x01 && cdData[pos+3] == 0x02 else { break }

                let compressionMethod = UInt16(cdData[pos + 10]) | (UInt16(cdData[pos + 11]) << 8)
                let compressedSize = UInt32(cdData[pos + 20]) | (UInt32(cdData[pos + 21]) << 8) |
                                     (UInt32(cdData[pos + 22]) << 16) | (UInt32(cdData[pos + 23]) << 24)
                let uncompressedSize = UInt32(cdData[pos + 24]) | (UInt32(cdData[pos + 25]) << 8) |
                                       (UInt32(cdData[pos + 26]) << 16) | (UInt32(cdData[pos + 27]) << 24)
                let filenameLength = UInt16(cdData[pos + 28]) | (UInt16(cdData[pos + 29]) << 8)
                let extraLength = UInt16(cdData[pos + 30]) | (UInt16(cdData[pos + 31]) << 8)
                let commentLength = UInt16(cdData[pos + 32]) | (UInt16(cdData[pos + 33]) << 8)
                let localHeaderOffset = UInt32(cdData[pos + 42]) | (UInt32(cdData[pos + 43]) << 8) |
                                        (UInt32(cdData[pos + 44]) << 16) | (UInt32(cdData[pos + 45]) << 24)

                // Extract filename
                let filenameStart = pos + 46
                let filenameEnd = filenameStart + Int(filenameLength)
                guard filenameEnd <= cdData.count else { break }

                let checksum = UInt32(cdData[pos + 16]) | (UInt32(cdData[pos + 17]) << 8) |
                               (UInt32(cdData[pos + 18]) << 16) | (UInt32(cdData[pos + 19]) << 24)
                let extraEnd = min(filenameEnd + Int(extraLength), cdData.count)
                // A size or an offset written as all ones is in the entry's ZIP64 field instead, in this order.
                var large = Self.zip64Values(in: cdData[filenameEnd..<extraEnd])
                func value(_ stated: UInt32) -> UInt64 {
                    stated == .max && !large.isEmpty ? large.removeFirst() : UInt64(stated)
                }
                let fullUncompressedSize = value(uncompressedSize)
                let fullCompressedSize = value(compressedSize)
                let fullOffset = value(localHeaderOffset)

                if let filename = String(data: cdData[filenameStart..<filenameEnd], encoding: .utf8) {
                    centralDirectory[filename] = CentralDirectoryEntry(
                        compressedSize: fullCompressedSize,
                        uncompressedSize: fullUncompressedSize,
                        localHeaderOffset: fullOffset,
                        compressionMethod: compressionMethod,
                        checksum: checksum
                    )
                }

                pos = filenameEnd + Int(extraLength) + Int(commentLength)
            }

            return !centralDirectory.isEmpty
        } catch {
            return false
        }
    }

    /// The eight-byte numbers of the ZIP64 field (header 1) in a directory entry's extra field.
    private static func zip64Values(in extra: Data) -> [UInt64] {
        let bytes = [UInt8](extra)
        var start = 0
        while start + 4 <= bytes.count {
            let length = Int(bytes[start + 2]) | (Int(bytes[start + 3]) << 8)
            if bytes[start] == 1, bytes[start + 1] == 0 {
                let field = bytes[(start + 4)..<min(start + 4 + length, bytes.count)]
                return stride(from: field.startIndex, to: field.endIndex - 7, by: 8).map { offset in
                    (0..<8).reduce(UInt64(0)) { $0 | (UInt64(field[offset + $1]) << (8 * UInt64($1))) }
                }
            }
            start += 4 + length
        }
        return []
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    /// The checksum a ZIP directory gives for a part's contents (CRC-32).
    private static func crc32(_ data: Data) -> UInt32 {
        let table = crcTable
        var crc = UInt32.max
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        }
        return ~crc
    }

    /// Decompress deflate-compressed data using Compression framework
    private func decompressDeflate(_ data: Data, uncompressedSize: Int) -> Data? {
        // Use raw deflate (not zlib wrapped)
        var decompressed = Data(count: uncompressedSize)
        let result = decompressed.withUnsafeMutableBytes { destBuffer in
            data.withUnsafeBytes { srcBuffer -> Int in
                guard let destination = destBuffer.bindMemory(to: UInt8.self).baseAddress,
                    let source = srcBuffer.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                return compression_decode_buffer(
                    destination,
                    uncompressedSize,
                    source,
                    data.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }

        return result > 0 ? Data(decompressed.prefix(result)) : nil
    }
}
