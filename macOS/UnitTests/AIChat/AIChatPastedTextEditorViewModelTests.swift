//
//  AIChatPastedTextEditorViewModelTests.swift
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
import Foundation
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
struct AIChatPastedTextEditorViewModelTests {

    private func makeViewModel(text: String = "hello", otherCharacters: Int = 0, limit: Int? = 16_000,
                               onSave: @escaping (String) -> Void = { _ in }) -> AIChatPastedTextEditorViewModel {
        AIChatPastedTextEditorViewModel(text: text, otherCharacters: otherCharacters, limit: { limit }, onSave: onSave)
    }

    private func compact(_ number: Int) -> String {
        number.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }

    private func grouped(_ number: Int) -> String {
        NumberFormatter.localizedString(from: number as NSNumber, number: .decimal)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Save is disabled while the text is blank", .timeLimit(.minutes(1)))
    func saveDisabledWhenBlank() {
        let viewModel = makeViewModel(text: "x")
        #expect(viewModel.canSave)
        viewModel.text = " \n\t "
        #expect(!viewModel.canSave)
        viewModel.text = ""
        #expect(!viewModel.canSave)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Save stays enabled over the limit", .timeLimit(.minutes(1)))
    func saveEnabledOverLimit() {
        let viewModel = makeViewModel(text: String(repeating: "a", count: 17_000))
        #expect(viewModel.excess == 1_000)
        #expect(viewModel.canSave)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Save hands over the edited text; editing alone or leaving never does", .timeLimit(.minutes(1)))
    func saveReplacesAndCancelDiscards() {
        var saved: [String] = []
        let viewModel = makeViewModel { saved.append($0) }
        viewModel.text = "edited"
        #expect(saved.isEmpty)
        viewModel.save()
        #expect(saved == ["edited"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A blank draft is never saved", .timeLimit(.minutes(1)))
    func blankDraftNotSaved() {
        var saved: [String] = []
        let viewModel = makeViewModel { saved.append($0) }
        viewModel.text = "  "
        viewModel.save()
        #expect(saved.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The footer shows the paste's own count under the limit", .timeLimit(.minutes(1)))
    func footerUnderLimit() {
        #expect(makeViewModel(text: "a").footerText == "1 character")
        #expect(makeViewModel(text: String(repeating: "a", count: 4_000), limit: nil).footerText == "\(grouped(4_000)) characters")
        #expect(makeViewModel(text: String(repeating: "a", count: 4_000), otherCharacters: 12_000).excess == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The footer adds how far the whole prompt is over the limit", .timeLimit(.minutes(1)))
    func footerOverLimit() {
        let viewModel = makeViewModel(text: String(repeating: "a", count: 5_000), otherCharacters: 12_000)
        #expect(viewModel.footerText == "\(grouped(5_000)) characters — \(grouped(1_000)) over the limit")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Counts of 10,000 and more are compact, smaller ones exact", .timeLimit(.minutes(1)))
    func characterCountIsCompactFromTenThousand() {
        #expect(UserText.aiChatCharacterCount(1) == "1 character")
        #expect(UserText.aiChatCharacterCount(787) == "787 characters")
        #expect(UserText.aiChatCharacterCount(9_999) == "\(grouped(9_999)) characters")
        #expect(UserText.aiChatCharacterCount(10_000) == "\(compact(10_000)) characters")
        #expect(UserText.aiChatCharacterCount(16_800) == "\(compact(16_800)) characters")
        #expect(UserText.aiChatCharacterCount(800_000) == "\(compact(800_000)) characters")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The over-limit footer shows the compact count and the exact excess", .timeLimit(.minutes(1)))
    func footerOverLimitIsCompact() {
        let viewModel = makeViewModel(text: String(repeating: "a", count: 16_800), otherCharacters: 12_000)
        #expect(viewModel.footerText == "\(compact(16_800)) characters — \(grouped(viewModel.excess ?? 0)) over the limit")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Length counts UTF-16 units", .timeLimit(.minutes(1)))
    func lengthIsUTF16() {
        #expect(makeViewModel(text: "😀").length == 2)
    }
}
