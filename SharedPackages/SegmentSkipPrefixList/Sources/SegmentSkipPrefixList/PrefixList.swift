//
//  PrefixList.swift
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import CryptoKit
import DDGError
import Foundation

public enum PrefixListError: DDGError {
    /// The file breaks a rule of the format; the string says which, for logs.
    case invalid(String)
    /// A newer format version than this client reads. Keep the current list and wait for the next scheduled check.
    case unsupportedVersion(UInt8)
    case checksumMismatch

    public static let errorDomain = "com.duckduckgo.segmentSkip.prefixList.format"

    public var errorCode: Int {
        switch self {
        case .invalid: return 1
        case .unsupportedVersion: return 2
        case .checksumMismatch: return 3
        }
    }

    public var description: String {
        switch self {
        case .invalid(let rule): return "PrefixListError.invalid(\(rule))"
        case .unsupportedVersion(let version): return "PrefixListError.unsupportedVersion(\(version))"
        case .checksumMismatch: return "PrefixListError.checksumMismatch"
        }
    }

    /// The `reason` parameter of the validation error pixel.
    var pixelReason: String {
        switch self {
        case .invalid: return "decode_error"
        case .checksumMismatch: return "checksum_mismatch"
        case .unsupportedVersion: return "unknown"
        }
    }
}

/// Binary format v1. All integers are unsigned little-endian.
///
/// Header (28 bytes): magic "SBPL", version UInt8, type UInt8 (0 full, 1 diff), reserved UInt16,
/// revision UInt32, checksum (4 bytes), entry count N UInt32, insert count A UInt32, delete count B UInt32.
/// Full list: header, offsets UInt32[65537], remainders UInt16[N]. Diff: header, inserts UInt32[A], deletes UInt32[B].
///
/// Spec: https://app.asana.com/1/137249556945/task/1220603832155701
struct PrefixListHeader: Equatable {
    enum Kind: UInt8 {
        case full = 0
        case diff = 1
    }

    static let size = 28
    static let magic = Data("SBPL".utf8)
    static let supportedVersion: UInt8 = 1
    static let bucketCount = 65536
    static let offsetTableSize = (bucketCount + 1) * 4

    var kind: Kind
    var revision: UInt32
    /// First 4 bytes of SHA-256 over the full-list file after the header, read the same way as the computed value.
    var checksum: UInt32
    var entryCount: UInt32
    var insertCount: UInt32
    var deleteCount: UInt32

    var expectedFileSize: Int {
        switch kind {
        case .full: return Self.size + Self.offsetTableSize + 2 * Int(entryCount)
        case .diff: return Self.size + 4 * (Int(insertCount) + Int(deleteCount))
        }
    }

    init(kind: Kind, revision: UInt32, checksum: UInt32, entryCount: UInt32, insertCount: UInt32 = 0, deleteCount: UInt32 = 0) {
        self.kind = kind
        self.revision = revision
        self.checksum = checksum
        self.entryCount = entryCount
        self.insertCount = insertCount
        self.deleteCount = deleteCount
    }

    /// Reads the header and checks it against the size of the whole file.
    init(validating data: Data) throws {
        guard data.count >= Self.size else { throw PrefixListError.invalid("file shorter than the header") }
        guard data.prefix(4) == Self.magic else { throw PrefixListError.invalid("bad magic") }
        let version = data.byte(at: 4)
        guard version == Self.supportedVersion else { throw PrefixListError.unsupportedVersion(version) }
        guard let kind = Kind(rawValue: data.byte(at: 5)) else { throw PrefixListError.invalid("unknown type") }
        guard data.uint16(at: 6) == 0 else { throw PrefixListError.invalid("reserved is not 0") }

        self.init(kind: kind,
                  revision: data.uint32(at: 8),
                  checksum: data.uint32(at: 12),
                  entryCount: data.uint32(at: 16),
                  insertCount: data.uint32(at: 20),
                  deleteCount: data.uint32(at: 24))

        guard data.count == expectedFileSize else { throw PrefixListError.invalid("size does not match the counts") }
        guard kind == .diff || (insertCount == 0 && deleteCount == 0) else {
            throw PrefixListError.invalid("full list with insert or delete counts")
        }
    }

    var encoded: Data {
        var data = Self.magic
        data.append(contentsOf: [Self.supportedVersion, kind.rawValue, 0, 0])
        for value in [revision, checksum, entryCount, insertCount, deleteCount] {
            data.appendLittleEndian(value)
        }
        return data
    }
}

/// A validated full list, memory-mapped from disk. Lookups read only the pages they touch.
public final class PrefixList: @unchecked Sendable {

    public let revision: UInt32
    public var entryCount: Int { Int(header.entryCount) }

    let header: PrefixListHeader
    /// Mapped file contents; immutable, so concurrent reads are safe.
    private let data: Data

    /// Maps the file and runs the cheap checks: header, size and offset table.
    /// Remainder order and the checksum are checked by `validateContents()` when a file is written.
    public convenience init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    init(data: Data) throws {
        let header = try PrefixListHeader(validating: data)
        guard header.kind == .full else { throw PrefixListError.invalid("expected a full list") }
        self.header = header
        self.revision = header.revision
        self.data = data
        try validateOffsets()
    }

    /// SHA-256 based prefix of a video ID: first 4 bytes of the digest, big-endian.
    public static func prefix(forVideoID videoID: String) -> UInt32 {
        SHA256.hash(data: Data(videoID.utf8)).prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    public func contains(videoID: String) -> Bool {
        contains(prefix: Self.prefix(forVideoID: videoID))
    }

    public func contains(prefix: UInt32) -> Bool {
        let bucket = Int(prefix >> 16)
        let remainder = UInt16(truncatingIfNeeded: prefix)
        var low = offset(bucket)
        var high = offset(bucket + 1)
        while low < high {
            let mid = (low + high) / 2
            let value = self.remainder(at: mid)
            if value == remainder { return true }
            if value < remainder { low = mid + 1 } else { high = mid }
        }
        return false
    }

    func offset(_ bucket: Int) -> Int {
        Int(data.uint32(at: PrefixListHeader.size + 4 * bucket))
    }

    func remainder(at index: Int) -> UInt16 {
        data.uint16(at: PrefixListHeader.size + PrefixListHeader.offsetTableSize + 2 * index)
    }

    /// Remainders of one bucket, in file order.
    func remainders(inBucket bucket: Int) -> [UInt16] {
        (offset(bucket)..<offset(bucket + 1)).map(remainder(at:))
    }

    private func validateOffsets() throws {
        guard offset(0) == 0 else { throw PrefixListError.invalid("offsets[0] is not 0") }
        guard offset(PrefixListHeader.bucketCount) == entryCount else { throw PrefixListError.invalid("last offset is not the entry count") }
        var previous = 0
        for bucket in 1...PrefixListHeader.bucketCount {
            let current = offset(bucket)
            guard current >= previous else { throw PrefixListError.invalid("offsets decrease") }
            previous = current
        }
    }

    /// Full check, run once on every file before it replaces the stored list.
    func validateContents() throws {
        let remaindersStart = PrefixListHeader.size + PrefixListHeader.offsetTableSize
        // One buffer access for all 3M+ remainders; `remainder(at:)` per entry is too slow here.
        let isOrdered = data.withUnsafeBytes { bytes in
            for bucket in 0..<PrefixListHeader.bucketCount {
                var previous = -1
                for index in offset(bucket)..<offset(bucket + 1) {
                    let value = Int(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: remaindersStart + 2 * index, as: UInt16.self)))
                    guard value > previous else { return false }
                    previous = value
                }
            }
            return true
        }
        guard isOrdered else { throw PrefixListError.invalid("remainders not strictly increasing") }
        let digest = SHA256.hash(data: data[(data.startIndex + PrefixListHeader.size)...])
        guard Data(digest.prefix(4)).uint32(at: 0) == header.checksum else { throw PrefixListError.checksumMismatch }
    }
}

extension Data {
    func byte(at offset: Int) -> UInt8 {
        self[startIndex + offset]
    }

    func uint16(at offset: Int) -> UInt16 {
        UInt16(littleEndian: withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self) })
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(littleEndian: withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) })
    }

    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
