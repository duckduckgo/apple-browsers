//
//  AIChatPastedTextEditorViewModel.swift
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

/// State of the pasted-text editor: the draft text, whether it can be saved, and its footer line.
/// The draft only reaches the chip through `save()`.
@MainActor
final class AIChatPastedTextEditorViewModel: ObservableObject {

    @Published var text: String

    /// Characters in the prompt other than this paste, so the footer can say how far the whole prompt is over.
    private let otherCharacters: Int
    private let limit: () -> Int?
    private let onSave: (String) -> Void

    /// - Parameters:
    ///   - otherCharacters: the prompt's length without this paste.
    ///   - limit: the prompt limit, read live because it can change while the dialog is open; `nil` when none applies.
    init(text: String, otherCharacters: Int, limit: @escaping () -> Int?, onSave: @escaping (String) -> Void) {
        self.text = text
        self.otherCharacters = otherCharacters
        self.limit = limit
        self.onSave = onSave
    }

    var length: Int { text.utf16.count }

    /// Characters the prompt would be over its limit with this text, or `nil` when it fits.
    var excess: Int? {
        guard let limit = limit(), otherCharacters + length > limit else { return nil }
        return otherCharacters + length - limit
    }

    /// An over-limit paste can still be saved: the prompt error and the held Send cover it.
    var canSave: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var footerText: String {
        guard let excess else { return UserText.aiChatCharacterCount(length) }
        return UserText.aiChatPastedTextEditorOverLimit(count: length, excess: excess)
    }

    func save() {
        guard canSave else { return }
        onSave(text)
    }
}
