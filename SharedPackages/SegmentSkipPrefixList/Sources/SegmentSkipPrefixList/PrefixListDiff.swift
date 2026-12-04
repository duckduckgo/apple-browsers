//
//  PrefixListDiff.swift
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
import Foundation

/// A validated diff: prefixes to insert and to delete, each ascending, no duplicates, none in both.
struct PrefixListDiff {
    let header: PrefixListHeader
    let inserts: [UInt32]
    let deletes: [UInt32]

    init(data: Data) throws {
        let header = try PrefixListHeader(validating: data)
        guard header.kind == .diff else { throw PrefixListError.invalid("expected a diff") }
        let insertCount = Int(header.insertCount)
        let values = (0..<(insertCount + Int(header.deleteCount))).map { data.uint32(at: PrefixListHeader.size + 4 * $0) }
        self.header = header
        self.inserts = Array(values[..<insertCount])
        self.deletes = Array(values[insertCount...])
        guard Self.isStrictlyAscending(inserts), Self.isStrictlyAscending(deletes) else {
            throw PrefixListError.invalid("diff list not strictly ascending")
        }
        guard Set(inserts).isDisjoint(with: deletes) else { throw PrefixListError.invalid("prefix both inserted and deleted") }
    }

    private static func isStrictlyAscending(_ values: [UInt32]) -> Bool {
        zip(values, values.dropFirst()).allSatisfy { $0 < $1 }
    }

    /// Writes the full list that results from applying this diff to `base`, streaming it to `url`.
    ///
    /// Phase 1 computes the new offset table from bucket counts; phase 2 merges bucket by bucket through SHA-256.
    /// The new list is never held in memory. Throws if a delete is missing, an insert already exists,
    /// the entry count disagrees with the header, or the checksum does not match.
    func apply(to base: PrefixList, writingTo url: URL) throws {
        let newOffsets = try newOffsetTable(base: base)

        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        var output = HashingWriter(handle: handle)
        let fullHeader = PrefixListHeader(kind: .full, revision: header.revision, checksum: header.checksum, entryCount: header.entryCount)
        try handle.write(contentsOf: fullHeader.encoded)

        for offset in newOffsets {
            try output.append(offset)
        }

        var insertIndex = 0
        var deleteIndex = 0
        for bucket in 0..<PrefixListHeader.bucketCount {
            let bucketInserts = Self.slice(of: inserts, inBucket: bucket, from: &insertIndex)
            let bucketDeletes = Self.slice(of: deletes, inBucket: bucket, from: &deleteIndex)
            try Self.mergeBucket(old: base.remainders(inBucket: bucket), inserts: bucketInserts, deletes: bucketDeletes, into: &output)
        }

        guard try output.finish() == header.checksum else { throw PrefixListError.checksumMismatch }
    }

    private func newOffsetTable(base: PrefixList) throws -> [UInt32] {
        var counts = (0..<PrefixListHeader.bucketCount).map { base.offset($0 + 1) - base.offset($0) }
        inserts.forEach { counts[Int($0 >> 16)] += 1 }
        deletes.forEach { counts[Int($0 >> 16)] -= 1 }

        var offsets: [UInt32] = [0]
        offsets.reserveCapacity(PrefixListHeader.bucketCount + 1)
        var total = 0
        for count in counts {
            guard count >= 0 else { throw PrefixListError.invalid("delete leaves a bucket with a negative count") }
            total += count
            offsets.append(UInt32(total))
        }
        guard total == Int(header.entryCount) else { throw PrefixListError.invalid("entry count does not match after apply") }
        return offsets
    }

    /// Low 16 bits of the ascending `values` that fall into `bucket`, advancing `index` past them.
    private static func slice(of values: [UInt32], inBucket bucket: Int, from index: inout Int) -> ArraySlice<UInt16> {
        let start = index
        while index < values.count, Int(values[index] >> 16) == bucket { index += 1 }
        return values[start..<index].map { UInt16(truncatingIfNeeded: $0) }[...]
    }

    private static func mergeBucket(old: [UInt16], inserts: ArraySlice<UInt16>, deletes: ArraySlice<UInt16>, into output: inout HashingWriter) throws {
        var inserts = inserts
        var deletes = deletes
        for value in old {
            while let insert = inserts.first, insert < value {
                try output.append(insert)
                inserts.removeFirst()
            }
            if inserts.first == value { throw PrefixListError.invalid("inserted prefix already exists") }
            if let delete = deletes.first, delete < value { throw PrefixListError.invalid("deleted prefix does not exist") }
            if deletes.first == value {
                deletes.removeFirst()
                continue
            }
            try output.append(value)
        }
        guard deletes.isEmpty else { throw PrefixListError.invalid("deleted prefix does not exist") }
        for insert in inserts {
            try output.append(insert)
        }
    }
}

/// Buffers little-endian values, hashes them and writes them in ~64 KB chunks.
private struct HashingWriter {
    private static let bufferSize = 64 * 1024

    let handle: FileHandle
    private var hasher = SHA256()
    private var buffer = Data()

    init(handle: FileHandle) {
        self.handle = handle
        buffer.reserveCapacity(Self.bufferSize)
    }

    mutating func append<T: FixedWidthInteger>(_ value: T) throws {
        buffer.appendLittleEndian(value)
        if buffer.count >= Self.bufferSize { try flush() }
    }

    /// Flushes and returns the checksum of everything appended, read like the header's checksum.
    mutating func finish() throws -> UInt32 {
        try flush()
        return Data(hasher.finalize().prefix(4)).uint32(at: 0)
    }

    private mutating func flush() throws {
        hasher.update(data: buffer)
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}
