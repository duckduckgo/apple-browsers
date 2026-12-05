//
//  DuckAISharedInputTests.swift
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
import Core
import Foundation
import Testing
@testable import DuckDuckGo

@Suite("Ask Duck.ai shared input")
final class DuckAISharedInputTests {

    private let containerURL: URL
    private let store: DuckAISharedContentStore

    init() throws {
        containerURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        store = DuckAISharedContentStore(containerURL: containerURL)
    }

    deinit {
        try? FileManager.default.removeItem(at: containerURL)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Shares go to the chat input, the address bar, ask to turn Duck.ai on, or fall back to text", .timeLimit(.minutes(1)), arguments: [
        (true, true, false, DuckAIShareRoute.attach),
        (true, true, true, DuckAIShareRoute.attach),
        (true, false, true, DuckAIShareRoute.attachInAddressBar),
        (true, false, false, DuckAIShareRoute.textOnly),
        (false, true, true, DuckAIShareRoute.askToTurnOnDuckAI),
        (false, false, false, DuckAIShareRoute.askToTurnOnDuckAI)
    ])
    func route(isDuckAIEnabled: Bool, hasNativeChatInput: Bool, addressBarTakesFiles: Bool, expected: DuckAIShareRoute) {
        #expect(DuckAIShareRoute.route(isDuckAIEnabled: isDuckAIEnabled,
                                       hasNativeChatInput: hasNativeChatInput,
                                       addressBarTakesFiles: addressBarTakesFiles) == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Loading reads every listed file and counts the ones it can't", .timeLimit(.minutes(1)))
    func loadReadsFiles() throws {
        let id = UUID()
        let source = containerURL.appendingPathComponent("source.pdf")
        try Data("%PDF".utf8).write(to: source)
        let pdf = try store.importFile(at: source, typeIdentifier: "com.adobe.pdf", preferredName: "Report.pdf", contentID: id)
        let missing = DuckAISharedContent.File(fileName: "gone.png", typeIdentifier: "public.png")
        let content = DuckAISharedContent(id: id, createdAt: Date(), files: [pdf, missing], text: "Summarize")

        let input = DuckAISharedInput.load(content, from: store)

        #expect(input.files.map(\.fileName) == ["Report.pdf"])
        #expect(input.files.first?.kind == .pdf)
        #expect(input.files.first?.mimeType == "application/pdf")
        #expect(input.files.first?.data == Data("%PDF".utf8))
        #expect(input.text == "Summarize")
        #expect(input.unreadableFileCount == 1)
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

    private func model(_ id: String, images: Bool, pdf: Bool, hasAccess: Bool = true) -> AIChatModel {
        AIChatModel(id: id, name: id, provider: .unknown, supportsImageUpload: images,
                    supportedFileTypes: pdf ? ["application/pdf"] : [], entityHasAccess: hasAccess)
    }

    private func input(_ kinds: [DuckAISharedContent.File.Kind]) -> DuckAISharedInput {
        DuckAISharedInput(files: kinds.map { kind in
            switch kind {
            case .image: return .init(kind: .image, fileName: "a.png", mimeType: "image/png", data: Data())
            case .pdf: return .init(kind: .pdf, fileName: "a.pdf", mimeType: "application/pdf", data: Data())
            }
        }, text: nil, unreadableFileCount: 0)
    }
}
