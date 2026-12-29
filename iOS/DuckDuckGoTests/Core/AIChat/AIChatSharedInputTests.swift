//
//  AIChatSharedInputTests.swift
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

import AIChat
import BrowserPrivacy
import Foundation
import Testing
import UIKit
@testable import DuckDuckGo

@Suite("Ask Duck.ai shared input")
final class AIChatSharedInputTests {

    private let containerURL: URL
    private let store: AIChatSharedContentStore

    init() throws {
        containerURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        store = AIChatSharedContentStore(containerURL: containerURL)
    }

    deinit {
        try? FileManager.default.removeItem(at: containerURL)
    }

    private func makeClearer(defaults: UserDefaults) -> AIChatSharedContentClearer {
        AIChatSharedContentClearer(stores: FixedSharedContentStores(stores: [store]), defaults: defaults)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Auto-clear keeps the shares made since the app left the foreground", .timeLimit(.minutes(1)),
          arguments: [FireRequest.Trigger.autoClearOnLaunch, .autoClearOnForeground])
    func autoClearKeepsNewShares(trigger: FireRequest.Trigger) throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let leftForeground = Date()
        let leftBehind = AIChatSharedContent(id: UUID(), createdAt: leftForeground.addingTimeInterval(-60), files: [], text: "old")
        let incoming = AIChatSharedContent(id: UUID(), createdAt: leftForeground.addingTimeInterval(60), files: [], text: "new")
        try store.write(leftBehind)
        try store.write(incoming)
        let clearer = makeClearer(defaults: defaults)
        clearer.recordLeftForeground(at: leftForeground)

        clearer.clear(for: trigger)

        #expect(throws: (any Error).self) { try self.store.load(contentID: leftBehind.id) }
        #expect(try store.load(contentID: incoming.id) == incoming)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Auto-clear with no record of leaving the foreground keeps every share", .timeLimit(.minutes(1)))
    func autoClearWithoutRecordKeepsShares() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let share = AIChatSharedContent(id: UUID(), createdAt: Date(), files: [], text: "new")
        try store.write(share)

        makeClearer(defaults: defaults).clear(for: .autoClearOnLaunch)

        #expect(try store.load(contentID: share.id) == share)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The Fire button removes every share", .timeLimit(.minutes(1)))
    func fireButtonRemovesAll() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let share = AIChatSharedContent(id: UUID(), createdAt: Date().addingTimeInterval(60), files: [], text: "new")
        try store.write(share)
        let clearer = makeClearer(defaults: defaults)
        clearer.recordLeftForeground(at: Date())

        clearer.clear(for: .manualFire)

        #expect(throws: (any Error).self) { try self.store.load(contentID: share.id) }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Loading reads every listed file and counts the ones it can't", .timeLimit(.minutes(1)))
    func loadReadsFiles() throws {
        let id = UUID()
        let source = containerURL.appendingPathComponent("source.pdf")
        try Data("%PDF".utf8).write(to: source)
        let pdf = try store.importFile(at: source, typeIdentifier: "com.adobe.pdf", preferredName: "Report.pdf", contentID: id)
        let missing = AIChatSharedContent.File(fileName: "gone.png", typeIdentifier: "public.png")
        let content = AIChatSharedContent(id: id, createdAt: Date(), files: [pdf, missing], text: "Summarize")

        let input = AIChatSharedInput.load(content, from: store)

        #expect(input.files.map(\.fileName) == ["Report.pdf"])
        #expect(input.files.first?.kind == .pdf)
        #expect(input.files.first?.mimeType == "application/pdf")
        if case .file(let attachment) = input.files.first?.content {
            #expect(attachment.data == Data("%PDF".utf8))
        } else {
            Issue.record("A PDF loads as data")
        }
        #expect(input.text == "Summarize")
        #expect(input.unreadableFileCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A loaded PDF stays readable after its share is removed", .timeLimit(.minutes(1)))
    func loadedPDFOutlivesTheShare() throws {
        let id = UUID()
        let bytes = Data(("%PDF-1.4\n" + String(repeating: "x", count: 64 * 1024)).utf8)
        let source = containerURL.appendingPathComponent("large.pdf")
        try bytes.write(to: source)
        let pdf = try store.importFile(at: source, typeIdentifier: "com.adobe.pdf", preferredName: "Large.pdf", contentID: id)
        let content = AIChatSharedContent(id: id, createdAt: Date(), files: [pdf], text: nil)

        let input = AIChatSharedInput.load(content, from: store)
        store.remove(contentID: id)

        guard case .file(let attachment) = input.files.first?.content else {
            Issue.record("A PDF loads as data")
            return
        }
        #expect(attachment.data.count == bytes.count)
        #expect(attachment.data == bytes)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A large image is decoded at the size its attachment keeps", .timeLimit(.minutes(1)))
    func downsamplesLargeImages() throws {
        let id = UUID()
        let source = containerURL.appendingPathComponent("big.png")
        try #require(Self.image(width: 3000, height: 1500).pngData()).write(to: source)
        let file = try store.importFile(at: source, typeIdentifier: "public.png", preferredName: nil, contentID: id)
        let content = AIChatSharedContent(id: id, createdAt: Date(), files: [file], text: nil)

        let input = AIChatSharedInput.load(content, from: store)

        guard case .image(let image) = input.files.first?.content else {
            Issue.record("An image loads as an image")
            return
        }
        #expect(image.size == CGSize(width: 512, height: 256))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The selected model is kept when it takes every file", .timeLimit(.minutes(1)))
    func keepsCapableSelectedModel() {
        let models = [model("a", images: true, pdf: true), model("b", images: true, pdf: true)]

        #expect(input([.image, .pdf]).capableModel(in: models, selectedModelID: "b")?.id == "b")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Otherwise the first model the user can pick that takes every file", .timeLimit(.minutes(1)))
    func picksFirstCapableModel() {
        let models = [
            model("text", images: false, pdf: false),
            model("locked", images: true, pdf: true, hasAccess: false),
            model("images-only", images: true, pdf: false),
            model("both", images: true, pdf: true)
        ]

        #expect(input([.image]).capableModel(in: models, selectedModelID: "text")?.id == "images-only")
        #expect(input([.image, .pdf]).capableModel(in: models, selectedModelID: "text")?.id == "both")
        #expect(input([.pdf]).capableModel(in: [model("text", images: false, pdf: false)], selectedModelID: "text") == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("From a Zero Provider Visibility model, another such model that takes the files comes first", .timeLimit(.minutes(1)))
    func keepsZeroProviderVisibilityWhenItCan() {
        let models = [
            model("private-text", images: false, pdf: false, provider: .oss),
            model("provider", images: true, pdf: true, provider: .openAI),
            model("private-images", images: true, pdf: false, provider: .oss)
        ]

        #expect(input([.image]).capableModel(in: models, selectedModelID: "private-text")?.id == "private-images")
        #expect(input([.pdf]).capableModel(in: models, selectedModelID: "private-text")?.id == "provider")
        #expect(input([.image]).capableModel(in: models, selectedModelID: "provider")?.id == "provider")
    }

    private static func image(width: Int, height: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func model(_ id: String, images: Bool, pdf: Bool, hasAccess: Bool = true,
                       provider: AIChatModel.ModelProvider = .unknown) -> AIChatModel {
        AIChatModel(id: id, name: id, provider: provider, supportsImageUpload: images,
                    supportedFileTypes: pdf ? ["application/pdf"] : [], entityHasAccess: hasAccess)
    }

    private func input(_ kinds: [AIChatSharedContent.File.Kind]) -> AIChatSharedInput {
        AIChatSharedInput(files: kinds.map { kind in
            switch kind {
            case .image: return .init(kind: .image, fileName: "a.png", mimeType: "image/png", content: .image(UIImage()))
            case .pdf: return .init(kind: .pdf, fileName: "a.pdf", mimeType: "application/pdf", content: .file(AIChatFileAttachment(data: Data(), fileName: "a.pdf", mimeType: "application/pdf")))
            }
        }, text: nil, unreadableFileCount: 0)
    }
}

private struct FixedSharedContentStores: AIChatSharedContentStoresProviding {
    let stores: [AIChatSharedContentStore]
}
