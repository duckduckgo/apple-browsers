//
//  AIChatSharedContentStoreTests.swift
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
@testable import AIChatShare

@Suite("Duck.ai shared content store")
final class AIChatSharedContentStoreTests {

    private let containerURL: URL
    private let store: AIChatSharedContentStore
    private let fileManager = FileManager.default

    init() throws {
        containerURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: containerURL, withIntermediateDirectories: true)
        store = AIChatSharedContentStore(containerURL: containerURL)
    }

    deinit {
        try? FileManager.default.removeItem(at: containerURL)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A written share loads back with its files readable", .timeLimit(.minutes(1)))
    func writtenShareLoadsBack() throws {
        let id = UUID()
        let file = try store.importFile(at: makeSourceFile(named: "photo.jpg", contents: "jpeg"),
                                        typeIdentifier: "public.jpeg", preferredName: nil, contentID: id)
        let content = AIChatSharedContent(id: id, createdAt: Date(timeIntervalSince1970: 1_000), files: [file], text: "What is this?")

        try store.write(content)

        let loaded = try store.load(contentID: id)
        #expect(loaded == content)
        let data = try Data(contentsOf: try store.fileURL(for: file, contentID: id))
        #expect(String(bytes: data, encoding: .utf8) == "jpeg")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Imported files keep their names, made unique and safe", .timeLimit(.minutes(1)))
    func importedFileNames() throws {
        let id = UUID()
        let first = try store.importFile(at: makeSourceFile(named: "a.jpg"), typeIdentifier: "public.jpeg",
                                         preferredName: "photo.jpg", contentID: id)
        let second = try store.importFile(at: makeSourceFile(named: "b.jpg"), typeIdentifier: "public.jpeg",
                                          preferredName: "photo.jpg", contentID: id)
        let noExtension = try store.importFile(at: makeSourceFile(named: "c"), typeIdentifier: "com.adobe.pdf",
                                               preferredName: "Invoice", contentID: id)
        let traversal = try store.importFile(at: makeSourceFile(named: "d.png"), typeIdentifier: "public.png",
                                             preferredName: "../../.secret.png", contentID: id)
        let manifestName = try store.importFile(at: makeSourceFile(named: "e"), typeIdentifier: "public.json",
                                                preferredName: "manifest.json", contentID: id)

        #expect(first.fileName == "photo.jpg")
        #expect(second.fileName == "photo 2.jpg")
        #expect(noExtension.fileName == "Invoice.pdf")
        #expect(traversal.fileName == "secret.png")
        #expect(manifestName.fileName == "manifest 2.json")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A long name is shortened to fit the file system, keeping its extension, twice over", .timeLimit(.minutes(1)))
    func longFileNames() throws {
        let id = UUID()
        let longName = String(repeating: "報告", count: 120) + ".pdf"
        let first = try store.importFile(at: makeSourceFile(named: "a.pdf"), typeIdentifier: "com.adobe.pdf",
                                         preferredName: longName, contentID: id)
        let second = try store.importFile(at: makeSourceFile(named: "b.pdf"), typeIdentifier: "com.adobe.pdf",
                                          preferredName: longName, contentID: id)

        #expect(first.fileName.utf8.count <= AIChatSharedContentStore.maximumFileNameByteCount)
        #expect(first.fileName.hasSuffix(".pdf"))
        #expect(second.fileName.hasSuffix(" 2.pdf"))
        #expect(second.fileName.utf8.count <= 255)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A file the extension can't read still opens the app, which is told it wasn't attached", .timeLimit(.minutes(1)))
    func unreadableFileIsCounted() async throws {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.jpeg", visibility: .all) { completion in
            completion(nil, CocoaError(.fileReadUnknown))
            return nil
        }
        let collector = AIChatSharedContentCollector(store: store)

        let id = await withCheckedContinuation { continuation in
            collector.collect(from: [provider]) { continuation.resume(returning: $0) }
        }

        let content = try store.load(contentID: try #require(id))
        #expect(content.files.isEmpty)
        #expect(content.failedFileCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Text handed over as data is read as text", .timeLimit(.minutes(1)))
    func textSharedAsData() async throws {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.plain-text", visibility: .all) { completion in
            completion(Data("Summarize this".utf8), nil)
            return nil
        }
        let collector = AIChatSharedContentCollector(store: store)

        let id = await withCheckedContinuation { continuation in
            collector.collect(from: [provider]) { continuation.resume(returning: $0) }
        }

        let content = try store.load(contentID: try #require(id))
        #expect(content.text == "Summarize this")
        #expect(content.failedFileCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A text file that isn't handed over as text opens the app, which is told it wasn't attached", .timeLimit(.minutes(1)))
    func textFileIsCountedAsNotAttached() async throws {
        let source = try makeSourceFile(named: "notes.txt", contents: "notes")
        let provider = NSItemProvider(item: source as NSURL, typeIdentifier: "public.plain-text")
        let collector = AIChatSharedContentCollector(store: store)

        let id = await withCheckedContinuation { continuation in
            collector.collect(from: [provider]) { continuation.resume(returning: $0) }
        }

        let content = try store.load(contentID: try #require(id))
        #expect(content.text == nil)
        #expect(content.failedFileCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A manifest written before failed files were counted reads as having none", .timeLimit(.minutes(1)))
    func olderManifestDecodes() throws {
        let json = #"{"id":"0A0E3C5E-5B0B-4B53-9F43-2D2C2F4A9C11","createdAt":0,"files":[],"text":"hi"}"#
        let content = try JSONDecoder().decode(AIChatSharedContent.self, from: Data(json.utf8))

        #expect(content.failedFileCount == 0)
        #expect(content.text == "hi")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A photo labelled with the abstract image type gets its own format", .timeLimit(.minutes(1)))
    func abstractImageTypeIsMadeConcrete() throws {
        let id = UUID()
        let byExtension = try store.importFile(at: makeSourceFile(named: "IMG_0001.jpeg"), typeIdentifier: "public.image",
                                               preferredName: nil, contentID: id)
        let byBytes = try store.importFile(at: makeSourceFile(named: "photo", bytes: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]),
                                           typeIdentifier: "public.image", preferredName: "Photo", contentID: id)
        let unknown = try store.importFile(at: makeSourceFile(named: "blob"), typeIdentifier: "public.image",
                                           preferredName: nil, contentID: id)
        let concrete = try store.importFile(at: makeSourceFile(named: "x.png"), typeIdentifier: "public.jpeg",
                                            preferredName: nil, contentID: id)

        #expect(byExtension.typeIdentifier == "public.jpeg")
        #expect(byExtension.mimeType == "image/jpeg")
        #expect(byBytes.typeIdentifier == "public.png")
        #expect(byBytes.fileName == "Photo.png")
        #expect(unknown.typeIdentifier == "public.image")
        #expect(unknown.mimeType == nil)
        #expect(concrete.typeIdentifier == "public.jpeg")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Formats are recognised by their first bytes", .timeLimit(.minutes(1)), arguments: [
        ([0xFF, 0xD8, 0xFF, 0xE0], "public.jpeg"),
        ([0x47, 0x49, 0x46, 0x38, 0x39, 0x61], "com.compuserve.gif"),
        ([0x25, 0x50, 0x44, 0x46, 0x2D], "com.adobe.pdf"),
        ([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50], "org.webmproject.webp"),
        ([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63], "public.heic"),
        ([0x00, 0x01, 0x02], nil)
    ] as [([UInt8], String?)])
    func sniffsFormats(bytes: [UInt8], expected: String?) {
        #expect(AIChatSharedContentStore.sniffedType(Data(bytes))?.identifier == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An image handed over as data is written with the type's extension", .timeLimit(.minutes(1)))
    func importsData() throws {
        let id = UUID()
        let file = try store.importData(Data([1, 2, 3]), typeIdentifier: "public.png", preferredName: nil, contentID: id)

        #expect(file.fileName == "Shared file.png")
        #expect(try Data(contentsOf: store.fileURL(for: file, contentID: id)) == Data([1, 2, 3]))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A manifest naming a file outside its folder is rejected", .timeLimit(.minutes(1)))
    func unsafeManifestIsRejected() throws {
        let id = UUID()
        let content = AIChatSharedContent(id: id, createdAt: Date(),
                                          files: [.init(fileName: "../other/manifest.json", typeIdentifier: "public.jpeg")], text: nil)
        try store.write(content)

        #expect(throws: AIChatSharedContentStore.StoreError.invalidFileName) {
            try self.store.load(contentID: id)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A manifest under another share's folder is rejected", .timeLimit(.minutes(1)))
    func mismatchedManifestIsRejected() throws {
        let id = UUID()
        let content = AIChatSharedContent(id: UUID(), createdAt: Date(), files: [], text: "hi")
        let folder = containerURL.appendingPathComponent("AIChatShare/\(id.uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(content).write(to: folder.appendingPathComponent("manifest.json"))

        #expect(throws: AIChatSharedContentStore.StoreError.contentMismatch) {
            try self.store.load(contentID: id)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A share is listed until it's removed, and the store's folder is left out of backups", .timeLimit(.minutes(1)))
    func containsAndBackupExclusion() throws {
        let id = UUID()
        #expect(!store.contains(contentID: id))
        let file = try store.importFile(at: makeSourceFile(named: "a.pdf"), typeIdentifier: "com.adobe.pdf",
                                        preferredName: nil, contentID: id)
        #expect(!store.contains(contentID: id), "Not until its manifest is written")
        try store.write(AIChatSharedContent(id: id, createdAt: Date(), files: [file], text: nil))
        #expect(store.contains(contentID: id))

        let folder = try store.fileURL(for: file, contentID: id).deletingLastPathComponent().deletingLastPathComponent()
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        store.removeAll()
        #expect(!store.contains(contentID: id))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A share older than 24 hours is expired, so it isn't opened", .timeLimit(.minutes(1)))
    func expiry() {
        let now = Date()
        let fresh = AIChatSharedContent(id: UUID(), createdAt: now.addingTimeInterval(-23 * 60 * 60), files: [], text: "hi")
        let old = AIChatSharedContent(id: UUID(), createdAt: now.addingTimeInterval(-25 * 60 * 60), files: [], text: "hi")

        #expect(!fresh.isExpired(now: now))
        #expect(old.isExpired(now: now))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Removing a share deletes its files", .timeLimit(.minutes(1)))
    func removeDeletesShare() throws {
        let id = UUID()
        let file = try store.importFile(at: makeSourceFile(named: "a.pdf"), typeIdentifier: "com.adobe.pdf",
                                        preferredName: nil, contentID: id)
        try store.write(AIChatSharedContent(id: id, createdAt: Date(), files: [file], text: nil))
        let fileURL = try store.fileURL(for: file, contentID: id)

        store.remove(contentID: id)

        #expect(throws: (any Error).self) { try self.store.load(contentID: id) }
        #expect(!fileManager.fileExists(atPath: fileURL.path))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Expired, unfinished and foreign entries are removed; recent shares stay", .timeLimit(.minutes(1)))
    func removeExpired() throws {
        let now = Date(timeIntervalSince1970: 10_000_000)
        let recent = AIChatSharedContent(id: UUID(), createdAt: now.addingTimeInterval(-60), files: [], text: "recent")
        let expired = AIChatSharedContent(id: UUID(), createdAt: now.addingTimeInterval(-25 * 60 * 60), files: [], text: "old")
        try store.write(recent)
        try store.write(expired)
        let root = containerURL.appendingPathComponent("AIChatShare", isDirectory: true)
        let unfinished = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: unfinished, withIntermediateDirectories: true)
        try fileManager.setAttributes([.creationDate: now.addingTimeInterval(-48 * 60 * 60)], ofItemAtPath: unfinished.path)
        let foreign = root.appendingPathComponent("not-a-share", isDirectory: true)
        try fileManager.createDirectory(at: foreign, withIntermediateDirectories: true)

        store.removeExpired(now: now)

        #expect(try store.load(contentID: recent.id) == recent)
        #expect(throws: (any Error).self) { try self.store.load(contentID: expired.id) }
        #expect(!fileManager.fileExists(atPath: unfinished.path))
        #expect(!fileManager.fileExists(atPath: foreign.path))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Removing shares made before a time keeps the ones made since", .timeLimit(.minutes(1)))
    func removeAllCreatedBefore() throws {
        let cutoff = Date(timeIntervalSince1970: 10_000_000)
        let before = AIChatSharedContent(id: UUID(), createdAt: cutoff.addingTimeInterval(-1), files: [], text: "before")
        let since = AIChatSharedContent(id: UUID(), createdAt: cutoff.addingTimeInterval(1), files: [], text: "since")
        try store.write(before)
        try store.write(since)

        store.removeAll(createdBefore: cutoff)

        #expect(throws: (any Error).self) { try self.store.load(contentID: before.id) }
        #expect(try store.load(contentID: since.id) == since)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Removing all clears every share, recent ones included", .timeLimit(.minutes(1)))
    func removeAll() throws {
        let recent = AIChatSharedContent(id: UUID(), createdAt: Date(), files: [], text: "recent")
        try store.write(recent)

        store.removeAll()

        #expect(throws: (any Error).self) { try self.store.load(contentID: recent.id) }
        #expect(!fileManager.fileExists(atPath: containerURL.appendingPathComponent("AIChatShare").path))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A photo shared only as its file's URL is imported as the photo", .timeLimit(.minutes(1)))
    func photoSharedAsFileURL() async throws {
        let source = try makeSourceFile(named: "IMG_0002.jpg", contents: "jpeg")
        let provider = NSItemProvider(item: source as NSURL, typeIdentifier: "public.file-url")
        let collector = AIChatSharedContentCollector(store: store)

        let id = await withCheckedContinuation { continuation in
            collector.collect(from: [provider]) { continuation.resume(returning: $0) }
        }

        let content = try store.load(contentID: try #require(id))
        #expect(content.files.map(\.typeIdentifier) == ["public.jpeg"])
        #expect(content.text == nil)
        let file = try #require(content.files.first)
        #expect(try Data(contentsOf: store.fileURL(for: file, contentID: content.id)) == Data("jpeg".utf8))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A PDF shared as its file's URL with text is imported as the PDF, keeping a caption but not its name",
          .timeLimit(.minutes(1)), arguments: [
            ("Read the summary", "Read the summary" as String?),
            ("Report.pdf", nil),
            ("Report", nil)
          ])
    func pdfSharedAsFileURLWithText(text: String, expectedText: String?) async throws {
        let source = try makeSourceFile(named: "Report.pdf", contents: "%PDF")
        let provider = NSItemProvider(item: source as NSURL, typeIdentifier: "public.file-url")
        provider.registerItem(forTypeIdentifier: "public.plain-text") { completion, _, _ in
            completion?(text as NSString, nil)
        }
        #expect(AIChatShareItem.classify(typeIdentifiers: provider.registeredTypeIdentifiers) == .textAndURL)
        let collector = AIChatSharedContentCollector(store: store)

        let id = await withCheckedContinuation { continuation in
            collector.collect(from: [provider]) { continuation.resume(returning: $0) }
        }

        let content = try store.load(contentID: try #require(id))
        #expect(content.files.map(\.typeIdentifier) == ["com.adobe.pdf"])
        #expect(content.text == expectedText)
    }

    private func makeSourceFile(named name: String, contents: String = "data") throws -> URL {
        try makeSourceFile(named: name, bytes: Array(contents.utf8))
    }

    private func makeSourceFile(named name: String, bytes: [UInt8]) throws -> URL {
        let folder = containerURL.appendingPathComponent("source-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }
}

@Suite("Duck.ai share deep link and items")
struct AIChatShareDeepLinkTests {

    @available(iOS 16, macOS 13, *)
    @Test("The share link uses the app's own scheme and arrives as a Duck.ai link with the content id", .timeLimit(.minutes(1)))
    func linkRoundTrips() throws {
        let id = UUID()

        let url = AIChatShareDeepLink.url(contentID: id, appBundleIdentifier: "com.duckduckgo.mobile.ios.alpha")
        let normalized = AIChatShareDeepLink.normalized(url, appBundleIdentifier: "com.duckduckgo.mobile.ios.alpha")

        #expect(url.absoluteString == "com.duckduckgo.mobile.ios.alpha.aichat-share://?share=\(id.uuidString)&source=shareSheet")
        #expect(normalized.absoluteString == "ddgOpenAIChat://?share=\(id.uuidString)&source=shareSheet")
        #expect(AIChatShareDeepLink.contentID(from: normalized) == id)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Another build's share link and other links are left as they are", .timeLimit(.minutes(1)), arguments: [
        "com.duckduckgo.mobile.ios.aichat-share://?share=6F1D8C1A-1C4A-4A57-9B0A-2C1E4E6C7B11",
        "ddgOpenAIChat://?source=quickActions",
        "https://duck.ai"
    ])
    func otherLinksAreNotNormalized(urlString: String) throws {
        let url = try #require(URL(string: urlString))

        #expect(AIChatShareDeepLink.normalized(url, appBundleIdentifier: "com.duckduckgo.mobile.ios.alpha") == url)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Links without a valid content id carry none", .timeLimit(.minutes(1)), arguments: [
        "ddgOpenAIChat://?source=quickActions",
        "ddgOpenAIChat://?share=../../etc",
        "ddgQuickLink://?share=6F1D8C1A-1C4A-4A57-9B0A-2C1E4E6C7B11"
    ])
    func linksWithoutContent(urlString: String) throws {
        let url = try #require(URL(string: urlString))

        #expect(AIChatShareDeepLink.contentID(from: url) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Share items are read as files, links or text", .timeLimit(.minutes(1)))
    func classifiesItems() {
        #expect(AIChatShareItem.classify(typeIdentifiers: ["public.jpeg"]) == .file(typeIdentifier: "public.jpeg"))
        #expect(AIChatShareItem.classify(typeIdentifiers: ["public.file-url", "com.adobe.pdf"]) == .file(typeIdentifier: "com.adobe.pdf"))
        #expect(AIChatShareItem.classify(typeIdentifiers: ["public.url", "public.png"]) == .file(typeIdentifier: "public.png"))
        #expect(AIChatShareItem.classify(typeIdentifiers: ["public.url"]) == .url)
        #expect(AIChatShareItem.classify(typeIdentifiers: ["public.plain-text"]) == .text)
        #expect(AIChatShareItem.classify(typeIdentifiers: ["public.plain-text", "public.url"]) == .textAndURL)
        #expect(AIChatShareItem.classify(typeIdentifiers: ["public.zip-archive"]) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Text shared with its page link keeps both", .timeLimit(.minutes(1)))
    func textAndURLPrompt() {
        let page = URL(string: "https://example.com/article")
        #expect(AIChatShareItem.prompt(text: " A quote ", url: page) == "A quote\n\nhttps://example.com/article")
        #expect(AIChatShareItem.prompt(text: "https://example.com/article", url: page) == "https://example.com/article")
        #expect(AIChatShareItem.prompt(text: nil, url: page) == "https://example.com/article")
        #expect(AIChatShareItem.prompt(text: "A quote", url: URL(fileURLWithPath: "/tmp/a.txt")) == "A quote")
        #expect(AIChatShareItem.prompt(text: "  ", url: nil) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A shared file's kind comes from its type", .timeLimit(.minutes(1)))
    func fileKinds() {
        #expect(AIChatSharedContent.File(fileName: "a.heic", typeIdentifier: "public.heic").kind == .image)
        #expect(AIChatSharedContent.File(fileName: "a.pdf", typeIdentifier: "com.adobe.pdf").kind == .pdf)
        #expect(AIChatSharedContent.File(fileName: "a.txt", typeIdentifier: "public.plain-text").kind == nil)
        #expect(AIChatSharedContent.File(fileName: "a.pdf", typeIdentifier: "com.adobe.pdf").mimeType == "application/pdf")
    }
}

@Suite("Duck.ai share item")
struct AIChatShareItemTests {

    @available(iOS 16, macOS 13, *)
    @Test("A file URL counts as a file only for an image or a PDF", .timeLimit(.minutes(1)),
          arguments: [("/tmp/photo.HEIC", "public.heic"), ("/tmp/doc.pdf", "com.adobe.pdf"), ("/tmp/notes.docx", nil)])
    func fileTypeIdentifier(path: String, expected: String?) {
        #expect(AIChatShareItem.fileTypeIdentifier(of: URL(fileURLWithPath: path)) == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A web link is never a file", .timeLimit(.minutes(1)))
    func webLinkIsNotAFile() {
        #expect(AIChatShareItem.fileTypeIdentifier(of: URL(string: "https://example.com/photo.jpg")!) == nil)
    }
}
