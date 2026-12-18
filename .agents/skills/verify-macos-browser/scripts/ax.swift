//
//  ax.swift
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

import AppKit
import ApplicationServices

// Drives the verify build through the accessibility tree and real mouse/keyboard events.
// verify.sh builds it into ../.bin/ax and calls it; in a VM it runs over ssh.
// The process that runs it needs the Accessibility grant (and Screen Recording for screenshots).
// Target: the app whose name contains $VERIFY_APP (e.g. "verify-tool-prompt").
// Usage: ax dump [depth] [web] | find <text> | findmain <text> | press <idOrText> [nth=<n>]
//        | clickel <idOrText> [nth=<n>] [mods=cmd+shift] [button=right|middle] | hover <idOrText> [nth=<n>]
//        | drag <idOrText> [nth=<n>] (--to <idOrText> [nth=<n>] | --by <dx> <dy>) | click x y [cmd]
//        | type <text> | key <code> [cmd|shift|opt|ctrl]... | activate | frame | front | winrect | setwin x y w h
//        | grants | appearance [light|dark] | launch-frame <display>
// Refusals exit nonzero before anything is done: APP NOT RUNNING, NOT FRONTMOST, NOT FOUND, AMBIGUOUS, DISABLED, OFF WINDOW,
// COVERED, NOT FOCUSED. Each action's last line is changed=yes|no: whether the accessibility tree changed after it.
let args = CommandLine.arguments.dropFirst()
let cmd = args.first ?? "dump"
let rest = Array(args.dropFirst())

// grants: whether this process holds Accessibility and Screen Recording. Reads only: never prompts, needs no app.
if cmd == "grants" {
    print("accessibility=\(AXIsProcessTrusted()) screen-recording=\(CGPreflightScreenCaptureAccess())"); exit(0)
}
func builtInDisplay() -> (index: Int, id: CGDirectDisplayID)? {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else {
        print("Cannot list active displays")
        exit(2)
    }
    guard let index = ids.prefix(Int(count)).firstIndex(where: { CGDisplayIsBuiltin($0) != 0 }) else { return nil }
    return (index + 1, ids[index])
}
func checkLaunchDisplay(primaryIsBuiltIn: Bool, savedFrameOnBuiltIn: Bool) {
    if !primaryIsBuiltIn && !savedFrameOnBuiltIn {
        print("INCONCLUSIVE: The app would open its first window on the external display: its saved window frame is not on the built-in display.")
        exit(2)
    }
}
func savedFrame(_ saved: String?, isOn screen: CGRect) -> Bool {
    let parts = (saved ?? "").split(separator: " ").compactMap { Double($0) }
    guard parts.count >= 4 else { return false }
    return screen.contains(CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]))
}
func launchFrame(visible: CGRect) -> String {
    let width = min(1280, visible.width)
    let window = CGRect(x: floor(visible.midX - width / 2), y: visible.minY, width: width, height: visible.height)
    return [window.minX, window.minY, window.width, window.height, visible.minX, visible.minY, visible.width, visible.height]
        .map { String(Int($0)) }.joined(separator: " ")
}
func screen(_ id: CGDirectDisplayID) -> NSScreen? {
    NSScreen.screens.first { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == id }
}
func savedWindowFrame() -> String? {
    guard let bundle = ProcessInfo.processInfo.environment["VERIFY_BUNDLE_ID"] else { return nil }
    CFPreferencesAppSynchronize(bundle as CFString)
    return CFPreferencesCopyAppValue("NSWindow Frame MainWindow" as CFString, bundle as CFString) as? String
}
func builtInID(_ index: String?) -> CGDirectDisplayID {
    guard let display = builtInDisplay(), String(display.index) == index else {
        print("Built-in display changed or unavailable")
        exit(2)
    }
    return display.id
}
func checkScreen(session: [String: Any]?, asleep: Bool) {
    let locked = session?["CGSSessionScreenIsLocked"] as? Bool == true
    if locked || asleep || session == nil {
        let reason = locked ? "The screen is locked" : asleep ? "The display is asleep" : "Cannot read the Mac session"
        print("SCREEN UNAVAILABLE: \(reason). Wake and unlock the Mac and run again.")
        exit(2)
    }
}
func checkScreen() {
    checkScreen(session: CGSessionCopyCurrentDictionary() as? [String: Any], asleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0)
}
checkScreen()
if cmd == "check-launch" {
    if let index = rest.first {
        let id = builtInID(index)
        checkLaunchDisplay(primaryIsBuiltIn: id == CGMainDisplayID(),
                           savedFrameOnBuiltIn: savedFrame(savedWindowFrame(), isOn: screen(id)?.frame ?? .zero))
    }
    exit(0)
}
if cmd == "built-in" {
    guard let (index, _) = builtInDisplay() else { exit(0) }
    print(index)
    exit(0)
}
if cmd == "launch-frame" {
    guard let visible = screen(builtInID(rest.first))?.visibleFrame else {
        print("Cannot read the built-in display's usable area")
        exit(2)
    }
    print(launchFrame(visible: visible))
    exit(0)
}
func usableFrame(_ id: CGDirectDisplayID) -> CGRect {
    guard let screen = screen(id) else {
        print("Cannot read the built-in display's usable area")
        exit(2)
    }
    let bounds = CGDisplayBounds(id)
    let visible = screen.visibleFrame
    let left = bounds.minX + visible.minX - screen.frame.minX
    let top = bounds.minY + screen.frame.maxY - visible.maxY
    return CGRect(x: left, y: top, width: visible.width, height: visible.height)
}
func builtInFrame(_ area: CGRect) -> CGRect {
    let width = min(1280, area.width)
    return CGRect(x: floor(area.midX - width / 2), y: area.minY, width: width, height: area.height)
}
func checkCapture(_ rect: CGRect, in area: CGRect) {
    guard !rect.isEmpty, area.contains(rect) else {
        print("OFF DISPLAY: Cannot capture \(rect) on the built-in display")
        exit(2)
    }
}
// appearance [light|dark]: the system-wide appearance, set if given, then read back. Needs no app. Only verify.sh calls
// it, and only in a VM. SkyLight's own switch, as System Settings uses it: osascript to System Events would raise an
// Automation prompt in an ssh session.
if cmd == "appearance" {
    let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    guard let set = dlsym(sky, "SLSSetAppearanceThemeLegacy"), let get = dlsym(sky, "SLSGetAppearanceThemeLegacy") else {
        print("NO APPEARANCE SWITCH: SkyLight's SLSSetAppearanceThemeLegacy is missing on this macOS"); exit(2)
    }
    if let want = rest.first {
        guard want == "light" || want == "dark" else { print("appearance: light or dark"); exit(64) }
        unsafeBitCast(set, to: (@convention(c) (Bool) -> Void).self)(want == "dark")
        usleep(500_000)
    }
    print(unsafeBitCast(get, to: (@convention(c) () -> Bool).self)() ? "dark" : "light"); exit(0)
}
guard let target = ProcessInfo.processInfo.environment["VERIFY_APP"], !target.isEmpty else {
    print("Set VERIFY_APP to the app name, e.g. verify-<topic>"); exit(1)
}
// By the executable's name, not localizedName: under another language the app's InfoPlist.strings name it "DuckDuckGo".
// Not the bundle's: in a VM every run's app is "DuckDuckGo - verify.app".
guard let app = NSWorkspace.shared.runningApplications.first(where: { ($0.executableURL?.lastPathComponent ?? "").contains(target) }) else {
    print("APP NOT RUNNING: \(target)"); exit(1)
}
let root = AXUIElementCreateApplication(app.processIdentifier)
if cmd != "front" && cmd != "activate",
   NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
    print("NOT FRONTMOST: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing") is in front; nothing read or done")
    exit(2)
}

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func str(_ e: AXUIElement, _ name: String) -> String {
    guard let v = attr(e, name) else { return "" }
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return ""
}
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let pv = attr(e, kAXPositionAttribute) { AXValueGetValue(pv as! AXValue, .cgPoint, &p) }
    if let sv = attr(e, kAXSizeAttribute) { AXValueGetValue(sv as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func children(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func describe(_ e: AXUIElement) -> String {
    let f = frame(e)
    var parts = [str(e, kAXRoleAttribute)]
    let sub = str(e, kAXSubroleAttribute); if !sub.isEmpty { parts.append("(\(sub))") }
    let id = str(e, "AXIdentifier"); if !id.isEmpty { parts.append("id=\(id)") }
    let t = str(e, kAXTitleAttribute); if !t.isEmpty { parts.append("title=\"\(t.prefix(120))\"") }
    let d = str(e, kAXDescriptionAttribute); if !d.isEmpty { parts.append("desc=\"\(d.prefix(120))\"") }
    let v = str(e, kAXValueAttribute); if !v.isEmpty { parts.append("value=\"\(v.prefix(200).replacingOccurrences(of: "\n", with: "⏎"))\"") }
    parts.append("@\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))")
    return parts.joined(separator: " ")
}
func walk(_ e: AXUIElement, depth: Int, max: Int, visit: (AXUIElement, Int) -> Bool) {
    guard visit(e, depth), depth < max else { return }
    for c in children(e) { walk(c, depth: depth + 1, max: max, visit: visit) }
}
func matchingWebText(_ area: AXUIElement, phrases: [String]) -> [String] {
    guard !phrases.isEmpty else { return [] }
    var text = [String]()
    walk(area, depth: 0, max: 60) { element, depth in
        let role = str(element, kAXRoleAttribute)
        if role == kAXStaticTextRole {
            text.append(str(element, kAXValueAttribute))
        }
        return depth == 0 || role != "AXWebArea"
    }
    let page = text.joined(separator: " ")
    let rendered = !frame(area).isEmpty && !page.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return (rendered ? ["rendered"] : []) + phrases.filter { page.contains($0) }
}

func matchTier(_ query: String, attribute: (String) -> String) -> Int? {
    let identifier = attribute("AXIdentifier")
    if query.hasPrefix("id=") { return identifier == query.dropFirst(3) ? 0 : nil }
    if identifier == query { return 0 }
    let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute].map(attribute)
    if labels.contains(query) { return 1 }
    return ([identifier] + labels).contains { $0.localizedCaseInsensitiveContains(query) } ? 2 : nil
}
func matches(_ e: AXUIElement, _ q: String) -> Bool {
    matchTier(q) { str(e, $0) } != nil
}
// The one element a press/clickel/hover targets. Matches are tiered: exact AX id, then exact title/desc/value, then
// contains; the first non-empty tier wins. More than one match there is refused (exit 2, listing them) unless the
// query ends with nth=<n> (0-based, in tree order): it never guesses.
func findOne(_ words: [String], in scope: AXUIElement = root) -> AXUIElement {
    var words = words, nth: Int?
    if let last = words.last, last.hasPrefix("nth="), let n = Int(last.dropFirst(4)) { nth = n; words.removeLast() }
    let q = words.joined(separator: " ")
    var tiers: [[AXUIElement]] = [[], [], []]
    walk(scope, depth: 0, max: 60) { e, _ in
        if let tier = matchTier(q, attribute: { str(e, $0) }) { tiers[tier].append(e) }
        return true
    }
    let matchesInTier = tiers.first { !$0.isEmpty } ?? []
    let found = matchesInTier.filter { element in
        if cmd == "menu-value" {
            return str(element, kAXRoleAttribute) == kAXMenuItemRole && !frame(element).isEmpty
        }
        return cmd != "clickel" || str(element, kAXRoleAttribute) != kAXMenuItemRole || !frame(element).isEmpty
    }
    if found.isEmpty { print("NOT FOUND: \(q)"); exit(2) }
    if let nth {
        guard nth >= 0, nth < found.count else { print("NOT FOUND: \(q) nth=\(nth) (\(found.count) matches)"); exit(2) }
        return found[nth]
    }
    if found.count > 1 {
        print("AMBIGUOUS: \(found.count) elements match \(q); add nth=<n>:")
        for (i, e) in found.enumerated() { print("  nth=\(i) \(describe(e))") }
        exit(2)
    }
    return found[0]
}
// A target the user couldn't act on is refused before anything happens: disabled, or with its center outside its
// window (scrolled away, collapsed, hidden). Menu items open outside every window, so only their enabled state counts.
func actionable(_ e: AXUIElement) -> AXUIElement {
    if (attr(e, kAXEnabledAttribute) as? Bool) == false { print("DISABLED: \(describe(e))"); exit(2) }
    let role = str(e, kAXRoleAttribute)
    if role == kAXMenuItemRole || role == kAXMenuBarItemRole { return e }
    let f = frame(e), center = CGPoint(x: f.midX, y: f.midY)
    let windows = attr(e, kAXWindowAttribute).map { [$0 as! AXUIElement] } ?? (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    guard f.width > 0, f.height > 0, windows.contains(where: { frame($0).contains(center) }) else {
        print("OFF WINDOW: its center is outside its window (scroll it into view first): \(describe(e))"); exit(2)
    }
    return e
}
// The front browser window: a tooltip (AXHelpTag) or popover is listed as a window too, and comes first while it shows.
func frontWindow() -> AXUIElement? {
    (attr(root, kAXWindowsAttribute) as? [AXUIElement])?.first { str($0, kAXSubroleAttribute) == kAXStandardWindowSubrole }
}
// A pointer action lands on whatever is on top at the element's center: refused when that is another window (a second
// browser window, a popover) or another app's dialog.
func uncovered(_ e: AXUIElement) -> AXUIElement {
    guard let mine = attr(e, kAXWindowAttribute) else { return e }
    let f = frame(e)
    var hit: AXUIElement?, pid: pid_t = 0
    AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(f.midX), Float(f.midY), &hit)
    if let hit { AXUIElementGetPid(hit, &pid) }
    let theirs = hit.flatMap { str($0, kAXRoleAttribute) == kAXWindowRole ? $0 : attr($0, kAXWindowAttribute) }
    guard pid == app.processIdentifier, let theirs, CFEqual(theirs, mine) else {
        print("COVERED: \(hit.map(describe) ?? "nothing") is over its center: \(describe(e))"); exit(2)
    }
    return e
}
// What the app shows through AX, as one number: each element's role, id, texts, value, enabled, focused and selected
// state and frame (scrolling moves frames), and which element has keyboard focus. Equal before and after an action:
// the action changed nothing the tree shows. One IPC per element; at most 20000 elements.
let digestAttributes = [kAXRoleAttribute, "AXIdentifier", kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                        kAXEnabledAttribute, kAXFocusedAttribute, kAXSelectedAttribute, kAXPositionAttribute,
                        kAXSizeAttribute, kAXChildrenAttribute] as CFArray
func digest() -> Int {
    var h = Hasher(), seen = 0
    func visit(_ e: AXUIElement, _ depth: Int) {
        var values: CFArray?
        seen += 1
        guard seen < 20000, AXUIElementCopyMultipleAttributeValues(e, digestAttributes, [], &values) == .success,
              let list = values as? [AnyObject] else { return }
        for v in list {
            if let s = v as? String {
                h.combine(s)
            } else if let n = v as? NSNumber {
                h.combine(n.doubleValue)
            } else if CFGetTypeID(v) == AXValueGetTypeID() {
                var p = CGPoint.zero, z = CGSize.zero
                if AXValueGetValue(v as! AXValue, .cgPoint, &p) { h.combine(p.x); h.combine(p.y) }
                if AXValueGetValue(v as! AXValue, .cgSize, &z) { h.combine(z.width); h.combine(z.height) }
            } else if let kids = v as? [AXUIElement], depth < 60 {
                h.combine(kids.count); kids.forEach { visit($0, depth + 1) }
            } else {
                h.combine(0)
            }
        }
    }
    visit(root, 0)
    if let f = attr(root, kAXFocusedUIElementAttribute) { h.combine(describe(f as! AXUIElement)) }
    return h.finalize()
}
// Run an action, then print whether the tree changed within 1.5 s (`changed=yes|no`, the last line). harness.py lists
// actions that changed nothing under Warnings: there the proof's own reads must show the effect.
func acting(_ action: () -> Void) {
    let before = digest()
    checkScreen()
    action()
    let end = Date().addingTimeInterval(1.5)
    var changed = false
    repeat { usleep(100_000); changed = digest() != before } while !changed && Date() < end
    print("changed=\(changed ? "yes" : "no")")
}
// Text goes only to a focused element that takes it: a frontmost window can have no keyboard focus (seen in a VM).
func refuseUnfocusedTyping() {
    guard let f = attr(root, kAXFocusedUIElementAttribute) else { print("NOT FOCUSED: no element has keyboard focus; click the field first"); exit(2) }
    let e = f as! AXUIElement
    var settable = DarwinBoolean(false)
    AXUIElementIsAttributeSettable(e, kAXValueAttribute as CFString, &settable)
    let textRoles: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField"]
    guard settable.boolValue || textRoles.contains(str(e, kAXRoleAttribute)) else {
        print("NOT FOCUSED: the focused element takes no text; click the field first: \(describe(e))"); exit(2)
    }
}
func checkClick(_ point: CGPoint, bounds: CGRect) {
    guard bounds.contains(point) else {
        print("Refusing a click outside the built-in display")
        exit(2)
    }
}
func postKey(_ event: CGEvent?) {
    guard let display = ProcessInfo.processInfo.environment["VERIFY_BUILTIN_DISPLAY"], !display.isEmpty else {
        event?.post(tap: .cghidEventTap)
        return
    }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
          let focused = attr(root, kAXFocusedWindowAttribute),
          CGDisplayBounds(builtInID(display)).contains(frame(focused as! AXUIElement)) else {
        print("NOT FOCUSED: expected the test app on the built-in display")
        exit(2)
    }
    event?.postToPid(app.processIdentifier)
}

func mouseClick(_ p: CGPoint, flags: CGEventFlags = [], button: CGMouseButton = .left, hover: Bool = false) {
    checkScreen()
    if let display = ProcessInfo.processInfo.environment["VERIFY_BUILTIN_DISPLAY"], !display.isEmpty {
        checkClick(p, bounds: CGDisplayBounds(builtInID(display)))
    }
    let src = CGEventSource(stateID: .hidSystemState)
    CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    if hover { return }
    usleep(80_000)
    let (downType, upType): (CGEventType, CGEventType) = button == .left ? (.leftMouseDown, .leftMouseUp)
        : button == .right ? (.rightMouseDown, .rightMouseUp) : (.otherMouseDown, .otherMouseUp)
    let down = CGEvent(mouseEventSource: src, mouseType: downType, mouseCursorPosition: p, mouseButton: button)
    down?.flags = flags; down?.post(tap: .cghidEventTap)
    usleep(60_000)
    let up = CGEvent(mouseEventSource: src, mouseType: upType, mouseCursorPosition: p, mouseButton: button)
    up?.flags = flags; up?.post(tap: .cghidEventTap)
}
// A left-button drag as a hand makes it: press, hold, move in small steps, hold over the target, release. AppKit starts
// a drag session only once the held pointer passes a threshold, and drop targets validate on each move.
func mouseDrag(from a: CGPoint, to b: CGPoint) {
    checkScreen()
    if let display = ProcessInfo.processInfo.environment["VERIFY_BUILTIN_DISPLAY"], !display.isEmpty {
        let bounds = CGDisplayBounds(builtInID(display))
        checkClick(a, bounds: bounds)
        checkClick(b, bounds: bounds)
    }
    func post(_ type: CGEventType, _ p: CGPoint) {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
        e?.setIntegerValueField(.mouseEventClickState, value: 1)
        e?.post(tap: .cghidEventTap)
    }
    post(.mouseMoved, a); usleep(100_000)
    post(.leftMouseDown, a); usleep(600_000)
    for i in 1...5 { post(.leftMouseDragged, CGPoint(x: a.x + CGFloat(i), y: a.y)); usleep(50_000) }
    let steps = 30
    for i in 1...steps {
        let t = CGFloat(i) / CGFloat(steps)
        post(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); usleep(50_000)
    }
    for i in 0..<10 { post(.leftMouseDragged, CGPoint(x: b.x + CGFloat(i % 2), y: b.y)); usleep(100_000) }
    post(.leftMouseDragged, b); usleep(100_000)
    post(.leftMouseUp, b)
}
// Removes a trailing key=value option (mods=, button=) from a target's words; nth= stays for findOne.
func option(_ words: inout [String], _ key: String) -> String? {
    guard let i = words.lastIndex(where: { $0.hasPrefix(key + "=") }) else { return nil }
    return String(words.remove(at: i).dropFirst(key.count + 1))
}
func modifierFlags(_ words: [String]) -> CGEventFlags {
    var flags: CGEventFlags = []
    if words.contains("cmd") { flags.insert(.maskCommand) }
    if words.contains("shift") { flags.insert(.maskShift) }
    if words.contains("opt") { flags.insert(.maskAlternate) }
    if words.contains("ctrl") { flags.insert(.maskControl) }
    return flags
}

func openedMenu(_ item: AXUIElement) -> AXUIElement? {
    let end = Date().addingTimeInterval(1.5)
    repeat {
        if let menu = children(item).first(where: { str($0, kAXRoleAttribute) == kAXMenuRole && !frame($0).isEmpty }) {
            return menu
        }
        usleep(50_000)
    } while Date() < end
    return nil
}

func submenu(_ item: AXUIElement) -> AXUIElement {
    for action in [kAXShowMenuAction, kAXPressAction] {
        checkScreen()
        if AXUIElementPerformAction(item, action as CFString) == .success, let menu = openedMenu(item) { return menu }
    }
    let rect = frame(item)
    mouseClick(CGPoint(x: rect.midX, y: rect.midY), hover: true)
    guard let menu = openedMenu(item) else { print("Menu did not open"); exit(2) }
    return menu
}

func menuValue(_ titles: [String], prefix: String) -> String {
    let matches = titles.filter { $0.hasPrefix(prefix) }
    guard matches.count == 1 else { print("Expected one menu item starting with \(prefix)"); exit(2) }
    return matches[0].dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
}

func appWindows() -> [AXUIElement] {
    (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
}

func waitForWindowState(_ failure: String, until ready: () -> Bool) {
    let end = Date().addingTimeInterval(60)
    repeat {
        checkScreen()
        if ready() { return }
        usleep(100_000)
    } while Date() < end
    print(failure)
    exit(2)
}

func checkWindows(_ windows: [[String: Any]], pid: pid_t, bounds: CGRect, builtIn: Bool, hide: () -> Void) -> [(CGRect, CGWindowID)] {
    var frames = [(CGRect, CGWindowID)]()
    for window in windows where (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid {
        guard let values = window[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: values as CFDictionary) else {
            hide()
            print("Cannot read window bounds for pid \(pid)")
            exit(2)
        }
        if builtIn && !bounds.contains(rect) {
            hide()
            print("OFF DISPLAY: Window \(rect) for pid \(pid) is outside the built-in display \(bounds)")
            exit(2)
        }
        if window[kCGWindowLayer as String] as? Int == 0, !rect.isEmpty, bounds.contains(rect),
           let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value {
            frames.append((rect, id))
        }
    }
    return frames
}

func visibleWindows(on display: String?) -> [(CGRect, CGWindowID)] {
    let builtIn = display != "main"
    let bounds = CGDisplayBounds(builtIn ? builtInID(display) : CGMainDisplayID())
    guard let visible = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
        app.hide()
        print("Cannot read on-screen windows")
        exit(2)
    }
    return checkWindows(visible, pid: app.processIdentifier, bounds: bounds, builtIn: builtIn) { app.hide() }
}

func checkBuiltInWindows() {
    let expected = appWindows().filter {
        str($0, kAXSubroleAttribute) == kAXStandardWindowSubrole && attr($0, kAXMinimizedAttribute) as? Bool != true
    }.count
    waitForWindowState("Expected \(expected) visible app windows on the built-in display") {
        let count = visibleWindows(on: rest.first).count
        return count >= max(1, expected) && attr(root, kAXFrontmostAttribute) as? Bool == true
    }
}

switch cmd {
case "check-built-in":
    checkBuiltInWindows()
case "activate":
    app.activate()
case "dump":
    let max = Int(rest.first ?? "") ?? 12
    let skipWeb = !rest.contains("web")
    walk(root, depth: 0, max: max) { e, d in
        print(String(repeating: "  ", count: d) + describe(e))
        let role = str(e, kAXRoleAttribute)
        return !(skipWeb && role == "AXWebArea") && role != "AXMenuBar"
    }
case "find":
    let q = rest.joined(separator: " ")
    walk(root, depth: 0, max: 60) { e, _ in
        if matches(e, q) { print(describe(e)) }
        return true
    }
case "findmain", "web-urls", "findmain-result":
    guard let w = attr(root, kAXMainWindowAttribute) else { print("NO MAIN WINDOW"); exit(2) }
    let q = rest.joined(separator: " ")
    var editor = false, result = false
    walk(w as! AXUIElement, depth: 0, max: 60) { e, _ in
        if cmd == "findmain-result" {
            let role = str(e, kAXRoleAttribute)
            if role == kAXTextAreaRole && str(e, "AXIdentifier") == rest.first { editor = true }
            if role == kAXStaticTextRole && str(e, kAXValueAttribute) == rest.last { result = true }
            return role != "AXWebArea"
        }
        if cmd == "web-urls" {
            guard str(e, kAXRoleAttribute) == "AXWebArea" else { return true }
            if let url = attr(e, kAXURLAttribute) as? URL {
                let found = matchingWebText(e, phrases: rest)
                print(([url.absoluteString] + found).joined(separator: "\t"))
            }
            return false
        }
        if matches(e, q) { print(describe(e)) }
        return true
    }
    if editor && result { print("found") }
case "focus-sheet":
    guard let window = attr(root, kAXFocusedWindowAttribute) else { exit(2) }
    var sheets = [AXUIElement]()
    walk(window as! AXUIElement, depth: 0, max: 60) { e, _ in
        let role = str(e, kAXRoleAttribute)
        if role == kAXSheetRole { sheets.append(e) }
        return role != "AXWebArea"
    }
    guard sheets.count == 1 else { exit(2) }
    var named = false, fields = [AXUIElement]()
    walk(sheets[0], depth: 0, max: 40) { e, _ in
        let role = str(e, kAXRoleAttribute)
        if role == kAXTextFieldRole { fields.append(e) }
        if [kAXSheetRole, kAXStaticTextRole].contains(role),
           str(e, kAXTitleAttribute) == rest.first || str(e, kAXValueAttribute) == rest.first { named = true }
        return role != "AXWebArea"
    }
    guard named, fields.count == 1, attr(fields[0], kAXValueAttribute) as? String == "" else { exit(2) }
    let field = actionable(fields[0])
    if str(field, kAXFocusedAttribute) != "1" {
        let f = frame(field)
        mouseClick(CGPoint(x: f.midX, y: f.midY))
    }
    if str(field, kAXFocusedAttribute) == "1" { print("focused") }
case "menu-value":
    guard let prefix = rest.last else { exit(64) }
    var menu = root
    for name in rest.dropLast() { menu = submenu(actionable(findOne([name], in: menu))) }
    print(menuValue(children(menu).map { str($0, kAXTitleAttribute) }, prefix: prefix))
case "press":
    let e = actionable(findOne(rest))
    acting {
        let r = AXUIElementPerformAction(e, kAXPressAction as CFString)
        print("press \(describe(e)) -> \(r.rawValue)")
    }
case "clickel":
    var words = rest
    let mods = option(&words, "mods").map { $0.split(separator: "+").map(String.init) } ?? []
    let buttons: [String: CGMouseButton] = ["left": .left, "right": .right, "middle": .center]
    let name = option(&words, "button") ?? "left"
    guard let button = buttons[name], mods.allSatisfy({ ["cmd", "shift", "opt", "ctrl"].contains($0) }) else {
        print("clickel <idOrText> [nth=<n>] [mods=cmd+shift+opt+ctrl] [button=left|right|middle]"); exit(64)
    }
    let e = uncovered(actionable(findOne(words)))
    let f = frame(e)
    acting {
        app.activate(); usleep(200_000)
        mouseClick(CGPoint(x: f.midX, y: f.midY), flags: modifierFlags(mods), button: button)
        print("clicked \(describe(e)) \(mods.joined(separator: "+")) \(name)")
    }
case "drag":
    // The end of a --by drag may be outside every window: dropping a tab there tears it off into a new window.
    let usage = "drag <idOrText> [nth=<n>] (--to <idOrText> [nth=<n>] | --by <dx> <dy>)"
    guard let sep = rest.firstIndex(where: { $0 == "--to" || $0 == "--by" }) else { print(usage); exit(64) }
    let e = uncovered(actionable(findOne(Array(rest[..<sep]))))
    let f = frame(e), from = CGPoint(x: f.midX, y: f.midY), tail = Array(rest[(sep + 1)...])
    let to: CGPoint
    if rest[sep] == "--by" {
        guard tail.count == 2, let dx = Double(tail[0]), let dy = Double(tail[1]) else { print(usage); exit(64) }
        to = CGPoint(x: from.x + dx, y: from.y + dy)
    } else {
        let t = frame(uncovered(actionable(findOne(tail))))
        to = CGPoint(x: t.midX, y: t.midY)
    }
    acting {
        app.activate(); usleep(200_000)
        mouseDrag(from: from, to: to)
        print("dragged \(describe(e)) to \(Int(to.x)),\(Int(to.y))")
    }
case "click":
    // click <x> <y> [cmd] [shift] [opt] [ctrl] [middle]
    guard rest.count >= 2, let x = Double(rest[0]), let y = Double(rest[1]) else {
        print("click x y [cmd|shift|opt|ctrl|middle]...: x and y are numbers"); exit(64)
    }
    let words = Array(rest.dropFirst(2))
    acting {
        app.activate(); usleep(200_000)
        mouseClick(CGPoint(x: x, y: y), flags: modifierFlags(words), button: words.contains("middle") ? .center : .left)
        print("clicked \(rest[0]),\(rest[1]) \(words.joined(separator: " "))")
    }
case "hover":
    // hover <idOrText>: moves the pointer to the element's center without clicking, for hover states.
    let e = uncovered(actionable(findOne(rest)))
    let f = frame(e)
    acting {
        app.activate(); usleep(200_000)
        mouseClick(CGPoint(x: f.midX, y: f.midY), hover: true)
        print("hovered \(describe(e))")
    }
case "replace-text":
    guard rest.count == 2 else { print("replace-text <id> <text>"); exit(64) }
    let editor = actionable(findOne([rest[0]]))
    guard str(editor, kAXRoleAttribute) == kAXTextAreaRole, str(editor, kAXFocusedAttribute) == "1" else {
        print("NOT FOCUSED: click the text area first")
        exit(2)
    }
    acting {
        guard AXUIElementSetAttributeValue(editor, kAXSelectedTextAttribute as CFString, rest[1] as CFString) == .success,
              str(editor, kAXValueAttribute) == rest[1] else {
            print("Could not replace the text area contents")
            exit(2)
        }
    }
case "type":
    let text = rest.joined(separator: " ")
    refuseUnfocusedTyping()
    let src = CGEventSource(stateID: .hidSystemState)
    acting { for ch in text.utf16 {
        checkScreen()
        var c = ch
        // No modifiers, explicitly: after `key cmd+t` the source's state still holds Cmd, and text typed with it is dropped.
        let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)
        down?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
        down?.flags = []; postKey(down)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
        up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
        up?.flags = []; postKey(up)
        usleep(15_000)
    }
    print("typed \(text.count) chars") }
case "key":
    // The harness's key("escape") maps names to codes; called directly, ax takes the code.
    guard let code = rest.first.flatMap({ CGKeyCode($0) }) else {
        print("key <code> [cmd|shift|opt|ctrl]...: <code> is a macOS virtual key code, e.g. 53 for Escape, 36 for Return"); exit(64)
    }
    var flags: CGEventFlags = []
    if rest.contains("cmd") { flags.insert(.maskCommand) }
    if rest.contains("shift") { flags.insert(.maskShift) }
    if rest.contains("opt") { flags.insert(.maskAlternate) }
    if rest.contains("ctrl") { flags.insert(.maskControl) }
    let src = CGEventSource(stateID: .hidSystemState)
    acting {
        let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true); down?.flags = flags; postKey(down)
        usleep(40_000)
        let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false); up?.flags = flags; postKey(up)
        print("key \(code) \(flags.rawValue)")
    }
case "front":
    // Whether the target app is frontmost: screenshots are only safe then.
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier ? "yes" : "no")
case "winrect":
    let visible = rest.first.map { visibleWindows(on: $0) }
    let recorded = rest.dropFirst().first
    let area = rest.first.flatMap { $0 == "main" ? nil : usableFrame(builtInID($0)) }
    var candidates = area == nil ? [frontWindow()].compactMap { $0 } : appWindows()
    if area != nil && recorded == "capture" {
        guard let main = attr(root, kAXMainWindowAttribute) else { print("NO MAIN WINDOW"); exit(2) }
        candidates = [main as! AXUIElement]
    }
    for window in candidates {
        if !rest.isEmpty && attr(window, kAXMinimizedAttribute) as? Bool != false { continue }
        let f = frame(window)
        let id = visible?.first(where: { $0.0 == f })?.1
        if visible != nil && id == nil { continue }
        let rect = "\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))"
        if recorded == nil || recorded == "capture" || rect == recorded {
            if let area { checkCapture(f, in: area) }
            if let id, recorded != nil { print(rect, id) } else { print(rect) }
            exit(0)
        }
    }
    print(visible == nil ? "NO WINDOW" : "NO VISIBLE WINDOW in the capture area on display \(rest[0])")
    exit(2)
case "setwin":
    let builtIn = rest.first == "built-in"
    let targetFrame: CGRect
    if builtIn {
        targetFrame = builtInFrame(usableFrame(builtInID(rest.dropFirst().first)))
    } else {
        let n = rest.compactMap { Double($0) }
        guard n.count == 4 else { print("setwin x y w h: bad args"); exit(2) }
        targetFrame = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }
    let windows = builtIn ? appWindows() : [frontWindow()].compactMap { $0 }
    guard !windows.isEmpty else { print("setwin: NO WINDOW"); exit(2) }
    for w in windows.prefix(builtIn ? windows.count : 1) {
        if builtIn {
            guard str(w, kAXSubroleAttribute) == kAXStandardWindowSubrole else { continue }
            let actual = frame(w)
            if actual.origin == targetFrame.origin && actual.width == targetFrame.width &&
                abs(actual.height - targetFrame.height) <= 1 { continue }
        }
        var p = targetFrame.origin, s = targetFrame.size
        let size = { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!) }
        _ = size()
        let moved = AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
        let sized = size()
        guard moved == .success, sized == .success else { print("setwin: AX refused (move \(moved.rawValue), size \(sized.rawValue))"); exit(2) }
    }
case "frame":
    for w in (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { print(describe(w)) }
default:
    print("unknown \(cmd)"); exit(64)
}
