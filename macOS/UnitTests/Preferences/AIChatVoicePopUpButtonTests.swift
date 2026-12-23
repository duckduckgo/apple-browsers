//
//  AIChatVoicePopUpButtonTests.swift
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
import AppKit
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("AI Voice pop-up hover preview")
final class AIChatVoicePopUpButtonTests {

    private let menu = NSMenu()
    private let coordinator = AIChatVoicePopUpButton.Coordinator(player: SilentPreviewPlayer())

    init() {
        for voice in DuckAiVoice.allCases {
            let item = NSMenuItem(title: voice.title, action: nil, keyEquivalent: "")
            item.representedObject = voice
            menu.addItem(item)
        }
        menu.delegate = coordinator
        coordinator.menuWillOpen(menu)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Moving the highlight leaves every voice title intact", .timeLimit(.minutes(1)))
    func highlightKeepsTitles() {
        coordinator.menu(menu, willHighlight: menu.items[0])
        coordinator.menu(menu, willHighlight: menu.items[0])
        coordinator.menu(menu, willHighlight: menu.items[1])
        coordinator.menu(menu, willHighlight: nil)

        expectTitlesIntact()
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the menu mid-preview restores the voice title", .timeLimit(.minutes(1)))
    func closeRestoresTitle() async {
        coordinator.menu(menu, willHighlight: menu.items[0])
        coordinator.menuDidClose(menu)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }

        expectTitlesIntact()
    }

    private func expectTitlesIntact() {
        for (item, voice) in zip(menu.items, DuckAiVoice.allCases) {
            #expect(item.title == voice.title)
            #expect(item.attributedTitle == nil)
        }
    }
}

private final class SilentPreviewPlayer: DuckAiVoicePreviewPlaying {
    let isPlaying = false
    func play(_ voice: DuckAiVoice) {}
    func stop() {}
}
