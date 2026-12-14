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

final class AIChatPromptSuggestionsProvider {
    typealias Chip = NewTabPageDataModel.OmnibarPromptSuggestion
    typealias ChipSet = NewTabPageDataModel.OmnibarPromptSuggestionSet

    static let chatLimit = 5

    private let keyValueStore: ThrowingKeyValueStoring
    private let featureFlagger: FeatureFlagger
    private let pixelFiring: PixelFiring?
    private let changedSubject = PassthroughSubject<Void, Never>()
    private var chatCountCancellable: AnyCancellable?
    private var chatCount = 0
    private var seenInMemory = Set<ChipSet>()
    private var latchedInMemory = Set<ChipSet>()
    /// Rows on screen per set. A set never latches while one is held, so its own "seen" can't hide it.
    private var heldRows: [ChipSet: Int] = [:]

    @MainActor
    init(keyValueStore: ThrowingKeyValueStoring, featureFlagger: FeatureFlagger, chatsObserver: DuckAiNativeChatsObserving?,
         pixelFiring: PixelFiring? = PixelKit.shared) {
        self.keyValueStore = keyValueStore
        self.featureFlagger = featureFlagger
        self.pixelFiring = pixelFiring

        chatCountCancellable = featureFlagger.updatesPublisher
            .map { [featureFlagger] in featureFlagger.isFeatureOn(.aiChatPromptSuggestions) }
            .prepend(featureFlagger.isFeatureOn(.aiChatPromptSuggestions))
            .removeDuplicates()
            .map { [weak self] isOn -> AnyPublisher<Int, Never> in
                guard isOn, let chatsObserver else {
                    // A count from before observation stopped must not qualify a set when it resumes.
                    self?.chatCount = 0
                    return Empty().eraseToAnyPublisher()
                }
                return chatsObserver.chatCountPublisher().replaceError(with: 0).eraseToAnyPublisher()
            }
            .switchToLatest()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] chatCount in
                self?.chatCount = chatCount
                self?.latchSeenSets()
            }
    }

    /// The sets the NTP may show: a latched set is sent empty. Nil when the flag is off or every set is latched.
    var promptSuggestions: NewTabPageDataModel.OmnibarPromptSuggestions? {
        guard featureFlagger.isFeatureOn(.aiChatPromptSuggestions) else { return nil }
        let sets = Self.chipSets
        let eligible = ChipSet.allCases.filter { !isLatched($0) }
        guard !eligible.isEmpty else { return nil }
        return .init(image: eligible.contains(.image) ? sets.image : [],
                     file: eligible.contains(.file) ? sets.file : [],
                     createImage: eligible.contains(.createImage) ? sets.createImage : [])
    }

    /// The set whose trigger applies alone, whatever the input text.
    static func triggerSet(attachments: [AIChatPanelAttachment], isCreateImageOn: Bool) -> ChipSet? {
        if isCreateImageOn { return attachments.isEmpty ? .createImage : nil }
        if attachments.isEmpty { return nil }
        if attachments.allSatisfy({ if case .image = $0 { true } else { false } }) { return .image }
        if attachments.allSatisfy({ if case .file = $0 { true } else { false } }) { return .file }
        return nil
    }

    /// The chips for an omnibar input: the one set whose trigger applies alone, while the input is empty.
    /// `holding` is the set this input already shows a row for, which stays eligible after it latches.
    func suggestions(attachments: [AIChatPanelAttachment], isCreateImageOn: Bool, text: String,
                     holding: ChipSet? = nil) -> (set: ChipSet, chips: [Chip])? {
        guard text.isEmpty, featureFlagger.isFeatureOn(.aiChatPromptSuggestions),
              let set = Self.triggerSet(attachments: attachments, isCreateImageOn: isCreateImageOn),
              !isLatched(set) || holding == set else { return nil }
        return (set, Self.chipSets.chips(for: set))
    }

    func chips(attachments: [AIChatPanelAttachment], isCreateImageOn: Bool, text: String, holding: ChipSet? = nil) -> [Chip] {
        suggestions(attachments: attachments, isCreateImageOn: isCreateImageOn, text: text, holding: holding)?.chips ?? []
    }

    // MARK: - Pixels

    /// A Fire Window impression is not recorded: it would leave a durable trace of that window.
    func reportShown(set: ChipSet, surface: AIChatPromptSuggestionsPixelSurface, isBurner: Bool = false) {
        if !isBurner { recordShown(set: set) }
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

    // MARK: - Latches

    private enum Flag: String, CaseIterable {
        case seen, latched
    }

    private func key(_ flag: Flag, _ set: ChipSet) -> String {
        "aiChatPromptSuggestions.\(flag.rawValue).\(set.rawValue)"
    }

    private func isPersisted(_ flag: Flag, _ set: ChipSet) -> Bool {
        (try? keyValueStore.object(forKey: key(flag, set)) as? Bool) ?? false
    }

    private func persist(_ flag: Flag, _ set: ChipSet) {
        do {
            try keyValueStore.set(true, forKey: key(flag, set))
        } catch {
            Logger.newTabPageOmnibar.error("Failed to store prompt suggestions \(flag.rawValue) flag in keyValueStore: \(error.localizedDescription)")
        }
    }

    private func isSeen(_ set: ChipSet) -> Bool {
        seenInMemory.contains(set) || isPersisted(.seen, set)
    }

    private func isLatched(_ set: ChipSet) -> Bool {
        latchedInMemory.contains(set) || isPersisted(.latched, set)
    }

    /// Writes that failed are retried here, on every later event, so a store that recovers catches up.
    private func flushPendingWrites() {
        for set in seenInMemory where !isPersisted(.seen, set) { persist(.seen, set) }
        for set in latchedInMemory where !isPersisted(.latched, set) { persist(.latched, set) }
    }

    private func recordShown(set: ChipSet) {
        guard featureFlagger.isFeatureOn(.aiChatPromptSuggestions) else { return }
        if !isSeen(set) {
            seenInMemory.insert(set)
            persist(.seen, set)
        }
        // Never notifies: republishing would clear the NTP chips, and a native row is held a moment later.
        latchSeenSets(notify: false)
    }

    /// A native row for `set` is on screen until `reportRowEnded`; a latch made meanwhile only notifies after it ends.
    func holdRow(set: ChipSet) {
        heldRows[set, default: 0] += 1
    }

    /// The row for `set` left the screen, because its trigger ended or the panel hid.
    func reportRowEnded(set: ChipSet) {
        guard let held = heldRows[set] else { return }
        heldRows[set] = held > 1 ? held - 1 : nil
        flushPendingWrites()
        if heldRows[set] == nil && isLatched(set) { changedSubject.send(()) }
    }

    /// A seen set latches the moment the count reaches the limit; a held row keeps showing until it ends.
    private func latchSeenSets(notify: Bool = true) {
        flushPendingWrites()
        guard chatCount >= Self.chatLimit else { return }
        var changed = false
        for set in ChipSet.allCases where isSeen(set) && !isLatched(set) {
            latchedInMemory.insert(set)
            persist(.latched, set)
            changed = changed || heldRows[set] == nil
        }
        if changed && notify { changedSubject.send(()) }
    }

    /// Debug aid: clears every latch and seen flag so the chips show again.
    func resetLatch() {
        seenInMemory = []
        latchedInMemory = []
        for set in ChipSet.allCases {
            for flag in Flag.allCases {
                do {
                    try keyValueStore.removeObject(forKey: key(flag, set))
                } catch {
                    Logger.newTabPageOmnibar.error("Failed to reset prompt suggestions \(flag.rawValue) flag in keyValueStore: \(error.localizedDescription)")
                }
            }
        }
        changedSubject.send(())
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
