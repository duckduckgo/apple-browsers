//
//  PageContextMultipleContextsTests.swift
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

// MARK: - NavigationContextAction Tests

struct NavigationContextActionTests {

    /// Helper that mirrors the logic in PageContextTabExtension.navigationAction
    private func navigationAction(autoCollectEnabled: Bool) -> String {
        autoCollectEnabled ? "collectNewContext" : "sendNavigationSignal"
    }

    @available(iOS 16, macOS 13, *)
    @Test("Auto-send ON collects the new page's context on navigation", .timeLimit(.minutes(1)))
    func autoSendOnCollectsNewContext() {
        #expect(navigationAction(autoCollectEnabled: true) == "collectNewContext")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Auto-send OFF drops the attachment on navigation", .timeLimit(.minutes(1)))
    func autoSendOffSendsNavigationSignal() {
        #expect(navigationAction(autoCollectEnabled: false) == "sendNavigationSignal")
    }
}

// MARK: - isContextCollectionEnabled Logic Tests

/// Exercises `PageContextTabExtension`'s real decision functions (not a mirror).
struct ContextCollectionEnabledTests {

    private typealias Extension = PageContextTabExtension

    private func isContextCollectionEnabled(
        shouldForceContextCollection: Bool = false,
        isAutoPageContextSuppressed: Bool = false,
        shouldAutomaticallySendPageContext: Bool
    ) -> Bool {
        Extension.isContextCollectionEnabled(shouldForceContextCollection: shouldForceContextCollection,
                                             isAutoPageContextSuppressed: isAutoPageContextSuppressed,
                                             shouldAutomaticallySendPageContext: shouldAutomaticallySendPageContext)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Force collection overrides everything", .timeLimit(.minutes(1)))
    func forceCollectionOverrides() {
        #expect(isContextCollectionEnabled(shouldForceContextCollection: true, isAutoPageContextSuppressed: true, shouldAutomaticallySendPageContext: false) == true)
        #expect(isContextCollectionEnabled(shouldForceContextCollection: true, shouldAutomaticallySendPageContext: false) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Suppression beats the auto-send setting", .timeLimit(.minutes(1)))
    func suppressionBeatsAutoSend() {
        #expect(isContextCollectionEnabled(isAutoPageContextSuppressed: true, shouldAutomaticallySendPageContext: true) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Auto-send setting is respected when no overrides", .timeLimit(.minutes(1)))
    func autoSendRespected() {
        #expect(isContextCollectionEnabled(shouldAutomaticallySendPageContext: true) == true)
        #expect(isContextCollectionEnabled(shouldAutomaticallySendPageContext: false) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attaching a selection that opens the sidebar suppresses auto page-context", .timeLimit(.minutes(1)))
    func selectionAttachThatOpensSidebarSuppressesPageContext() {
        let suppressed = Extension.shouldSuppressAutoPageContextOnSelectionAttach(isSidebarVisible: false)
        #expect(suppressed == true)
        // The whole point of the fix: auto-attach ON must not also attach the page.
        #expect(isContextCollectionEnabled(isAutoPageContextSuppressed: suppressed, shouldAutomaticallySendPageContext: true) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attaching a selection with the sidebar already open leaves page context alone", .timeLimit(.minutes(1)))
    func selectionAttachWithOpenSidebarKeepsPageContext() {
        let suppressed = Extension.shouldSuppressAutoPageContextOnSelectionAttach(isSidebarVisible: true)
        #expect(suppressed == false)
        #expect(isContextCollectionEnabled(isAutoPageContextSuppressed: suppressed, shouldAutomaticallySendPageContext: true) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Ask About Page still forces collection after a selection attach", .timeLimit(.minutes(1)))
    func askAboutPageOverridesSelectionSuppression() {
        let suppressed = Extension.shouldSuppressAutoPageContextOnSelectionAttach(isSidebarVisible: false)
        #expect(isContextCollectionEnabled(shouldForceContextCollection: true, isAutoPageContextSuppressed: suppressed, shouldAutomaticallySendPageContext: false) == true)
    }
}

// MARK: - Auto-attach suppression Tests

/// The sidebar's page-context rules under `aiChatPageContextAutoAttach`, plus the per-page behavior
/// kept when the flag is off.
struct AutoPageContextSuppressionTests {

    @available(iOS 16, macOS 13, *)
    @Test("Nothing is suppressed at first, so opening the sidebar attaches the page", .timeLimit(.minutes(1)))
    func startsUnsuppressed() {
        var suppression = AutoPageContextSuppression()
        suppression.sidebarOpened()
        #expect(suppression.suppressesAutoAttach == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A remove stays in effect as the user keeps navigating", .timeLimit(.minutes(1)))
    func removeLastsAcrossNavigation() {
        var suppression = AutoPageContextSuppression()
        suppression.userRemovedContext(keepAcrossNavigation: true)
        suppression.navigatedToNewURL()
        suppression.navigatedToNewURL()
        #expect(suppression.suppressesAutoAttach == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attaching again resumes automatic updates on later navigations", .timeLimit(.minutes(1)))
    func attachResumesAutoUpdates() {
        var suppression = AutoPageContextSuppression()
        suppression.userRemovedContext(keepAcrossNavigation: true)
        suppression.userAttachedContext()
        #expect(suppression.suppressesAutoAttach == false)
        suppression.navigatedToNewURL()
        #expect(suppression.suppressesAutoAttach == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Reopening the sidebar after a remove attaches the page again", .timeLimit(.minutes(1)))
    func reopeningSidebarClearsRemove() {
        var suppression = AutoPageContextSuppression()
        suppression.userRemovedContext(keepAcrossNavigation: true)
        suppression.sidebarOpened()
        #expect(suppression.suppressesAutoAttach == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off a remove lasts only until the next navigation", .timeLimit(.minutes(1)))
    func removeWithoutFlagIsPerPage() {
        var suppression = AutoPageContextSuppression()
        suppression.userRemovedContext(keepAcrossNavigation: false)
        #expect(suppression.suppressesAutoAttach == true)
        suppression.navigatedToNewURL()
        #expect(suppression.suppressesAutoAttach == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A selection action that opens the sidebar holds back only the current page", .timeLimit(.minutes(1)))
    func selectionActionIsPerPage() {
        var suppression = AutoPageContextSuppression()
        suppression.selectionActionOpenedSidebar()
        suppression.sidebarOpened()
        #expect(suppression.suppressesAutoAttach == true)
        suppression.navigatedToNewURL()
        #expect(suppression.suppressesAutoAttach == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attaching by hand also lifts a selection action's suppression", .timeLimit(.minutes(1)))
    func attachClearsSelectionSuppression() {
        var suppression = AutoPageContextSuppression()
        suppression.selectionActionOpenedSidebar()
        suppression.userAttachedContext()
        #expect(suppression.suppressesAutoAttach == false)
    }
}

// MARK: - Collect only while the chat is open Tests

struct CollectWhileChatOpenTests {

    private typealias Extension = PageContextTabExtension

    @available(iOS 16, macOS 13, *)
    @Test("Automatic collects skip tabs without an open chat", .timeLimit(.minutes(1)))
    func automaticCollectSkipsClosedChat() {
        for trigger in [PageContextExtractionTrigger.navigation, .auto, .tabContent] {
            #expect(Extension.shouldCollect(trigger: trigger, isChatOpen: false, collectsOnlyWhileChatOpen: true) == false)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A user request collects even before the chat is open", .timeLimit(.minutes(1)))
    func userRequestAlwaysCollects() {
        #expect(Extension.shouldCollect(trigger: .userRequest, isChatOpen: false, collectsOnlyWhileChatOpen: true) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Automatic collects run while the chat is open", .timeLimit(.minutes(1)))
    func automaticCollectRunsWithOpenChat() {
        #expect(Extension.shouldCollect(trigger: .navigation, isChatOpen: true, collectsOnlyWhileChatOpen: true) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off a closed chat still collects, as before", .timeLimit(.minutes(1)))
    func flagOffCollectsWithClosedChat() {
        #expect(Extension.shouldCollect(trigger: .navigation, isChatOpen: false, collectsOnlyWhileChatOpen: false) == true)
    }
}

// MARK: - hasContextBeenConsumedByChat Reset Tests

struct ConsumedFlagResetTests {

    /// Mirrors the reset logic in PageContextTabExtension.handle()
    private func shouldResetConsumedFlag(pageContext: AIChatPageContextData?) -> Bool {
        pageContext != nil && pageContext?.attachable != false
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attachable context resets consumed flag", .timeLimit(.minutes(1)))
    func attachableContextResets() {
        let context = AIChatPageContextData(title: "Test", favicon: [], url: "https://example.com", content: "content", truncated: false, fullContentLength: 100)
        #expect(shouldResetConsumedFlag(pageContext: context) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Non-attachable context does not reset consumed flag", .timeLimit(.minutes(1)))
    func nonAttachableDoesNotReset() {
        let context = AIChatPageContextData(title: "NTP", favicon: [], url: "", content: "", truncated: false, fullContentLength: 0, attachable: false)
        #expect(shouldResetConsumedFlag(pageContext: context) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Nil context does not reset consumed flag", .timeLimit(.minutes(1)))
    func nilDoesNotReset() {
        #expect(shouldResetConsumedFlag(pageContext: nil) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Context with attachable=true resets consumed flag", .timeLimit(.minutes(1)))
    func explicitlyAttachableResets() {
        let context = AIChatPageContextData(title: "Test", favicon: [], url: "https://example.com", content: "content", truncated: false, fullContentLength: 100, attachable: true)
        #expect(shouldResetConsumedFlag(pageContext: context) == true)
    }
}

// MARK: - Selection Context ("Attach to Duck.ai") Tests

struct SelectionContextTests {

    /// Mirrors `AIChatSelectionContextAttacher.Constants.maxSelectionContextLength`.
    private static let maxSelectionContextLength = 9500

    /// Mirrors `AIChatSelectionContextAttacher` payload construction.
    private func buildSelectionItem(text: String, url: String) -> AIChatSelectionContextData {
        let truncated = text.count > Self.maxSelectionContextLength
        let content = truncated ? String(text.prefix(Self.maxSelectionContextLength)) : text
        return AIChatSelectionContextData(
            id: UUID().uuidString,
            title: "Text selection",
            url: url,
            content: content,
            truncated: truncated,
            fullContentLength: text.count,
            wordCount: text.split(whereSeparator: \.isWhitespace).count
        )
    }

    @available(iOS 16, macOS 13, *)
    @Test("Short selection carries the generic title and is not truncated", .timeLimit(.minutes(1)))
    func shortSelectionIsTaggedAndNotTruncated() {
        let item = buildSelectionItem(text: "hello world", url: "https://example.com")
        #expect(item.content == "hello world")
        #expect(item.title == "Text selection")
        #expect(item.url == "https://example.com")
        #expect(item.truncated == false)
        #expect(item.fullContentLength == 11)
        #expect(item.wordCount == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Word count covers the full selection even when truncated", .timeLimit(.minutes(1)))
    func wordCountReflectsFullSelection() {
        // 6000 two-char words separated by spaces → 11999 chars, truncated at 9500, but wordCount is the full 6000.
        let longText = Array(repeating: "ab", count: 6000).joined(separator: " ")
        let item = buildSelectionItem(text: longText, url: "https://example.com")
        #expect(item.truncated == true)
        #expect(item.wordCount == 6000)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Long selection is truncated to the max length and reports the original length", .timeLimit(.minutes(1)))
    func longSelectionIsTruncated() {
        let longText = String(repeating: "x", count: Self.maxSelectionContextLength + 500)
        let item = buildSelectionItem(text: longText, url: "https://example.com")
        #expect(item.content.count == Self.maxSelectionContextLength)
        #expect(item.truncated == true)
        #expect(item.fullContentLength == longText.count)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each attached selection gets a unique id", .timeLimit(.minutes(1)))
    func eachSelectionHasUniqueID() {
        let first = buildSelectionItem(text: "a", url: "https://example.com")
        let second = buildSelectionItem(text: "a", url: "https://example.com")
        #expect(first.id != second.id)
    }
}

// MARK: - Per-navigation extraction pixel dedup Tests

struct PerNavigationExtractionPixelDedupTests {

    /// Mirrors the per-navigation dedup in PageContextTabExtension.fireExtractionPixel: automatic
    /// page-load collects (.navigation / .tabContent) report once per navigation and re-arm on
    /// navigation to a new URL; user/setting collects (.userRequest / .auto) always report.
    private final class Dedup {
        private var didReportForCurrentNavigation = false

        func resetForNavigation() { didReportForCurrentNavigation = false }

        func shouldReport(_ trigger: PageContextExtractionTrigger) -> Bool {
            guard trigger == .navigation || trigger == .tabContent else { return true }
            if didReportForCurrentNavigation { return false }
            didReportForCurrentNavigation = true
            return true
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("First automatic collect reports; the navigation's later automatic collects are suppressed", .timeLimit(.minutes(1)))
    func firstAutomaticReportsRestSuppressed() {
        let dedup = Dedup()
        #expect(dedup.shouldReport(.navigation) == true)   // didCommit re-collect
        #expect(dedup.shouldReport(.navigation) == false)  // didFinish re-collect
        #expect(dedup.shouldReport(.tabContent) == false)  // signals-only harvest
    }

    @available(iOS 16, macOS 13, *)
    @Test("navigation and tabContent share the single per-navigation slot", .timeLimit(.minutes(1)))
    func navigationAndTabContentShareSlot() {
        let dedup = Dedup()
        #expect(dedup.shouldReport(.tabContent) == true)
        #expect(dedup.shouldReport(.navigation) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Navigation to a new URL re-arms automatic reporting", .timeLimit(.minutes(1)))
    func navigationResetReArms() {
        let dedup = Dedup()
        #expect(dedup.shouldReport(.navigation) == true)
        #expect(dedup.shouldReport(.navigation) == false)
        dedup.resetForNavigation()
        #expect(dedup.shouldReport(.navigation) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("User- and setting-initiated collects always report and never consume the slot", .timeLimit(.minutes(1)))
    func userAndSettingAlwaysReport() {
        let dedup = Dedup()
        #expect(dedup.shouldReport(.userRequest) == true)
        #expect(dedup.shouldReport(.auto) == true)
        #expect(dedup.shouldReport(.userRequest) == true)
        // Slot untouched by user/setting collects, so the first automatic collect still reports.
        #expect(dedup.shouldReport(.navigation) == true)
    }
}

// MARK: - Sidebar-open extraction measurement Tests

struct SidebarOpenExtractionMeasurementTests {

    private enum Outcome: Equatable {
        case none
        case prevented(String)
        case collect
    }

    private func sidebarOpenOutcome(isURL: Bool,
                                    preventedReason: String?,
                                    isContextCollectionEnabled: Bool) -> Outcome {
        guard isURL else { return .prevented("internalPage") }
        if let preventedReason { return .prevented(preventedReason) }
        if isContextCollectionEnabled { return .collect }
        return .none
    }

    @available(iOS 16, macOS 13, *)
    @Test("Native special page (non-URL content) reports prevented(internalPage)", .timeLimit(.minutes(1)))
    func nativePageReportsInternalPagePrevented() {
        #expect(sidebarOpenOutcome(isURL: false, preventedReason: nil, isContextCollectionEnabled: true) == .prevented("internalPage"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Non-attachable URL reports prevented with the blocklist category, no interaction needed", .timeLimit(.minutes(1)))
    func nonAttachableURLReportsPrevented() {
        #expect(sidebarOpenOutcome(isURL: true, preventedReason: "pdf", isContextCollectionEnabled: false) == .prevented("pdf"))
        #expect(sidebarOpenOutcome(isURL: true, preventedReason: "image", isContextCollectionEnabled: true) == .prevented("image"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attachable URL with auto-collect ON re-collects so success/failure fire live", .timeLimit(.minutes(1)))
    func attachableAutoOnReCollects() {
        #expect(sidebarOpenOutcome(isURL: true, preventedReason: nil, isContextCollectionEnabled: true) == .collect)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attachable URL with auto-collect OFF reports nothing on open (awaits user tap / signals-only)", .timeLimit(.minutes(1)))
    func attachableAutoOffReportsNone() {
        #expect(sidebarOpenOutcome(isURL: true, preventedReason: nil, isContextCollectionEnabled: false) == .none)
    }

    private func deliversPreventedContextOnSidebarOpen(isURL: Bool, preventedReason: String?) -> Bool {
        guard isURL else { return false }
        return preventedReason != nil
    }

    @available(iOS 16, macOS 13, *)
    @Test("Non-attachable URL pushes an attachable:false context on sidebar open so the FE hides Ask-About-Page", .timeLimit(.minutes(1)))
    func nonAttachableURLDeliversPreventedContext() {
        #expect(deliversPreventedContextOnSidebarOpen(isURL: true, preventedReason: "pdf") == true)
        #expect(deliversPreventedContextOnSidebarOpen(isURL: true, preventedReason: "image") == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attachable URL does not push a prevented context on sidebar open", .timeLimit(.minutes(1)))
    func attachableURLDoesNotDeliverPreventedContext() {
        #expect(deliversPreventedContextOnSidebarOpen(isURL: true, preventedReason: nil) == false)
    }

    private final class Guard {
        private var didReportExtraction = false
        private var didReportSidebarOpen = false

        func resetForNavigation() {
            didReportExtraction = false
            didReportSidebarOpen = false
        }

        func markCollectionReported() { didReportExtraction = true }

        func shouldMeasureOnSidebarOpen(isVisible: Bool, measurementEnabled: Bool) -> Bool {
            guard isVisible, measurementEnabled, !didReportExtraction, !didReportSidebarOpen else { return false }
            didReportSidebarOpen = true
            return true
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("First sidebar open measures; re-opening on the same page (kept session) does not", .timeLimit(.minutes(1)))
    func firstOpenMeasuresReopenDoesNot() {
        let guardState = Guard()
        #expect(guardState.shouldMeasureOnSidebarOpen(isVisible: true, measurementEnabled: true) == true)
        #expect(guardState.shouldMeasureOnSidebarOpen(isVisible: true, measurementEnabled: true) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A collection that already reported this navigation suppresses the sidebar-open measurement", .timeLimit(.minutes(1)))
    func collectionReportSuppressesMeasurement() {
        let guardState = Guard()
        guardState.markCollectionReported()
        #expect(guardState.shouldMeasureOnSidebarOpen(isVisible: true, measurementEnabled: true) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Navigation to a new URL re-arms the sidebar-open measurement", .timeLimit(.minutes(1)))
    func navigationReArmsMeasurement() {
        let guardState = Guard()
        #expect(guardState.shouldMeasureOnSidebarOpen(isVisible: true, measurementEnabled: true) == true)
        guardState.resetForNavigation()
        #expect(guardState.shouldMeasureOnSidebarOpen(isVisible: true, measurementEnabled: true) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A hidden sidebar or absent blocklist config never measures and never consumes the slot", .timeLimit(.minutes(1)))
    func hiddenOrDisabledDoesNotConsumeSlot() {
        let guardState = Guard()
        #expect(guardState.shouldMeasureOnSidebarOpen(isVisible: false, measurementEnabled: true) == false)
        #expect(guardState.shouldMeasureOnSidebarOpen(isVisible: true, measurementEnabled: false) == false)
        #expect(guardState.shouldMeasureOnSidebarOpen(isVisible: true, measurementEnabled: true) == true)
    }
}

// MARK: - Collection-result extraction measurement Tests

struct CollectionResultExtractionMeasurementTests {

    private func firesExtractionOutcome(isContextCollectionEnabled: Bool, pendingSignalsOnly: Bool) -> Bool {
        if isContextCollectionEnabled { return true }
        if pendingSignalsOnly { return false }
        return false
    }

    @available(iOS 16, macOS 13, *)
    @Test("Full collection (auto-attach on / user-forced) reports its extraction outcome", .timeLimit(.minutes(1)))
    func fullCollectionReports() {
        #expect(firesExtractionOutcome(isContextCollectionEnabled: true, pendingSignalsOnly: false) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Signals-only harvest does not report success/failed", .timeLimit(.minutes(1)))
    func signalsOnlyDoesNotReport() {
        #expect(firesExtractionOutcome(isContextCollectionEnabled: false, pendingSignalsOnly: true) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Unsolicited collection result reports nothing", .timeLimit(.minutes(1)))
    func unsolicitedReportsNothing() {
        #expect(firesExtractionOutcome(isContextCollectionEnabled: false, pendingSignalsOnly: false) == false)
    }
}

// MARK: - Empty-content pixel suppression Tests

struct EmptyContentPixelSuppressionTests {

    /// Mirrors the guard in `fireExtractionPixel`: an empty-content failure from an automatic collect
    /// (premature / mid-redirect snapshot) is not reported; a user-requested one still is.
    private func reportsEmptyContentFailure(trigger: String) -> Bool {
        trigger == "userRequest"
    }

    @available(iOS 16, macOS 13, *)
    @Test("Empty-content failure from a navigation collect is not reported (premature / redirect noise)", .timeLimit(.minutes(1)))
    func navigationEmptyContentSuppressed() {
        #expect(reportsEmptyContentFailure(trigger: "navigation") == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Empty-content failure from a tabContent (signals-only) collect is not reported", .timeLimit(.minutes(1)))
    func tabContentEmptyContentSuppressed() {
        #expect(reportsEmptyContentFailure(trigger: "tabContent") == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Empty-content failure from an auto (sidebar-open / setting) collect is not reported", .timeLimit(.minutes(1)))
    func autoEmptyContentSuppressed() {
        #expect(reportsEmptyContentFailure(trigger: "auto") == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Empty-content failure from a user-requested collect is still reported", .timeLimit(.minutes(1)))
    func userRequestEmptyContentReported() {
        #expect(reportsEmptyContentFailure(trigger: "userRequest") == true)
    }
}

// MARK: - Non-attachable page context normalization Tests

struct NonAttachableNormalizationTests {

    private func effectiveAttachable(pageIsNonAttachable: Bool, contextAttachable: Bool?) -> Bool? {
        guard pageIsNonAttachable, contextAttachable != false else { return contextAttachable }
        return false
    }

    @available(iOS 16, macOS 13, *)
    @Test("Raw collected context (attachable nil) on a non-attachable page is forced to false", .timeLimit(.minutes(1)))
    func rawContextForcedFalse() {
        #expect(effectiveAttachable(pageIsNonAttachable: true, contextAttachable: nil) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("attachable:true on a non-attachable page is forced to false", .timeLimit(.minutes(1)))
    func trueForcedFalseOnNonAttachable() {
        #expect(effectiveAttachable(pageIsNonAttachable: true, contextAttachable: true) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Already-false context on a non-attachable page stays false", .timeLimit(.minutes(1)))
    func falseStaysFalse() {
        #expect(effectiveAttachable(pageIsNonAttachable: true, contextAttachable: false) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Attachable page leaves attachable untouched (nil stays nil = attachable, true stays true)", .timeLimit(.minutes(1)))
    func attachablePageUntouched() {
        #expect(effectiveAttachable(pageIsNonAttachable: false, contextAttachable: nil) == nil)
        #expect(effectiveAttachable(pageIsNonAttachable: false, contextAttachable: true) == true)
    }
}

// MARK: - Main-frame MIME cache (back/forward attachability) Tests

struct MainFrameMIMECacheTests {

    private let pdfURL = URL(string: "https://arxiv.org/pdf/2602.11988")!
    private let htmlURL = URL(string: "https://en.wikipedia.org/wiki/Potato")!

    @available(iOS 16, macOS 13, *)
    @Test("MIME for a URL survives navigating away and back (unlike a last-response slot)", .timeLimit(.minutes(1)))
    func mimeSurvivesBackForward() {
        var cache = MainFrameMIMECache()
        cache.record("application/pdf", for: pdfURL)
        cache.record("text/html", for: htmlURL)
        #expect(cache[pdfURL] == "application/pdf")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Empty or nil MIME is not recorded", .timeLimit(.minutes(1)))
    func emptyMIMENotRecorded() {
        var cache = MainFrameMIMECache()
        cache.record(nil, for: htmlURL)
        cache.record("", for: htmlURL)
        #expect(cache[htmlURL] == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Cache is bounded FIFO — the oldest URL is evicted past the cap", .timeLimit(.minutes(1)))
    func boundedFIFO() {
        let urls = (1...3).map { URL(string: "https://example.com/\($0)")! }
        var cache = MainFrameMIMECache(capacity: 2)
        cache.record("a/a", for: urls[0])
        cache.record("b/b", for: urls[1])
        cache.record("c/c", for: urls[2])
        #expect(cache[urls[0]] == nil)
        #expect(cache[urls[1]] == "b/b")
        #expect(cache[urls[2]] == "c/c")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Re-recording a cached URL updates the MIME without double-counting against the cap", .timeLimit(.minutes(1)))
    func reRecordUpdatesInPlace() {
        let urls = (1...2).map { URL(string: "https://example.com/\($0)")! }
        var cache = MainFrameMIMECache(capacity: 2)
        cache.record("a/a", for: urls[0])
        cache.record("b/b", for: urls[1])
        cache.record("a/b", for: urls[0])
        #expect(cache[urls[0]] == "a/b")
        #expect(cache[urls[1]] == "b/b")
    }
}

// MARK: - Settled-navigation re-collect Tests

struct SettledNavigationReCollectTests {

    /// Mirrors `PageContextTabExtension.reCollectForSettledNavigation` + the committed-didFail hook:
    /// committed failures (back/forward -999 restores) re-collect like didFinish, only on a URL match.
    private func shouldReCollect(event: String, isCommitted: Bool, contentURL: String?, navigationURL: String) -> Bool {
        if event == "didFail" && !isCommitted { return false }
        guard let contentURL else { return false }
        return contentURL == navigationURL
    }

    @available(iOS 16, macOS 13, *)
    @Test("didFinish with settled content re-collects", .timeLimit(.minutes(1)))
    func didFinishSettledReCollects() {
        #expect(shouldReCollect(event: "didFinish", isCommitted: true, contentURL: "https://a.com", navigationURL: "https://a.com") == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Committed didFail (back/forward cache restore, -999) re-collects like didFinish", .timeLimit(.minutes(1)))
    func committedDidFailReCollects() {
        #expect(shouldReCollect(event: "didFail", isCommitted: true, contentURL: "https://a.com", navigationURL: "https://a.com") == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Uncommitted didFail (real load failure, nothing displayed) does not re-collect", .timeLimit(.minutes(1)))
    func uncommittedDidFailSkips() {
        #expect(shouldReCollect(event: "didFail", isCommitted: false, contentURL: "https://a.com", navigationURL: "https://a.com") == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Stale debounced content (previous page's URL) skips the re-collect", .timeLimit(.minutes(1)))
    func staleContentSkips() {
        #expect(shouldReCollect(event: "didFinish", isCommitted: true, contentURL: "https://old.com", navigationURL: "https://new.com") == false)
        #expect(shouldReCollect(event: "didFail", isCommitted: true, contentURL: "https://old.com", navigationURL: "https://new.com") == false)
    }

    /// Mirrors the document-match guard in `collectPageContextIfNeeded`: automatic collects only run
    /// when the webview is displaying the page being gated on; user collects always proceed.
    private func shouldRunAutomaticCollect(trigger: String, webViewURL: String?, contentURL: String) -> Bool {
        guard trigger == "navigation" || trigger == "tabContent" else { return true }
        guard let webViewURL else { return true }
        return webViewURL == contentURL
    }

    @available(iOS 16, macOS 13, *)
    @Test("Automatic collect is skipped while the webview still displays the previous document", .timeLimit(.minutes(1)))
    func automaticCollectSkippedOnDocumentMismatch() {
        #expect(shouldRunAutomaticCollect(trigger: "navigation", webViewURL: "https://old.com", contentURL: "https://new.com") == false)
        #expect(shouldRunAutomaticCollect(trigger: "tabContent", webViewURL: "https://old.com", contentURL: "https://new.com") == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Automatic collect proceeds when webview and content agree", .timeLimit(.minutes(1)))
    func automaticCollectProceedsOnMatch() {
        #expect(shouldRunAutomaticCollect(trigger: "navigation", webViewURL: "https://a.com", contentURL: "https://a.com") == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("User-initiated collect proceeds regardless of document mismatch", .timeLimit(.minutes(1)))
    func userCollectAlwaysProceeds() {
        #expect(shouldRunAutomaticCollect(trigger: "userRequest", webViewURL: "https://old.com", contentURL: "https://new.com") == true)
    }

    /// Mirrors `runPendingSettledNavigationReCollectIfNeeded`: a settled navigation whose URL the
    /// debounced content hasn't caught up to is latched, then re-collected once content matches —
    /// unless a collect is already in flight (the multi-contexts path already covered it).
    private func runsDeferredReCollect(latchedURL: String?, settledContentURL: String, hasPendingCollections: Bool) -> Bool {
        guard let latchedURL, latchedURL == settledContentURL else { return false }
        return !hasPendingCollections
    }

    @available(iOS 16, macOS 13, *)
    @Test("Deferred settled navigation re-collects once content catches up", .timeLimit(.minutes(1)))
    func deferredReCollectFiresWhenContentSettles() {
        #expect(runsDeferredReCollect(latchedURL: "https://a.com", settledContentURL: "https://a.com", hasPendingCollections: false) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Deferred re-collect is skipped when a collect is already in flight (multi-contexts path covered it)", .timeLimit(.minutes(1)))
    func deferredReCollectSkippedWhenCollectInFlight() {
        #expect(runsDeferredReCollect(latchedURL: "https://a.com", settledContentURL: "https://a.com", hasPendingCollections: true) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Deferred re-collect for a superseded navigation (content settled on another URL) does not fire", .timeLimit(.minutes(1)))
    func deferredReCollectSkippedWhenSuperseded() {
        #expect(runsDeferredReCollect(latchedURL: "https://a.com", settledContentURL: "https://b.com", hasPendingCollections: false) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("No latched navigation means no deferred re-collect", .timeLimit(.minutes(1)))
    func noLatchNoDeferredReCollect() {
        #expect(runsDeferredReCollect(latchedURL: nil, settledContentURL: "https://a.com", hasPendingCollections: false) == false)
    }
}

// MARK: - Collection result delivery

/// `PageContextTabExtension.shouldDeliverCollectionResult`: which collection results reach
/// `handle()`. A forced (user-requested) collect must resolve even when empty — the FE awaits
/// the `getAIChatPageContext` response — but must never replace attached content.
struct PageContextCollectionResultDeliveryTests {

    private func context(content: String) -> AIChatPageContextData {
        AIChatPageContextData(title: "Title", favicon: [], url: "https://example.com", content: content, truncated: false, fullContentLength: content.count)
    }

    private var document: AIChatPageContextData {
        AIChatPageContextData.document(title: "Spec", url: "https://example.com/spec.pdf", mimeType: AIChatPageContextData.pdfMIMEType, data: "JVBERi0=")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A result with content is always delivered", .timeLimit(.minutes(1)))
    func resultWithContentIsDelivered() {
        #expect(PageContextTabExtension.shouldDeliverCollectionResult(context(content: "body"), wasForced: false, cached: nil))
        #expect(PageContextTabExtension.shouldDeliverCollectionResult(context(content: "body"), wasForced: true, cached: context(content: "old")))
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unsolicited empty or nil result is dropped", .timeLimit(.minutes(1)))
    func unforcedEmptyResultIsDropped() {
        #expect(!PageContextTabExtension.shouldDeliverCollectionResult(context(content: ""), wasForced: false, cached: nil))
        #expect(!PageContextTabExtension.shouldDeliverCollectionResult(nil, wasForced: false, cached: nil))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A forced empty result is delivered when nothing with content is attached, so the awaiting FE request resolves", .timeLimit(.minutes(1)))
    func forcedEmptyResultIsDeliveredWhenNothingAttached() {
        #expect(PageContextTabExtension.shouldDeliverCollectionResult(context(content: ""), wasForced: true, cached: nil))
        #expect(PageContextTabExtension.shouldDeliverCollectionResult(nil, wasForced: true, cached: nil))
        #expect(PageContextTabExtension.shouldDeliverCollectionResult(nil, wasForced: true, cached: context(content: "")))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A forced empty result never replaces attached content", .timeLimit(.minutes(1)))
    func forcedEmptyResultKeepsAttachedContent() {
        #expect(!PageContextTabExtension.shouldDeliverCollectionResult(context(content: ""), wasForced: true, cached: context(content: "attached")))
        #expect(!PageContextTabExtension.shouldDeliverCollectionResult(nil, wasForced: true, cached: context(content: "attached")))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed automatic collect doesn't answer the read the user is waiting on, the user's own collect does", .timeLimit(.minutes(1)))
    func failedAutomaticCollectDuringUserRead() {
        for trigger in [PageContextExtractionTrigger.auto, .navigation, .tabContent] {
            #expect(PageContextTabExtension.isFailedAutomaticCollect(nil, wasForced: true, trigger: trigger))
            #expect(PageContextTabExtension.isFailedAutomaticCollect(context(content: ""), wasForced: true, trigger: trigger))
            #expect(!PageContextTabExtension.isFailedAutomaticCollect(context(content: "body"), wasForced: true, trigger: trigger))
            #expect(!PageContextTabExtension.isFailedAutomaticCollect(nil, wasForced: false, trigger: trigger))
        }
        #expect(!PageContextTabExtension.isFailedAutomaticCollect(nil, wasForced: true, trigger: .userRequest))
        #expect(!PageContextTabExtension.isFailedAutomaticCollect(nil, wasForced: true, trigger: nil))
    }

    @available(iOS 16, macOS 13, *)
    @Test("An automatic document collect is skipped while the webview still displays the previous document", .timeLimit(.minutes(1)))
    func documentCollectSkippedOnDocumentMismatch() {
        let old = URL(string: "https://old.com/a.pdf")!
        let new = URL(string: "https://new.com/b.pdf")!
        #expect(PageContextTabExtension.shouldRunDocumentCollect(trigger: .navigation, webViewURL: old, contentURL: new) == false)
        #expect(PageContextTabExtension.shouldRunDocumentCollect(trigger: .tabContent, webViewURL: old, contentURL: new) == false)
        #expect(PageContextTabExtension.shouldRunDocumentCollect(trigger: .navigation, webViewURL: new, contentURL: new) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A user-initiated document collect proceeds regardless of document mismatch", .timeLimit(.minutes(1)))
    func userDocumentCollectAlwaysProceeds() {
        let old = URL(string: "https://old.com/a.pdf")!
        let new = URL(string: "https://new.com/b.pdf")!
        #expect(PageContextTabExtension.shouldRunDocumentCollect(trigger: .userRequest, webViewURL: old, contentURL: new) == true)
        #expect(PageContextTabExtension.shouldRunDocumentCollect(trigger: .auto, webViewURL: old, contentURL: new) == true)
        #expect(PageContextTabExtension.shouldRunDocumentCollect(trigger: .navigation, webViewURL: nil, contentURL: new) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning auto-attach on collects afresh when the cache holds only metadata", .timeLimit(.minutes(1)))
    func metadataOnlyCacheIsNotReused() {
        let metadataOnly = AIChatPageContextData.document(title: "Spec", url: "https://example.com/spec.pdf", mimeType: AIChatPageContextData.pdfMIMEType, data: nil, attachable: true, attached: false)
        #expect(PageContextTabExtension.shouldReuseCachedContext(metadataOnly) == false)
        #expect(PageContextTabExtension.shouldReuseCachedContext(document) == true)
        #expect(PageContextTabExtension.shouldReuseCachedContext(context(content: "body")) == true)
        #expect(PageContextTabExtension.shouldReuseCachedContext(context(content: "")) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A document result counts as an attached page even though its content is empty", .timeLimit(.minutes(1)))
    func documentResultIsDelivered() {
        #expect(PageContextTabExtension.shouldDeliverCollectionResult(document, wasForced: false, cached: nil))
        #expect(!PageContextTabExtension.shouldDeliverCollectionResult(context(content: ""), wasForced: true, cached: document),
                "An empty markdown result must not replace an attached document")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A collect the user asked for fails when it comes back without a page to attach", .timeLimit(.minutes(1)))
    func failedCollectionIsOnlyAForcedEmptyResult() {
        #expect(PageContextTabExtension.isFailedCollection(nil, wasForced: true))
        #expect(PageContextTabExtension.isFailedCollection(context(content: ""), wasForced: true))
        #expect(!PageContextTabExtension.isFailedCollection(context(content: "body"), wasForced: true))
        #expect(!PageContextTabExtension.isFailedCollection(document, wasForced: true))
        #expect(!PageContextTabExtension.isFailedCollection(nil, wasForced: false), "An unforced result has nobody waiting on it")
        let nonAttachable = AIChatPageContextData(title: "NTP", favicon: [], url: "", content: "", truncated: false, fullContentLength: 0, attachable: false)
        #expect(!PageContextTabExtension.isFailedCollection(nonAttachable, wasForced: true), "A non-attachable page says what the page is")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A read the user asked for that never ran tells Duck.ai it failed, unless a page is already attached", .timeLimit(.minutes(1)))
    func userIsToldWhenTheirReadNeverRan() {
        let metadataOnly = AIChatPageContextData.document(title: "Spec", url: "https://example.com/spec.pdf", mimeType: AIChatPageContextData.pdfMIMEType, data: nil, attachable: true, attached: false)
        #expect(PageContextTabExtension.shouldReportFailedRead(wasForced: true, isLinkedPageInSlot: false, cached: nil))
        #expect(!PageContextTabExtension.shouldReportFailedRead(wasForced: true, isLinkedPageInSlot: false, cached: context(content: "body")))
        #expect(PageContextTabExtension.shouldReportFailedRead(wasForced: true, isLinkedPageInSlot: false, cached: metadataOnly))
        #expect(!PageContextTabExtension.shouldReportFailedRead(wasForced: false, isLinkedPageInSlot: false, cached: nil))
        #expect(!PageContextTabExtension.shouldReportFailedRead(wasForced: true, isLinkedPageInSlot: true, cached: nil))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A document read that fails resolves the awaiting request, but never wipes an attached page", .timeLimit(.minutes(1)))
    func failedDocumentReadRespectsAttachedContent() {
        // The `.unavailable` branch asks this with a nil result: nothing came back to deliver.
        #expect(PageContextTabExtension.shouldDeliverCollectionResult(nil, wasForced: true, cached: nil))
        #expect(!PageContextTabExtension.shouldDeliverCollectionResult(nil, wasForced: true, cached: document))
        #expect(!PageContextTabExtension.shouldDeliverCollectionResult(nil, wasForced: false, cached: nil),
                "An unforced failure has nobody waiting on it")
    }
}
