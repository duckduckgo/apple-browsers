//
//  AIChatPromptSuggestionsProvider.swift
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
import Combine
import FeatureFlags_macOS
import Foundation
import NewTabPage
import os.log
import Persistence
import PixelKit
import PrivacyConfig

/// Owns the prompt-suggestion chip sets and who may see them: the flag is on and the user has fewer than
/// `chatLimit` saved chats. Reaching the limit is persisted, so burning chats doesn't bring the chips back.
final class AIChatPromptSuggestionsProvider {
    typealias Chip = NewTabPageDataModel.OmnibarPromptSuggestion
    typealias ChipSet = NewTabPageDataModel.OmnibarPromptSuggestionSet

    static let chatLimit = 5
    private static let latchKey = "aiChatPromptSuggestionsHidden"

    private let keyValueStore: ThrowingKeyValueStoring
    private let featureFlagger: FeatureFlagger
    private let pixelFiring: PixelFiring?
    private let changedSubject = PassthroughSubject<Void, Never>()
    private var chatCountCancellable: AnyCancellable?
    /// Holds the latch when persisting it failed, so the chips still stay hidden for this launch.
    private var isLatchedInMemory = false

    @MainActor
    init(keyValueStore: ThrowingKeyValueStoring, featureFlagger: FeatureFlagger, chatsObserver: DuckAiNativeChatsObserving?,
         pixelFiring: PixelFiring? = PixelKit.shared) {
        self.keyValueStore = keyValueStore
        self.featureFlagger = featureFlagger
        self.pixelFiring = pixelFiring

        // Observed only while the flag is on, since the chats table is written to on every streamed response chunk.
        chatCountCancellable = featureFlagger.updatesPublisher
            .map { [featureFlagger] in featureFlagger.isFeatureOn(.aiChatPromptSuggestions) }
            .prepend(featureFlagger.isFeatureOn(.aiChatPromptSuggestions))
            .removeDuplicates()
            .map { isOn -> AnyPublisher<Int, Never> in
                guard isOn, let chatsObserver else { return Empty().eraseToAnyPublisher() }
                return chatsObserver.chatCountPublisher().replaceError(with: 0).eraseToAnyPublisher()
            }
            .switchToLatest()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] chatCount in
                self?.latchIfReached(chatCount)
            }
    }

    /// The chip sets, or nil when the chips may not show.
    var promptSuggestions: NewTabPageDataModel.OmnibarPromptSuggestions? {
        guard featureFlagger.isFeatureOn(.aiChatPromptSuggestions), !isLatched else { return nil }
        return Self.chipSets
    }

    /// The chips for an omnibar input: the one set whose trigger applies alone, while the input is empty.
    func suggestions(attachments: [AIChatPanelAttachment], isCreateImageOn: Bool, text: String) -> (set: ChipSet, chips: [Chip])? {
        guard text.isEmpty, let sets = promptSuggestions else { return nil }
        let set: ChipSet
        if isCreateImageOn {
            guard attachments.isEmpty else { return nil }
            set = .createImage
        } else if attachments.isEmpty {
            return nil
        } else if attachments.allSatisfy({ if case .image = $0 { true } else { false } }) {
            set = .image
        } else if attachments.allSatisfy({ if case .file = $0 { true } else { false } }) {
            set = .file
        } else {
            return nil
        }
        return (set, sets.chips(for: set))
    }

    func chips(attachments: [AIChatPanelAttachment], isCreateImageOn: Bool, text: String) -> [Chip] {
        suggestions(attachments: attachments, isCreateImageOn: isCreateImageOn, text: text)?.chips ?? []
    }

    // MARK: - Pixels

    func reportShown(set: ChipSet, surface: AIChatPromptSuggestionsPixelSurface) {
        pixelFiring?.fire(AIChatPromptSuggestionsPixel.shown(set: set, surface: surface), frequency: .standard)
    }

    func reportClicked(set: ChipSet, id: String, surface: AIChatPromptSuggestionsPixelSurface) {
        guard isKnown(id: id, in: set) else { return }
        pixelFiring?.fire(AIChatPromptSuggestionsPixel.clicked(set: set, chipId: id, surface: surface), frequency: .standard)
    }

    func reportPromptSent(set: ChipSet, id: String, surface: AIChatPromptSuggestionsPixelSurface) {
        guard isKnown(id: id, in: set) else { return }
        pixelFiring?.fire(AIChatPromptSuggestionsPixel.promptSent(set: set, chipId: id, surface: surface), frequency: .standard)
    }

    /// The NTP page sends the id, so it is checked against the sets before it becomes a pixel parameter.
    private func isKnown(id: String, in set: ChipSet) -> Bool {
        Self.chipSets.chips(for: set).contains { $0.id == id }
    }

    /// Fires when `promptSuggestions` may have changed.
    var changesPublisher: AnyPublisher<Void, Never> {
        featureFlagger.updatesPublisher
            .map { [featureFlagger] _ in featureFlagger.isFeatureOn(.aiChatPromptSuggestions) }
            .prepend(featureFlagger.isFeatureOn(.aiChatPromptSuggestions))
            .removeDuplicates()
            .dropFirst()
            .map { _ in () }
            .merge(with: changedSubject)
            .eraseToAnyPublisher()
    }

    private var isPersisted: Bool {
        (try? keyValueStore.object(forKey: Self.latchKey) as? Bool) ?? false
    }

    private var isLatched: Bool {
        isLatchedInMemory || isPersisted
    }

    /// While the write keeps failing, each later count retries it.
    private func latchIfReached(_ count: Int) {
        let wasLatched = isLatched
        if count >= Self.chatLimit { isLatchedInMemory = true }
        guard isLatchedInMemory, !isPersisted else {
            if !wasLatched && isLatched { changedSubject.send(()) }
            return
        }
        do {
            try keyValueStore.set(true, forKey: Self.latchKey)
        } catch {
            Logger.newTabPageOmnibar.error("Failed to latch prompt suggestions in keyValueStore: \(error.localizedDescription)")
        }
        if !wasLatched { changedSubject.send(()) }
    }

    // MARK: - Chip sets

    static var chipSets: NewTabPageDataModel.OmnibarPromptSuggestions {
        .init(
            image: [
                fillingLabel(id: "remove-background", label: UserText.promptSuggestionsImageRemoveBackground),
                fillingLabel(id: "clean-up", label: UserText.promptSuggestionsImageCleanUp),
                fillingLabel(id: "describe", label: UserText.promptSuggestionsImageDescribe),
                fillingLabel(id: "sketch", label: UserText.promptSuggestionsImageSketch)
            ],
            file: [
                fillingLabel(id: "summarize", label: UserText.promptSuggestionsFileSummarize),
                fillingLabel(id: "key-points", label: UserText.promptSuggestionsFileKeyPoints),
                fillingLabel(id: "translate", label: UserText.promptSuggestionsFileTranslate),
                fillingLabel(id: "action-items", label: UserText.promptSuggestionsFileActionItems)
            ],
            createImage: [
                template(id: "birthday-card", label: UserText.promptSuggestionsCreateBirthdayCard, template: UserText.promptSuggestionsCreateTextBirthdayCard),
                template(id: "sticker", label: UserText.promptSuggestionsCreateSticker, template: UserText.promptSuggestionsCreateTextSticker),
                template(id: "comic", label: UserText.promptSuggestionsCreateComic, template: UserText.promptSuggestionsCreateTextComic),
                template(id: "space", label: UserText.promptSuggestionsCreateSpace, template: UserText.promptSuggestionsCreateTextSpace)
            ]
        )
    }

    private static func fillingLabel(id: String, label: String) -> Chip {
        .init(id: id, label: label, text: label)
    }

    /// Splits `template`'s one `[bracketed]` part out: the text without brackets, and the part as a UTF-16 range.
    /// A template without a complete bracketed part is used as is, with no selection.
    static func template(id: String, label: String, template: String) -> Chip {
        let text = template as NSString
        let open = text.range(of: "[")
        guard open.location != NSNotFound else { return .init(id: id, label: label, text: template) }
        let close = text.range(of: "]", range: NSRange(location: open.upperBound, length: text.length - open.upperBound))
        guard close.location != NSNotFound else { return .init(id: id, label: label, text: template) }
        let selectionLength = close.location - open.upperBound
        let plain = (text.replacingCharacters(in: close, with: "") as NSString).replacingCharacters(in: open, with: "")
        return .init(id: id, label: label, text: plain, selection: .init(start: open.location, length: selectionLength))
    }
}
