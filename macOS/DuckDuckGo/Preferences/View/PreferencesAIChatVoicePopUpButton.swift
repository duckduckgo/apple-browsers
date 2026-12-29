//
//  PreferencesAIChatVoicePopUpButton.swift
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
import AVFoundation
import os.log
import SwiftUI

/// The AI Voice pop-up. Hovering a voice in its menu plays that voice's preview clip.
/// SwiftUI's Picker has no hover hook, hence NSPopUpButton.
struct AIChatVoicePopUpButton: NSViewRepresentable {
    let selection: DuckAiVoice
    let onSelect: (DuckAiVoice) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        for voice in DuckAiVoice.allCases {
            let item = NSMenuItem(title: voice.title, action: nil, keyEquivalent: "")
            item.representedObject = voice
            button.menu?.addItem(item)
        }
        button.menu?.delegate = context.coordinator
        button.target = context.coordinator
        button.action = #selector(Coordinator.itemSelected(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.onSelect = onSelect
        button.selectItem(at: DuckAiVoice.allCases.firstIndex(of: selection) ?? 0)
    }

    @MainActor
    final class Coordinator: NSObject, NSMenuDelegate {
        private static let barsSize = NSSize(width: 16, height: 12)
        private static let barsGap: CGFloat = 24

        var onSelect: (DuckAiVoice) -> Void = { _ in }
        private let player: DuckAiVoicePreviewPlaying
        private var barsTimer: Timer?
        private var previewItem: NSMenuItem?
        private var barsTabLocation: CGFloat = 0

        init(player: DuckAiVoicePreviewPlaying? = nil) {
            self.player = player ?? DuckAiVoicePreviewPlayer()
        }

        @objc func itemSelected(_ sender: NSPopUpButton) {
            stopPreview()
            guard let voice = sender.selectedItem?.representedObject as? DuckAiVoice else { return }
            onSelect(voice)
        }

        func menuWillOpen(_ menu: NSMenu) {
            let font = menu.font ?? .menuFont(ofSize: 0)
            let widestTitle = menu.items.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            barsTabLocation = ceil(widestTitle) + Self.barsGap + Self.barsSize.width
            // Room for the bars up front, so the open menu never has to grow; 40 covers the checkmark column and right margin.
            menu.minimumWidth = max(menu.minimumWidth, barsTabLocation + 40)
        }

        func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
            stopPreview()
            guard let item, let voice = item.representedObject as? DuckAiVoice else { return }
            player.play(voice)
            previewItem = item
            drawBars()
            let timer = Timer(timeInterval: 0.12, target: self, selector: #selector(barsTimerFired), userInfo: nil, repeats: true)
            // Menu tracking runs the main run loop in event-tracking mode.
            RunLoop.main.add(timer, forMode: .common)
            barsTimer = timer
        }

        func menuDidClose(_ menu: NSMenu) {
            player.stop()
            barsTimer?.invalidate()
            barsTimer = nil
            guard let item = previewItem else { return }
            previewItem = nil
            // NSMenu.h: don't modify menu items from within menuDidClose:.
            DispatchQueue.main.async { Self.restoreTitle(of: item) }
        }

        @objc private func barsTimerFired() {
            guard player.isPlaying else {
                stopPreview()
                return
            }
            drawBars()
        }

        private func stopPreview() {
            player.stop()
            barsTimer?.invalidate()
            barsTimer = nil
            if let previewItem {
                Self.restoreTitle(of: previewItem)
            }
            previewItem = nil
        }

        /// Setting `attributedTitle` also overwrites `title`, so put the voice's own title back.
        private static func restoreTitle(of item: NSMenuItem) {
            item.attributedTitle = nil
            if let voice = item.representedObject as? DuckAiVoice {
                item.title = voice.title
            }
        }

        private func drawBars() {
            guard let item = previewItem, let voice = item.representedObject as? DuckAiVoice else { return }
            let font = item.menu?.font ?? .menuFont(ofSize: 0)
            let attachment = NSTextAttachment()
            attachment.image = Self.barsImage()
            attachment.bounds = NSRect(origin: NSPoint(x: 0, y: (font.capHeight - Self.barsSize.height) / 2), size: Self.barsSize)

            let paragraph = NSMutableParagraphStyle()
            paragraph.tabStops = [NSTextTab(textAlignment: .right, location: barsTabLocation)]
            let title = NSMutableAttributedString(string: voice.title + "\t", attributes: [.font: font, .paragraphStyle: paragraph])
            title.append(NSAttributedString(attachment: attachment))
            item.attributedTitle = title
        }

        private static func barsImage() -> NSImage {
            let barCount = 4
            let heights = (0..<barCount).map { _ in CGFloat.random(in: 0.25...1) * barsSize.height }
            return NSImage(size: barsSize, flipped: false) { rect in
                let barWidth: CGFloat = 2.5
                let spacing = (rect.width - barWidth * CGFloat(barCount)) / CGFloat(barCount - 1)
                // Bars only show on the highlighted row.
                NSColor.selectedMenuItemTextColor.setFill()
                for (index, height) in heights.enumerated() {
                    let bar = NSRect(x: CGFloat(index) * (barWidth + spacing), y: (rect.height - height) / 2, width: barWidth, height: height)
                    NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
                }
                return true
            }
        }
    }
}

/// Lets tests keep off real audio, which blocks the main thread on CI runners.
@MainActor
protocol DuckAiVoicePreviewPlaying {
    var isPlaying: Bool { get }
    func play(_ voice: DuckAiVoice)
    func stop()
}

@MainActor
final class DuckAiVoicePreviewPlayer: DuckAiVoicePreviewPlaying {
    private var player: AVAudioPlayer?

    var isPlaying: Bool { player?.isPlaying ?? false }

    func play(_ voice: DuckAiVoice) {
        stop()
        guard let url = voice.previewURL else {
            Logger.aiChat.error("Missing Duck.ai voice preview for \(voice.rawValue, privacy: .public)")
            return
        }
        do {
            player = try AVAudioPlayer(contentsOf: url)
            player?.play()
        } catch {
            Logger.aiChat.error("Failed to play Duck.ai voice preview: \(error.localizedDescription)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
    }
}
