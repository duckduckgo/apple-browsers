//
//  SelectionToolsPixelsTests.swift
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
@_spi(Testing) import PixelKit
import Testing
@testable import DuckDuckGo_Privacy_Browser

@Suite("Selection tools pixels")
final class SelectionToolsPixelsTests {

    private static let shown = "aichat_selection-tools_shown_macos"
    private static let action = "aichat_selection-tools_action_macos"

    private let pixelKit = PixelKitMock()
    // Kept alive: two short-lived objects can share an address, and so a tab key.
    private let tab = NSObject()
    private let otherTab = NSObject()
    private var now: TimeInterval = 100
    private lazy var pixels = SelectionToolsPixels(pixelFiring: pixelKit, userLanguage: { "en-US" }, now: { [unowned self] in now })

    // MARK: - Shown

    // The toolbar shows on almost every selection, so the count copy is sampled; the daily copy comes from every user.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsTheShownPixel_DailyAndSampled() {
        pixels.toolbarShown(inTab: ObjectIdentifier(tab), collapsed: true, selectionType: .question, editable: true)

        let parameters = ["state": "collapsed", "selection_type": "question", "editable": "true"]
        #expect(sent == [Sent(Self.shown, parameters, .daily), Sent(Self.shown, parameters, .sample(percentage: 1))])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func leavesOutTheSelectionType_WhenThePageDidNotReportIt() {
        pixels.toolbarShown(inTab: ObjectIdentifier(tab), collapsed: false, selectionType: nil, editable: false)

        #expect(sent.map(\.parameters) == [["state": "expanded", "editable": "false"], ["state": "expanded", "editable": "false"]])
    }

    // A page could report selections in a loop; a person can't make new ones this fast.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func countsShowingsInATab_AtMostOnceASecond() {
        showToolbar(in: tab)
        now += 0.5
        showToolbar(in: tab)
        now += 0.6
        showToolbar(in: tab)

        #expect(showings == 2)
    }

    // One page reporting selections in a loop mustn't hide the showings in the user's other tabs.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func countsShowingsInOtherTabs_WithinTheSameSecond() {
        showToolbar(in: tab)
        showToolbar(in: tab)
        showToolbar(in: otherTab)

        #expect(showings == 2)
    }

    // MARK: - Actions

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (reachedFromChip: true, inOverflow: true, state: "collapsed", placement: "overflow"),
        (reachedFromChip: false, inOverflow: false, state: "expanded", placement: "toolbar"),
    ])
    func sendsTheActionPixel_ForAToolbarAction(reachedFromChip: Bool, inOverflow: Bool, state: String, placement: String) {
        pixels.actionPicked("explain-selection", parameter: nil, surface: .toolbar(reachedFromChip: reachedFromChip, inOverflow: inOverflow),
                            selectionType: .question, editable: true)

        #expect(sent == [Sent(Self.action, ["surface": "toolbar", "placement": placement, "action": "explain-selection", "state": state,
                                            "selection_type": "question", "editable": "true"], .dailyAndCount)])
    }

    // Every context menu action is in its Duck.ai submenu, and the toolbar's state says nothing about the menu.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsTheActionPixel_ForAContextMenuAction() {
        pixels.actionPicked(SelectionAction.askID, parameter: nil, surface: .contextMenu, selectionType: .code, editable: false)

        #expect(sent == [Sent(Self.action, ["surface": "context-menu", "placement": "submenu", "action": "ask", "selection_type": "code",
                                            "editable": "false"], .dailyAndCount)])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func reportsANameItDoesNotBundle_AsCustom() {
        pixels.actionPicked("my-secret-skill", parameter: "Casual", surface: .toolbar(reachedFromChip: false, inOverflow: false),
                            selectionType: nil, editable: nil)

        #expect(sent == [Sent(Self.action, ["surface": "toolbar", "placement": "toolbar", "action": "custom", "state": "expanded"],
                              .dailyAndCount)])
    }

    // A user skill that replaces a bundled one may spell its name its own way.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func reportsABundledNameInAnyCase_AsTheBundledName() {
        pixels.actionPicked("Translate-Selection", parameter: "fr", surface: .contextMenu, selectionType: nil, editable: nil)

        #expect(sent.map(\.parameters) == [["surface": "context-menu", "placement": "submenu", "action": "translate-selection",
                                             "target_language": "other"]])
    }

    // The choices offer the user's language by its full tag and every other one by its primary tag.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (action: "translate-selection", parameter: "en-US", targetLanguage: "user-language"),
        (action: "translate-selection", parameter: "EN-us", targetLanguage: "user-language"),
        (action: "translate-selection", parameter: "fr", targetLanguage: "other"),
        (action: "change-tone-selection", parameter: "Casual", targetLanguage: nil),
        (action: "translate-selection", parameter: nil, targetLanguage: nil),
    ] as [(action: String, parameter: String?, targetLanguage: String?)])
    func sendsTheTargetLanguage_OnlyForTranslate(action: String, parameter: String?, targetLanguage: String?) {
        pixels.actionPicked(action, parameter: parameter, surface: .contextMenu, selectionType: nil, editable: nil)

        var expected = ["surface": "context-menu", "placement": "submenu", "action": action]
        expected["target_language"] = targetLanguage
        #expect(sent.map(\.parameters) == [expected])
    }

    // MARK: - Context menu, overflow items, dismissals and settings

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsTheContextMenuOpenedPixel() {
        pixels.contextMenuOpened()

        #expect(sent == [Sent("aichat_selection-tools_context-menu_opened_macos", [:], .dailyAndCount)])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (item: SelectionToolsOverflowItem.hide, value: "hide"),
        (item: .settings, value: "settings"),
    ])
    func sendsTheOverflowItemPixel(item: SelectionToolsOverflowItem, value: String) {
        pixels.overflowItemPicked(item)

        #expect(sent == [Sent("aichat_selection-tools_overflow_item_macos", ["item": value], .dailyAndCount)])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (reachedFromChip: true, selectionType: .question, parameters: ["state": "collapsed", "selection_type": "question", "editable": "true"]),
        (reachedFromChip: false, selectionType: nil, parameters: ["state": "expanded", "editable": "true"]),
    ] as [(reachedFromChip: Bool, selectionType: SelectionType?, parameters: [String: String])])
    func sendsTheDismissedPixel(reachedFromChip: Bool, selectionType: SelectionType?, parameters: [String: String]) {
        pixels.toolbarDismissed(reachedFromChip: reachedFromChip, selectionType: selectionType, editable: true)

        #expect(sent == [Sent("aichat_selection-tools_dismissed_macos", parameters, .dailyAndCount)])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (setting: SelectionToolsSetting.show, enabled: true, parameters: ["setting": "show", "enabled": "true"]),
        (setting: .expanded, enabled: false, parameters: ["setting": "expanded", "enabled": "false"]),
    ])
    func sendsTheSettingChangedPixel_EveryTime(setting: SelectionToolsSetting, enabled: Bool, parameters: [String: String]) {
        pixels.settingChanged(setting, enabled: enabled)

        #expect(sent == [Sent("aichat_selection-tools_setting_changed_macos", parameters, .standard)])
    }

    // MARK: - Definitions

    // The names are complete, so PixelKit mustn't add its m_mac_ prefix, and every one needs a definition.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsEveryPixelUnderItsFullName_WithItsDefinition() throws {
        showToolbar(in: tab)
        pixels.actionPicked(SelectionAction.askID, parameter: nil, surface: .contextMenu, selectionType: nil, editable: nil)
        pixels.contextMenuOpened()
        pixels.overflowItemPicked(.hide)
        pixels.toolbarDismissed(reachedFromChip: false, selectionType: nil, editable: false)
        pixels.settingChanged(.show, enabled: false)

        #expect(pixelKit.actualFireCalls.count == 7)
        #expect(pixelKit.actualFireCalls.allSatisfy { $0.pixel.namePrefix == .none })
        #expect(pixelKit.actualFireCalls.allSatisfy { $0.pixel.standardParameters == [.pixelSource] })
        let defined = Set(try Self.definitions().keys)
        #expect(Set(sent.map(\.name)).subtracting(defined).isEmpty)
    }

    // Every bundled selection skill is sent by name, so the definition must list each one.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func definesEveryBundledSelectionSkill() throws {
        let bundled = AIChatBundledSkills.selectionSkills.map(\.name)
        let action = try #require(Self.definitions()[Self.action] as? [String: Any])
        let parameters = try #require(action["parameters"] as? [Any])
        let actionParameter = try #require(parameters.compactMap { $0 as? [String: Any] }.first { $0["key"] as? String == "action" })
        let defined = Set(try #require(actionParameter["enum"] as? [String]))

        #expect(!bundled.isEmpty)
        #expect(Set(bundled + [SelectionAction.askID, "custom"]).subtracting(defined).isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func definesEverySelectionType() throws {
        let parameter = try #require(Self.json5(at: "params_dictionary.json5")["aiChatSelectionToolsSelectionType"] as? [String: Any])

        #expect(Set(try #require(parameter["enum"] as? [String])) == Set(SelectionType.allCases.map(\.rawValue)))
    }

    // MARK: - Helpers

    private struct Sent: Equatable {
        let name: String
        let parameters: [String: String]
        let frequency: PixelKit.Frequency

        init(_ name: String, _ parameters: [String: String], _ frequency: PixelKit.Frequency) {
            self.name = name
            self.parameters = parameters
            self.frequency = frequency
        }
    }

    private var sent: [Sent] {
        pixelKit.actualFireCalls.map { Sent($0.pixel.name, $0.pixel.parameters ?? [:], $0.frequency) }
    }

    /// Each counted showing sends a daily and a sampled copy.
    private var showings: Int {
        sent.filter { $0.name == Self.shown && $0.frequency == .daily }.count
    }

    private func showToolbar(in tab: NSObject) {
        pixels.toolbarShown(inTab: ObjectIdentifier(tab), collapsed: false, selectionType: .text, editable: false)
    }

    private static func definitions() throws -> [String: Any] {
        try json5(at: "definitions/aichat_selection_tools_pixels.json5")
    }

    private static func json5(at path: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PixelDefinitions/pixels").appendingPathComponent(path)
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url), options: .json5Allowed)
        return try #require(object as? [String: Any])
    }
}
