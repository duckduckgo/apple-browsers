//
//  PrefixListFixtures.swift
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
@testable import SegmentSkipPrefixList

/// Builds v1 files from plain prefix lists, written independently of the code under test.
enum PrefixListFixtures {

    /// Full list file. `checksum` overrides the computed one.
    static func fullList(_ prefixes: [UInt32], revision: UInt32 = 1, checksum: UInt32? = nil) -> Data {
        let sorted = Set(prefixes).sorted()
        var body = Data()
        var index = 0
        for bucket in 0...65536 {
            while index < sorted.count, Int(sorted[index] >> 16) < bucket {
                index += 1
            }
            body.append(littleEndian: UInt32(index))
        }
        sorted.forEach { body.append(littleEndian: UInt16(truncatingIfNeeded: $0)) }
        return header(type: 0, revision: revision, checksum: checksum ?? self.checksum(of: body), entryCount: UInt32(sorted.count)) + body
    }

    /// Diff from `base` to `base + inserts - deletes`, with the checksum and entry count of that result.
    static func diff(from base: [UInt32], inserts: [UInt32], deletes: [UInt32], revision: UInt32 = 2,
                     checksum: UInt32? = nil, entryCount: UInt32? = nil) -> Data {
        let result = Set(base).union(inserts).subtracting(deletes).sorted()
        let resultFile = fullList(result, revision: revision)
        var data = header(type: 1,
                          revision: revision,
                          checksum: checksum ?? resultFile.uint32(at: 12),
                          entryCount: entryCount ?? UInt32(result.count),
                          insertCount: UInt32(inserts.count),
                          deleteCount: UInt32(deletes.count))
        (inserts + deletes).forEach { data.append(littleEndian: $0) }
        return data
    }

    static func header(magic: String = "SBPL", version: UInt8 = 1, type: UInt8, reserved: UInt16 = 0, revision: UInt32,
                       checksum: UInt32, entryCount: UInt32, insertCount: UInt32 = 0, deleteCount: UInt32 = 0) -> Data {
        var data = Data(magic.utf8)
        data.append(contentsOf: [version, type])
        data.append(littleEndian: reserved)
        [revision, checksum, entryCount, insertCount, deleteCount].forEach { data.append(littleEndian: $0) }
        return data
    }

    static func checksum(of body: Data) -> UInt32 {
        Data(SHA256.hash(data: body).prefix(4)).uint32(at: 0)
    }

    static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SegmentSkipPrefixListTests-\(UUID().uuidString)")
    }
}

extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    func replacing(at offset: Int, with bytes: [UInt8]) -> Data {
        var copy = self
        copy.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        return copy
    }
}
