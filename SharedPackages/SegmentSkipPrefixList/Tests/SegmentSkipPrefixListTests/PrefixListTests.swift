//
//  PrefixListTests.swift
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

import Foundation
import Testing
@testable import SegmentSkipPrefixList

struct PrefixListTests {

    private typealias Fixtures = PrefixListFixtures

    // Bucket 0, last bucket, two entries sharing a bucket, and an entry in the middle.
    private let prefixes: [UInt32] = [0x0000_0000, 0x0000_0005, 0x1234_0001, 0x1234_ABCD, 0xFFFF_FFFF]

    // MARK: - Prefix

    @available(iOS 16, macOS 13, *)
    @Test("Prefix is the first 4 bytes of SHA-256(videoID), big-endian", .timeLimit(.minutes(1)))
    func prefixForVideoID() {
        #expect(PrefixList.prefix(forVideoID: "dQw4w9WgXcQ") == 0x5F6B_0B4E)
    }

    // MARK: - Lookup

    @available(iOS 16, macOS 13, *)
    @Test("Lookup finds every stored prefix, including the first and last buckets", .timeLimit(.minutes(1)))
    func lookupFindsStoredPrefixes() throws {
        let list = try PrefixList(data: Fixtures.fullList(prefixes, revision: 7))
        #expect(list.revision == 7)
        #expect(list.entryCount == prefixes.count)
        for prefix in prefixes {
            #expect(list.contains(prefix: prefix))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Lookup rejects prefixes that are not stored, in empty and non-empty buckets", .timeLimit(.minutes(1)))
    func lookupRejectsMissingPrefixes() throws {
        let list = try PrefixList(data: Fixtures.fullList(prefixes))
        for prefix: UInt32 in [0x0000_0001, 0x1234_0000, 0x1234_0002, 0x1234_FFFF, 0x1235_0001, 0xFFFF_FFFE, 0x8000_0000] {
            #expect(!list.contains(prefix: prefix))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Lookup by video ID hashes the ID", .timeLimit(.minutes(1)))
    func lookupByVideoID() throws {
        let list = try PrefixList(data: Fixtures.fullList([PrefixList.prefix(forVideoID: "dQw4w9WgXcQ")]))
        #expect(list.contains(videoID: "dQw4w9WgXcQ"))
        #expect(!list.contains(videoID: "aaaaaaaaaaa"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("An empty list is valid and contains nothing", .timeLimit(.minutes(1)))
    func emptyList() throws {
        let list = try PrefixList(data: Fixtures.fullList([]))
        try list.validateContents()
        #expect(!list.contains(prefix: 0))
    }

    // MARK: - Header validation

    @available(iOS 16, macOS 13, *)
    @Test("A file shorter than the header is rejected", .timeLimit(.minutes(1)))
    func tooShort() {
        #expect(throws: PrefixListError.invalid("file shorter than the header")) {
            try PrefixList(data: Fixtures.fullList(prefixes).prefix(27))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A bad magic is rejected", .timeLimit(.minutes(1)))
    func badMagic() {
        #expect(throws: PrefixListError.invalid("bad magic")) {
            try PrefixList(data: Fixtures.fullList(prefixes).replacing(at: 0, with: Array("SBPX".utf8)))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unsupported version is reported as such", .timeLimit(.minutes(1)))
    func unsupportedVersion() {
        #expect(throws: PrefixListError.unsupportedVersion(2)) {
            try PrefixList(data: Fixtures.fullList(prefixes).replacing(at: 4, with: [2]))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A type other than full or diff is rejected", .timeLimit(.minutes(1)))
    func unknownType() {
        #expect(throws: PrefixListError.invalid("unknown type")) {
            try PrefixList(data: Fixtures.fullList(prefixes).replacing(at: 5, with: [2]))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A non-zero reserved field is rejected", .timeLimit(.minutes(1)))
    func reservedNotZero() {
        #expect(throws: PrefixListError.invalid("reserved is not 0")) {
            try PrefixList(data: Fixtures.fullList(prefixes).replacing(at: 6, with: [1, 0]))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A size that does not match the counts is rejected", .timeLimit(.minutes(1)), arguments: [-1, 1])
    func sizeMismatch(delta: Int) {
        var data = Fixtures.fullList(prefixes)
        if delta < 0 { data.removeLast() } else { data.append(0) }
        #expect(throws: PrefixListError.invalid("size does not match the counts")) {
            try PrefixList(data: data)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A full list with insert or delete counts is rejected", .timeLimit(.minutes(1)))
    func fullListWithDiffCounts() {
        let data = Fixtures.header(type: 0, revision: 1, checksum: 0, entryCount: 0, insertCount: 1)
            + Data(count: PrefixListHeader.offsetTableSize)
        #expect(throws: PrefixListError.invalid("full list with insert or delete counts")) {
            try PrefixList(data: data)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A diff is not accepted as a full list", .timeLimit(.minutes(1)))
    func diffAsFullList() {
        #expect(throws: PrefixListError.invalid("expected a full list")) {
            try PrefixList(data: Fixtures.diff(from: [], inserts: [1], deletes: []))
        }
    }

    // MARK: - Offset table

    @available(iOS 16, macOS 13, *)
    @Test("offsets[0] must be 0", .timeLimit(.minutes(1)))
    func firstOffsetNotZero() {
        let data = Fixtures.fullList(prefixes).replacing(at: PrefixListHeader.size, with: [1, 0, 0, 0])
        #expect(throws: PrefixListError.invalid("offsets[0] is not 0")) {
            try PrefixList(data: data)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("offsets[65536] must equal the entry count", .timeLimit(.minutes(1)))
    func lastOffsetNotEntryCount() {
        let lastOffset = PrefixListHeader.size + 4 * PrefixListHeader.bucketCount
        let data = Fixtures.fullList(prefixes).replacing(at: lastOffset, with: [4, 0, 0, 0])
        #expect(throws: PrefixListError.invalid("last offset is not the entry count")) {
            try PrefixList(data: data)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Offsets must not decrease", .timeLimit(.minutes(1)))
    func decreasingOffsets() {
        // offsets[1] = 2 (two entries in bucket 0); raise it above offsets[2].
        let data = Fixtures.fullList(prefixes).replacing(at: PrefixListHeader.size + 4, with: [4, 0, 0, 0])
        #expect(throws: PrefixListError.invalid("offsets decrease")) {
            try PrefixList(data: data)
        }
    }

    // MARK: - Contents

    @available(iOS 16, macOS 13, *)
    @Test("Remainders must be strictly increasing within a bucket", .timeLimit(.minutes(1)), arguments: [[0x05, 0x00] as [UInt8], [0x06, 0x00]])
    func unorderedRemainders(firstRemainder: [UInt8]) throws {
        // Bucket 0 holds remainders 0x0000 and 0x0005; make the first equal to or larger than the second.
        let start = PrefixListHeader.size + PrefixListHeader.offsetTableSize
        let list = try PrefixList(data: Fixtures.fullList(prefixes).replacing(at: start, with: firstRemainder))
        #expect(throws: PrefixListError.invalid("remainders not strictly increasing")) {
            try list.validateContents()
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A checksum that does not match the contents is rejected", .timeLimit(.minutes(1)))
    func checksumMismatch() throws {
        let list = try PrefixList(data: Fixtures.fullList(prefixes, checksum: 0xDEAD_BEEF))
        #expect(throws: PrefixListError.checksumMismatch) {
            try list.validateContents()
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A valid list passes the full check", .timeLimit(.minutes(1)))
    func validContents() throws {
        try PrefixList(data: Fixtures.fullList(prefixes)).validateContents()
    }
}
