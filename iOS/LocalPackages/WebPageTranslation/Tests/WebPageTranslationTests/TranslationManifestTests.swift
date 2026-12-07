//
//  TranslationManifestTests.swift
//  DuckDuckGo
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
import LocalModels
@testable import WebPageTranslation

@Suite
struct TranslationManifestTests {

    private let fixture: Data

    init() throws {
        let url = try #require(Bundle.module.url(forResource: "models", withExtension: "json", subdirectory: "Fixtures"))
        fixture = try Data(contentsOf: url)
    }

    @available(iOS 16, macOS 13, *)
    @Test("decodes the manifest and ignores keys it doesn't know", .timeLimit(.minutes(1)))
    func decodesFixtureAndIgnoresUnknownKeys() throws {
        let manifest = try TranslationManifest.decode(fixture)

        #expect(manifest.models.keys.sorted() == ["en-de", "fr-en"])
        #expect(manifest.models["fr-en"]?.files.count == 3)
        #expect(manifest.models["en-de"]?.files.count == 4)
    }

    @available(iOS 16, macOS 13, *)
    @Test("a newer schema version is rejected", .timeLimit(.minutes(1)))
    func rejectsNewerSchema() throws {
        let newer = Data(#"{"schemaVersion": 2, "baseUrl": "https://models.test/", "models": {}}"#.utf8)

        #expect(throws: TranslationManifestError.unsupportedSchemaVersion(2)) { try TranslationManifest.decode(newer) }
    }

    @available(iOS 16, macOS 13, *)
    @Test("a bundle's files come from baseUrl and are named after their role, keeping their extension", .timeLimit(.minutes(1)))
    func bundleNamesFilesByRole() throws {
        let bundle = try #require(try TranslationManifest.decode(fixture).bundle(for: "fr-en"))
        let model = try #require(bundle.files.first { $0.name == "model.bin" })

        #expect(bundle.id == "fr-en")
        #expect(bundle.version == "3.0")
        #expect(bundle.files.map(\.name) == ["lexicalShortlist.bin", "model.bin", "vocab.spm"])
        #expect(model.url == URL(string: "https://models.test/translations/models/fr-en/3.0/base-memory/model.fren.intgemm.alphas.bin.zst"))
        #expect(model.size == 300)
        #expect(model.sha256 == "aa")
    }

    @available(iOS 16, macOS 13, *)
    @Test("a pair the manifest doesn't list has no bundle", .timeLimit(.minutes(1)))
    func unknownPairHasNoBundle() throws {
        #expect(try TranslationManifest.decode(fixture).bundle(for: "xx-en") == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("a pair with one vocabulary passes it for both languages", .timeLimit(.minutes(1)))
    func modelSpecUsesSharedVocab() throws {
        let folder = try Self.folder(containing: ["model.bin", "vocab.spm", "lexicalShortlist.bin"])
        let spec = Self.pair(files: ["model": "a/model.bin", "vocab": "a/vocab.spm", "lexicalShortlist": "a/lex.bin"])
            .modelSpec(in: folder)

        #expect(spec.sourceLang == "fr")
        #expect(spec.targetLang == "en")
        #expect(spec.modelPath == folder.appendingPathComponent("model.bin").path)
        #expect(spec.vocabPaths == [folder.appendingPathComponent("vocab.spm").path])
        #expect(spec.shortlistPath == folder.appendingPathComponent("lexicalShortlist.bin").path)
    }

    @available(iOS 16, macOS 13, *)
    @Test("a pair with split vocabularies passes the source's first", .timeLimit(.minutes(1)))
    func modelSpecUsesSplitVocabs() throws {
        let folder = try Self.folder(containing: ["model.bin", "srcVocab.spm", "trgVocab.spm", "lexicalShortlist.bin"])
        let spec = Self.pair(files: ["model": "model.bin", "srcVocab": "src.spm", "trgVocab": "trg.spm", "lexicalShortlist": "lex.bin"])
            .modelSpec(in: folder)

        #expect(spec.vocabPaths == [folder.appendingPathComponent("srcVocab.spm").path, folder.appendingPathComponent("trgVocab.spm").path])
    }

    @available(iOS 16, macOS 13, *)
    @Test("the vocabularies come from the installed files, not the manifest entry", .timeLimit(.minutes(1)))
    func modelSpecIgnoresManifestFileNames() throws {
        let folder = try Self.folder(containing: ["model.npz", "vocab.spm", "lexicalShortlist.bin"])
        let spec = Self.pair(files: ["model": "model.bin", "srcVocab": "src.spm", "trgVocab": "trg.spm", "lexicalShortlist": "lex.bin"])
            .modelSpec(in: folder)

        #expect(spec.modelPath == folder.appendingPathComponent("model.npz").path)
        #expect(spec.vocabPaths == [folder.appendingPathComponent("vocab.spm").path])
    }

    /// A temporary folder holding an empty file for each name.
    private static func folder(containing names: [String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        return folder
    }

    private static func pair(files: [String: String]) -> TranslationManifest.Pair {
        TranslationManifest.Pair(sourceLanguage: "fr",
                                 targetLanguage: "en",
                                 version: "1.0",
                                 totalBytes: 0,
                                 files: files.mapValues {
                                     TranslationManifest.File(path: $0, bytes: 0, sha256: "", decompressedSize: 0, decompressedHash: "")
                                 })
    }
}
