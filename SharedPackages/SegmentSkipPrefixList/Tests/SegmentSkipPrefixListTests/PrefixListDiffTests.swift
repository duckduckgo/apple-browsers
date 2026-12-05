//
//  PrefixListDiffTests.swift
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

struct PrefixListDiffTests {

    private typealias Fixtures = PrefixListFixtures

    private let base: [UInt32] = [0x0000_0001, 0x0000_0009, 0x1234_0010, 0xFFFF_FFF0]
    private let outputURL = Fixtures.temporaryDirectory().appendingPathExtension("bin")

    private func apply(_ diffData: Data) throws -> PrefixList {
        let diff = try PrefixListDiff(data: diffData)
        try diff.apply(to: try PrefixList(data: Fixtures.fullList(base)), writingTo: outputURL)
        return try PrefixList(contentsOf: outputURL)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Applying a diff writes the same file the server builds for the new revision", .timeLimit(.minutes(1)))
    func applyMatchesExpectedFile() throws {
        let inserts: [UInt32] = [0x0000_0000, 0x0000_0005, 0x0000_000A, 0x5555_0000, 0xFFFF_FFFF]
        let deletes: [UInt32] = [0x0000_0009, 0x1234_0010]
        let list = try apply(Fixtures.diff(from: base, inserts: inserts, deletes: deletes, revision: 9))

        let expected = Set(base).union(inserts).subtracting(deletes).sorted()
        #expect(try Data(contentsOf: outputURL) == Fixtures.fullList(expected, revision: 9))
        #expect(list.revision == 9)
        try list.validateContents()
        expected.forEach { #expect(list.contains(prefix: $0)) }
        deletes.forEach { #expect(!list.contains(prefix: $0)) }
    }

    @available(iOS 16, macOS 13, *)
    @Test("An empty diff only moves the revision", .timeLimit(.minutes(1)))
    func emptyDiff() throws {
        let list = try apply(Fixtures.diff(from: base, inserts: [], deletes: [], revision: 3))
        #expect(list.revision == 3)
        #expect(try Data(contentsOf: outputURL) == Fixtures.fullList(base, revision: 3))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A checksum that does not match the merged list is rejected", .timeLimit(.minutes(1)))
    func checksumMismatch() {
        #expect(throws: PrefixListError.checksumMismatch) {
            try apply(Fixtures.diff(from: base, inserts: [0x0000_0002], deletes: [], checksum: 0xDEAD_BEEF))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Deleting a prefix that is not stored is rejected", .timeLimit(.minutes(1)), arguments: [0x0000_0000 as UInt32, 0x0000_0005, 0x0000_000F, 0x7777_0000])
    func deleteMissingPrefix(prefix: UInt32) {
        // The entry count still adds up when the bucket is not empty, so the merge itself must catch it.
        let diff = Fixtures.diff(from: base, inserts: [], deletes: [prefix], entryCount: UInt32(base.count - 1))
        #expect(throws: PrefixListError.self) {
            try apply(diff)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Inserting a prefix that is already stored is rejected", .timeLimit(.minutes(1)))
    func insertExistingPrefix() {
        let diff = Fixtures.diff(from: base, inserts: [0x1234_0010], deletes: [], entryCount: UInt32(base.count + 1))
        #expect(throws: PrefixListError.invalid("inserted prefix already exists")) {
            try apply(diff)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A delete that would leave a bucket with a negative count is rejected", .timeLimit(.minutes(1)))
    func negativeBucketCount() {
        let diff = Fixtures.diff(from: base, inserts: [], deletes: [0x7777_0000], entryCount: UInt32(base.count - 1))
        #expect(throws: PrefixListError.invalid("delete leaves a bucket with a negative count")) {
            try apply(diff)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("An entry count that does not match the result is rejected", .timeLimit(.minutes(1)))
    func entryCountMismatch() {
        let diff = Fixtures.diff(from: base, inserts: [0x0000_0002], deletes: [], entryCount: UInt32(base.count))
        #expect(throws: PrefixListError.invalid("entry count does not match after apply")) {
            try apply(diff)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Diff lists must be strictly ascending", .timeLimit(.minutes(1)), arguments: [
        ([0x0000_0003, 0x0000_0002], []),
        ([0x0000_0002, 0x0000_0002], []),
        ([], [0x1234_0010, 0x0000_0009])
    ] as [([UInt32], [UInt32])])
    func unorderedDiffLists(inserts: [UInt32], deletes: [UInt32]) {
        #expect(throws: PrefixListError.invalid("diff list not strictly ascending")) {
            try PrefixListDiff(data: Fixtures.diff(from: base, inserts: inserts, deletes: deletes))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A prefix may not be both inserted and deleted", .timeLimit(.minutes(1)))
    func prefixInBothLists() {
        #expect(throws: PrefixListError.invalid("prefix both inserted and deleted")) {
            try PrefixListDiff(data: Fixtures.diff(from: base, inserts: [0x0000_0009], deletes: [0x0000_0009]))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A full list is not accepted as a diff", .timeLimit(.minutes(1)))
    func fullListAsDiff() {
        #expect(throws: PrefixListError.invalid("expected a diff")) {
            try PrefixListDiff(data: Fixtures.fullList(base))
        }
    }
}
