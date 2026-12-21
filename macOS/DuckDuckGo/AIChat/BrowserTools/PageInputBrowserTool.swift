//
//  PageInputBrowserTool.swift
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
import Carbon.HIToolbox
import WebKit

/// Sends native input to a tab: clicks, keys, typed text, a paste and scrolling. The page receives them as the
/// user's own input, so it works where script events don't, such as Google Sheets' canvas grid.
@MainActor
final class PageInputBrowserTool: BrowserTool {

    static let maxActions = 50
    static let maxTypedTextLength = 2_000
    static let maxPastedTextLength = 100_000
    static let maxWait: UInt64 = 5_000

    enum Modifier: String, CaseIterable {
        case command, shift, option, control

        var flag: NSEvent.ModifierFlags {
            switch self {
            case .command: .command
            case .shift: .shift
            case .option: .option
            case .control: .control
            }
        }
    }

    enum Action: Equatable {
        case click(x: Double, y: Double, clickCount: Int)
        case key(PageInputKey, modifiers: NSEvent.ModifierFlags)
        case type(String)
        case paste(String)
        case scroll(x: Double, y: Double, deltaX: Int, deltaY: Int)
        case wait(milliseconds: UInt64)
    }

    let name = ClientToolCapability.pageInput.name
    let permissionMode = BrowserToolPermissionMode.auto

    let inputSchema: JSONValue = [
        "type": "object",
        "properties": [
            "tabId": [
                "type": "string",
                "description": "Optional. Omit for the current tab. The tab must be the one the window shows."
            ],
            "actions": [
                "type": "array",
                "description": "1 to 50 actions, run in order. x and y are pixels in the latest captureTab image.",
                "items": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["click", "key", "type", "paste", "scroll", "wait"]],
                        "x": ["type": "number"],
                        "y": ["type": "number"],
                        "clickCount": ["type": "integer"],
                        "key": ["type": "string"],
                        "modifiers": ["type": "array", "items": ["type": "string", "enum": ["command", "shift", "option", "control"]]],
                        "text": ["type": "string"],
                        "deltaX": ["type": "integer"],
                        "deltaY": ["type": "integer"],
                        "ms": ["type": "integer"]
                    ]
                ]
            ]
        ]
    ]

    private let windowControllersManager: WindowControllersManagerProtocol

    init(windowControllersManager: WindowControllersManagerProtocol) {
        self.windowControllersManager = windowControllersManager
    }

    func acceptsArguments(_ arguments: JSONValue?) -> Bool {
        Self.actions(from: arguments) != nil
    }

    func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult {
        guard !context.isBurner else { return .failure(.unavailable) }
        guard let actions = Self.actions(from: arguments) else { return .failure(.invalidArguments) }
        let tabID: TabIdentifier
        let webView: WKWebView
        switch BrowserToolPageControlTarget.resolve(arguments: arguments, context: context, in: windowControllersManager) {
        case .failure(let failure): return .failure(failure)
        case .success(let target):
            tabID = target.tabID
            webView = target.webView
        }

        let input = PageInputSynthesizer(webView: webView)
        var performed = 0
        for action in actions {
            guard !Task.isCancelled else { return .failure(.cancelled) }
            // The user may switch tabs while a long sequence runs; input must not land in another page.
            guard webView.window != nil, !webView.isHiddenOrHasHiddenAncestor else { break }
            await input.perform(action)
            performed += 1
        }

        return .success([
            "tabId": .string(tabID),
            "performed": .int(performed),
            "completed": .bool(performed == actions.count)
        ])
    }

    // MARK: - Arguments

    /// The actions to run, or nil when any of them breaks the contract.
    static func actions(from arguments: JSONValue?) -> [Action]? {
        guard let values = arguments?["actions"]?.arrayValue, (1...maxActions).contains(values.count) else { return nil }
        let actions = values.compactMap(action(from:))
        return actions.count == values.count ? actions : nil
    }

    private static func action(from value: JSONValue) -> Action? {
        guard let fields = value.objectValue, let kind = fields["action"]?.stringValue else { return nil }
        switch kind {
        case "click": return click(from: fields)
        case "key": return key(from: fields)
        case "type": return text(from: fields, maxLength: maxTypedTextLength).map { .type($0) }
        case "paste": return text(from: fields, maxLength: maxPastedTextLength).map { .paste($0) }
        case "scroll": return scroll(from: fields)
        case "wait": return wait(from: fields)
        default: return nil
        }
    }

    private static func click(from fields: [String: JSONValue]) -> Action? {
        guard let x = number(fields["x"]), let y = number(fields["y"]) else { return nil }
        let clickCount = fields["clickCount"]?.intValue ?? 1
        guard (1...3).contains(clickCount) else { return nil }
        return .click(x: x, y: y, clickCount: clickCount)
    }

    private static func key(from fields: [String: JSONValue]) -> Action? {
        guard let name = fields["key"]?.stringValue, let key = PageInputKey(name: name) else { return nil }
        let modifiers = (fields["modifiers"]?.arrayValue ?? []).map { $0.stringValue.flatMap(Modifier.init(rawValue:)) }
        guard !modifiers.contains(nil) else { return nil }
        return .key(key, modifiers: NSEvent.ModifierFlags(modifiers.compactMap { $0?.flag }))
    }

    private static func text(from fields: [String: JSONValue], maxLength: Int) -> String? {
        guard let text = fields["text"]?.stringValue, !text.isEmpty, text.count <= maxLength else { return nil }
        return text
    }

    private static func scroll(from fields: [String: JSONValue]) -> Action? {
        guard let x = number(fields["x"]), let y = number(fields["y"]) else { return nil }
        let deltaX = fields["deltaX"]?.intValue ?? 0
        let deltaY = fields["deltaY"]?.intValue ?? 0
        guard deltaX != 0 || deltaY != 0, abs(deltaX) <= 10_000, abs(deltaY) <= 10_000 else { return nil }
        return .scroll(x: x, y: y, deltaX: deltaX, deltaY: deltaY)
    }

    private static func wait(from fields: [String: JSONValue]) -> Action? {
        guard let ms = fields["ms"]?.intValue, ms >= 0, UInt64(ms) <= maxWait else { return nil }
        return .wait(milliseconds: UInt64(ms))
    }

    private static func number(_ value: JSONValue?) -> Double? {
        switch value {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }
}

/// A key the model names: a named key such as `Enter` or `ArrowDown`, or one printable character.
struct PageInputKey: Equatable {
    let keyCode: UInt16
    let characters: String
    let isFunctionKey: Bool

    private static let named: [String: (keyCode: UInt16, scalar: Int, isFunctionKey: Bool)] = [
        "enter": (UInt16(kVK_Return), 0x0D, false),
        "return": (UInt16(kVK_Return), 0x0D, false),
        "tab": (UInt16(kVK_Tab), 0x09, false),
        "escape": (UInt16(kVK_Escape), 0x1B, false),
        "backspace": (UInt16(kVK_Delete), 0x7F, false),
        "delete": (UInt16(kVK_ForwardDelete), NSDeleteFunctionKey, true),
        "space": (UInt16(kVK_Space), 0x20, false),
        "arrowleft": (UInt16(kVK_LeftArrow), NSLeftArrowFunctionKey, true),
        "arrowright": (UInt16(kVK_RightArrow), NSRightArrowFunctionKey, true),
        "arrowup": (UInt16(kVK_UpArrow), NSUpArrowFunctionKey, true),
        "arrowdown": (UInt16(kVK_DownArrow), NSDownArrowFunctionKey, true),
        "home": (UInt16(kVK_Home), NSHomeFunctionKey, true),
        "end": (UInt16(kVK_End), NSEndFunctionKey, true),
        "pageup": (UInt16(kVK_PageUp), NSPageUpFunctionKey, true),
        "pagedown": (UInt16(kVK_PageDown), NSPageDownFunctionKey, true),
        "f1": (UInt16(kVK_F1), NSF1FunctionKey, true),
        "f2": (UInt16(kVK_F2), NSF2FunctionKey, true),
        "f3": (UInt16(kVK_F3), NSF3FunctionKey, true),
        "f4": (UInt16(kVK_F4), NSF4FunctionKey, true),
        "f5": (UInt16(kVK_F5), NSF5FunctionKey, true),
        "f6": (UInt16(kVK_F6), NSF6FunctionKey, true),
        "f7": (UInt16(kVK_F7), NSF7FunctionKey, true),
        "f8": (UInt16(kVK_F8), NSF8FunctionKey, true),
        "f9": (UInt16(kVK_F9), NSF9FunctionKey, true),
        "f10": (UInt16(kVK_F10), NSF10FunctionKey, true),
        "f11": (UInt16(kVK_F11), NSF11FunctionKey, true),
        "f12": (UInt16(kVK_F12), NSF12FunctionKey, true)
    ]

    /// US layout key codes, so the page's `event.code` matches the character.
    private static let characterKeyCodes: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
        ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
        "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave, " ": kVK_Space
    ]

    private init(keyCode: UInt16, characters: String, isFunctionKey: Bool) {
        self.keyCode = keyCode
        self.characters = characters
        self.isFunctionKey = isFunctionKey
    }

    init?(name: String) {
        if let key = Self.namedKey(name) {
            self = key
        } else if name.count == 1, let character = name.first {
            self = PageInputKey(character: character)
        } else {
            return nil
        }
    }

    init(character: Character) {
        if character == "\n" || character == "\r", let enter = Self.namedKey("enter") {
            self = enter
        } else if character == "\t", let tab = Self.namedKey("tab") {
            self = tab
        } else {
            self = PageInputKey(keyCode: UInt16(Self.characterKeyCodes[character.lowercased().first ?? character] ?? 0),
                                characters: String(character),
                                isFunctionKey: false)
        }
    }

    private static func namedKey(_ name: String) -> PageInputKey? {
        guard let entry = named[name.lowercased()], let unicode = Unicode.Scalar(UInt32(entry.scalar)) else { return nil }
        return PageInputKey(keyCode: entry.keyCode, characters: String(Character(unicode)), isFunctionKey: entry.isFunctionKey)
    }
}

/// Builds AppKit events and hands them to the web view the way the window would, so WebKit treats them as trusted.
@MainActor
private struct PageInputSynthesizer {

    /// Lets the page handle one action before the next, as a person's input would.
    private static let settleDelay: UInt64 = 50_000_000
    private static let clickSettleDelay: UInt64 = 150_000_000
    /// The page reads the pasteboard asynchronously; restoring the user's clipboard earlier would paste that instead.
    private static let pasteRestoreDelay: UInt64 = 750_000_000

    let webView: WKWebView

    func perform(_ action: PageInputBrowserTool.Action) async {
        switch action {
        case .click(let x, let y, let clickCount):
            click(x: x, y: y, clickCount: clickCount)
            try? await Task.sleep(nanoseconds: Self.clickSettleDelay)
        case .key(let key, let modifiers):
            focusWebView()
            press(key, modifiers: modifiers)
            try? await Task.sleep(nanoseconds: Self.settleDelay)
        case .type(let text):
            focusWebView()
            for character in text {
                let key = PageInputKey(character: character)
                press(key, modifiers: character.isUppercase ? .shift : [])
            }
            try? await Task.sleep(nanoseconds: Self.settleDelay)
        case .paste(let text):
            await paste(text)
        case .scroll(let x, let y, let deltaX, let deltaY):
            scroll(x: x, y: y, deltaX: deltaX, deltaY: deltaY)
            try? await Task.sleep(nanoseconds: Self.settleDelay)
        case .wait(let milliseconds):
            try? await Task.sleep(nanoseconds: milliseconds * 1_000_000)
        }
    }

    private func focusWebView() {
        guard let window = webView.window, window.firstResponder !== webView else { return }
        window.makeFirstResponder(webView)
    }

    // MARK: Mouse

    private func click(x: Double, y: Double, clickCount: Int) {
        guard let window = webView.window else { return }
        let scale = BrowserToolPageControlTarget.scale(for: webView)
        let location = BrowserToolPageControlTarget.windowPoint(imageX: x, imageY: y, scale: scale, in: webView)
        if let moved = mouseEvent(.mouseMoved, at: location, in: window, clickCount: 0) {
            webView.mouseMoved(with: moved)
        }
        // A double click is two clicks, the second carrying clickCount 2, as AppKit sends them.
        for count in 1...clickCount {
            guard let down = mouseEvent(.leftMouseDown, at: location, in: window, clickCount: count),
                  let up = mouseEvent(.leftMouseUp, at: location, in: window, clickCount: count) else { return }
            window.sendEvent(down)
            window.sendEvent(up)
        }
    }

    private func mouseEvent(_ type: NSEvent.EventType, at location: NSPoint, in window: NSWindow, clickCount: Int) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount,
                           pressure: type == .leftMouseDown ? 1 : 0)
    }

    private func scroll(x: Double, y: Double, deltaX: Int, deltaY: Int) {
        guard let window = webView.window, let screen = window.screen ?? NSScreen.screens.first else { return }
        let scale = BrowserToolPageControlTarget.scale(for: webView)
        let windowLocation = BrowserToolPageControlTarget.windowPoint(imageX: x, imageY: y, scale: scale, in: webView)
        let screenLocation = window.convertPoint(toScreen: windowLocation)
        // Core Graphics puts the origin at the top left of the primary display.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        // A positive wheel delta scrolls up, so a positive deltaY (scroll down) is negated.
        guard let cgEvent = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                    wheel1: Int32(-deltaY), wheel2: Int32(-deltaX), wheel3: 0) else { return }
        cgEvent.location = CGPoint(x: screenLocation.x, y: primaryHeight - screenLocation.y)
        guard let event = NSEvent(cgEvent: cgEvent) else { return }
        webView.scrollWheel(with: event)
    }

    // MARK: Keyboard

    private func press(_ key: PageInputKey, modifiers: NSEvent.ModifierFlags) {
        guard let window = webView.window else { return }
        var flags = modifiers
        if key.isFunctionKey { flags.insert([.function, .numericPad]) }
        let charactersIgnoringModifiers = modifiers.contains(.shift) ? key.characters : key.characters.lowercased()
        // Shortcuts produce no text, so AppKit gives them the unmodified characters.
        let characters = modifiers.intersection([.command, .control]).isEmpty ? key.characters : charactersIgnoringModifiers
        let timestamp = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: timestamp,
                                          windowNumber: window.windowNumber, context: nil, characters: characters,
                                          charactersIgnoringModifiers: charactersIgnoringModifiers, isARepeat: false, keyCode: key.keyCode),
              let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: flags, timestamp: timestamp,
                                        windowNumber: window.windowNumber, context: nil, characters: characters,
                                        charactersIgnoringModifiers: charactersIgnoringModifiers, isARepeat: false, keyCode: key.keyCode) else { return }
        // Command shortcuts go to the page first; whatever it leaves falls through to a plain key down, never to the
        // app's menus, so a shortcut such as Command-W can't close the tab.
        if modifiers.contains(.command) {
            if !webView.performKeyEquivalent(with: down) {
                webView.keyDown(with: down)
            }
        } else {
            webView.keyDown(with: down)
        }
        webView.keyUp(with: up)
    }

    // MARK: Paste

    /// Pastes through the Edit menu's action rather than Command-V, so it works whatever the page does with shortcuts.
    /// The user's clipboard is put back afterwards.
    private func paste(_ text: String) async {
        let pasteboard = NSPasteboard.general
        let saved = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { contents, type in
                contents[type] = item.data(forType: type)
            }
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let changeCount = pasteboard.changeCount

        focusWebView()
        NSApp.sendAction(#selector(NSText.paste(_:)), to: webView, from: nil)
        try? await Task.sleep(nanoseconds: Self.pasteRestoreDelay)

        // Something else wrote to the clipboard meanwhile, likely the user: keep theirs.
        guard pasteboard.changeCount == changeCount else { return }
        pasteboard.clearContents()
        let items = saved.map { contents in
            let item = NSPasteboardItem()
            for (type, data) in contents {
                item.setData(data, forType: type)
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }
}
