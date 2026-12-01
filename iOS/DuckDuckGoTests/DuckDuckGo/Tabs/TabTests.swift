//
//  TabTests.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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

import XCTest
import AIChat
import BrowserServicesKitTestsUtils
import WebKit
import WebExtensions

@testable import Core
@testable import DuckDuckGo

extension XCTestCase {
    func makeExternalPDFSource() throws -> URL {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try fileManager.removeItem(at: directory) }

        let url = directory.appendingPathComponent("External.PDF")
        try Data("%PDF-1.4".utf8).write(to: url)
        return url
    }
}

class TabTests: XCTestCase {

    struct Constants {
        static let title = "A title"
        static let url = URL(string: "https://example.com")!
        static let differentUrl = URL(string: "https://aDifferentUrl.com")!
    }

    func testWhenDesktopPropertyChangesThenObserversNotified() {
        let observer = MockTabObserver()

        let tab = Tab(link: link())
        tab.addObserver(observer)
        tab.isDesktop = true

        XCTAssertNotNil(observer.didChangeTab)

    }

    func testLinkPreviewDomainsTrackUniqueHostsAndNotifyObservers() {
        let tab = Tab()
        let observer = MockTabObserver()
        tab.addObserver(observer)

        tab.recordLinkPreviewDomain(for: URL(string: "https://preview.example/first"))
        tab.recordLinkPreviewDomain(for: URL(string: "https://preview.example/second"))
        tab.recordLinkPreviewDomain(for: URL(string: "https://redirect.example"))
        tab.recordLinkPreviewDomain(for: URL(string: "about:blank"))
        tab.recordLinkPreviewDomain(for: nil)

        XCTAssertEqual(tab.linkPreviewDomains, ["preview.example", "redirect.example"])
        XCTAssertIdentical(observer.didChangeTab, tab)
    }

    func testLinkPreviewDomainsSurviveArchivalSnapshotAndRestoration() throws {
        let tab = Tab()
        tab.recordLinkPreviewDomain(for: URL(string: "https://preview.example"))
        let snapshot = tab.archivalSnapshot()
        tab.recordLinkPreviewDomain(for: URL(string: "https://later.example"))

        let data = try NSKeyedArchiver.archivedData(withRootObject: snapshot, requiringSecureCoding: false)
        let restoredTab = try XCTUnwrap(NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab)

        XCTAssertEqual(restoredTab.linkPreviewDomains, ["preview.example"])
        XCTAssertEqual(tab.linkPreviewDomains, ["preview.example", "later.example"])
    }

    func testExternalPDFStaysInTheOpenTabButIsNotRestored() throws {
        let source = try makeExternalPDFSource()
        let pdf = try XCTUnwrap(ExternalPDF(copying: source))
        let tab = Tab(link: Link(title: "External", url: pdf.url))
        tab.externalPDF = pdf

        let data = try NSKeyedArchiver.archivedData(withRootObject: tab.archivalSnapshot(), requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let restoredTab = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Tab)

        XCTAssertEqual(tab.link?.url, pdf.url)
        XCTAssertTrue(restoredTab.isHomeTab)
        XCTAssertNil(restoredTab.externalPDF)
    }

    func testExternalPDFCopiesBytesIntoTemporaryStorageAndRemovesOnlyTheCopy() throws {
        let source = try makeExternalPDFSource()
        var pdf = try ExternalPDF(copying: source)
        let copy = try XCTUnwrap(pdf?.url)
        let originalData = try Data(contentsOf: source)

        XCTAssertEqual(copy.deletingLastPathComponent().deletingLastPathComponent(), FileManager.default.temporaryDirectory)
        XCTAssertEqual(copy.lastPathComponent, source.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: copy), originalData)

        pdf = nil

        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.deletingLastPathComponent().path))
        XCTAssertEqual(try Data(contentsOf: source), originalData)
    }

    func testExternalPDFRejectsPDFNamedDirectoryAndMissingFile() throws {
        let source = try makeExternalPDFSource()
        let directory = source.deletingLastPathComponent().appendingPathComponent("Directory.pdf", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)

        XCTAssertThrowsError(try ExternalPDF(copying: directory))
        XCTAssertThrowsError(try ExternalPDF(copying: source.deletingLastPathComponent().appendingPathComponent("Missing.pdf")))
    }

    func testSharedPDFHandoffTransfersTheDocumentOnlyOnce() throws {
        let source = try makeExternalPDFSource()
        let staged = try XCTUnwrap(SharedPDFHandoff.stage(from: source))
        let query = AppDeepLinkSchemes.query(fromQuickLink: staged.launchURL)
        let handoff = try XCTUnwrap(SharedPDFHandoff(query: query))
        let pdf = try ExternalPDF(claiming: handoff)

        XCTAssertFalse(staged.launchURL.absoluteString.contains(source.lastPathComponent))
        XCTAssertEqual(try Data(contentsOf: pdf.url), try Data(contentsOf: source))
        XCTAssertEqual(pdf.url.lastPathComponent, source.lastPathComponent)
        XCTAssertThrowsError(try ExternalPDF(claiming: handoff))
        XCTAssertNil(SharedPDFHandoff(query: SharedPDFHandoff.queryPrefix + "../External.PDF"))
    }

    func testTabsArchivedWithoutLinkPreviewDomainsRestoreWithEmptySet() throws {
        let tab = try XCTUnwrap(Tab(coder: CoderStub(properties: ["link": link()])))

        XCTAssertTrue(tab.linkPreviewDomains.isEmpty)
    }

    func testWhenDesktopModeToggledThenPropertyIsUpdated() {
        _ = AppWidthObserver.shared.willResize(toWidth: UIScreen.main.bounds.width)

        let tab = Tab(link: link())

        if AppWidthObserver.shared.isLargeWidth {
            XCTAssertTrue(tab.isDesktop)
            tab.toggleDesktopMode()
            XCTAssertFalse(tab.isDesktop)
            tab.toggleDesktopMode()
            XCTAssertTrue(tab.isDesktop)
        } else {
            XCTAssertFalse(tab.isDesktop)
            tab.toggleDesktopMode()
            XCTAssertTrue(tab.isDesktop)
            tab.toggleDesktopMode()
            XCTAssertFalse(tab.isDesktop)
        }
    }

    func testWhenEncodedWithDesktopPropertyThenDecodesSuccessfully() {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: Tab(link: link(), viewed: false, desktop: true),
                                                           requiringSecureCoding: false) else {
            XCTFail("Data is nil")
            return
        }
        XCTAssertFalse(data.isEmpty)

        let tab = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab
        
        XCTAssertNotNil(tab?.link)
        XCTAssertFalse(tab?.viewed ?? true)
        XCTAssertTrue(tab?.isDesktop ?? false)
    }

    /// The marker survives repeated reads so a provisional load replaced before it commits keeps the
    /// restoration attribution; only a commit ends it.
    func testDecodedTabKeepsPendingSessionRestorationUntilCleared() throws {
        let freshTab = Tab(link: link())
        XCTAssertFalse(freshTab.hasPendingSessionRestoration)

        let data = try NSKeyedArchiver.archivedData(withRootObject: freshTab, requiringSecureCoding: false)
        let restoredTab = try XCTUnwrap(NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab)

        XCTAssertTrue(restoredTab.hasPendingSessionRestoration)
        XCTAssertTrue(restoredTab.hasPendingSessionRestoration)

        restoredTab.clearPendingSessionRestoration()

        XCTAssertFalse(restoredTab.hasPendingSessionRestoration)
    }

    @available(iOS 18.4, *)
    func testCPMNavigationKindPrioritizesSessionRestorationOverBackForward() {
        XCTAssertEqual(
            TabViewController.cpmNavigationKind(isSessionRestoration: true, isBackForward: true),
            .sessionRestoration
        )
        XCTAssertEqual(
            TabViewController.cpmNavigationKind(isSessionRestoration: false, isBackForward: true),
            .backForward
        )
        XCTAssertEqual(
            TabViewController.cpmNavigationKind(isSessionRestoration: false, isBackForward: false),
            .other
        )
    }

    @available(iOS 18.4, *)
    func testCPMCommitEventIsNilForALinkPreview() {
        let event = TabViewController.cpmCommitEvent(tabIdentifier: "tab",
                                                     url: URL(string: "https://example.com")!,
                                                     isLinkPreview: true,
                                                     isErrorPage: false,
                                                     committingNavigationKind: .other,
                                                     extensionIsLoaded: true)

        XCTAssertNil(event)
    }

    @available(iOS 18.4, *)
    func testCPMCommitEventCarriesTheCommittingKindAndTheExtensionState() {
        let url = URL(string: "https://example.com/page")!
        for kind in [CPMNavigationKind.other, .backForward, .sessionRestoration, .nonHTMLDocument] {
            let event = TabViewController.cpmCommitEvent(tabIdentifier: "tab",
                                                         url: url,
                                                         isLinkPreview: false,
                                                         isErrorPage: false,
                                                         committingNavigationKind: kind,
                                                         extensionIsLoaded: false)

            guard case .navigationCommitted(let tab, let committedURL, let committedKind, let loaded) = event else {
                return XCTFail("Expected a navigationCommitted event for \(kind)")
            }
            XCTAssertEqual(tab, "tab")
            XCTAssertEqual(committedURL, url)
            XCTAssertEqual(committedKind, kind)
            XCTAssertFalse(loaded)
        }
    }

    @available(iOS 18.4, *)
    func testCPMCommitEventOfTheErrorPageIsAnErrorPageWhateverTheCommittingKind() {
        let event = TabViewController.cpmCommitEvent(tabIdentifier: "tab",
                                                     url: URL(string: "https://example.com")!,
                                                     isLinkPreview: false,
                                                     isErrorPage: true,
                                                     committingNavigationKind: .other,
                                                     extensionIsLoaded: true)

        guard case .navigationCommitted(_, _, let kind, _) = event else {
            return XCTFail("Expected a navigationCommitted event")
        }
        XCTAssertEqual(kind, .errorPage)
    }

    /// This test supports the migration scenario where desktop was not a property of tab
    func testWhenEncodedWithoutDesktopPropertyThenDecodesSuccessfully() {
        let tab = Tab(coder: CoderStub(properties: ["link": link(), "viewed": false]))
        XCTAssertNotNil(tab?.link)
        XCTAssertFalse(tab?.viewed ?? true)
        XCTAssertFalse(tab?.isDesktop ?? true)
    }
    
    func testWhenTabObserverIsOutOfScopeThenUpdatesAreSuccessful() {
        var observer: MockTabObserver? = MockTabObserver()
        let tab = Tab(link: link())
        tab.addObserver(observer!)
        observer = nil
        tab.viewed = true
        XCTAssertTrue(tab.viewed)
    }
    
    func testWhenTabLinkChangesThenObserversAreNotified() {
        let observer = MockTabObserver()
        
        let tab = Tab(link: link())
        tab.addObserver(observer)
        tab.link = Link(title: nil, url: Constants.url)

        XCTAssertNotNil(observer.didChangeTab)
    }

    func testWhenTabViewedChangesThenObserversAreNotified() {
        let observer = MockTabObserver()
        
        let tab = Tab(link: link())
        tab.addObserver(observer)
        tab.viewed = true
        
        XCTAssertNotNil(observer.didChangeTab)
    }

    func testWhenTabWithViewedDecodedThenItDecodesSuccessfully() {

        let tab = Tab(coder: CoderStub(properties: ["link": link(), "viewed": false]))
        XCTAssertNotNil(tab?.link)
        XCTAssertFalse(tab?.viewed ?? true)
    }

    func testWhenTabEncodedBeforeViewedPropertyAddedIsDecodedThenItDecodesSuccessfully() {

        let tab = Tab(coder: CoderStub(properties: ["link": link()]))
        XCTAssertNotNil(tab?.link)
        XCTAssertTrue(tab?.viewed ?? false)
    }

    func testWhenTabHasRegularURLThenIsAITabReturnsFalse() {
        // Given
        let tab = Tab(link: link())

        // Then
        XCTAssertFalse(tab.isAITab)
    }

    func testWhenTabHasDuckAIURLThenIsAITabReturnsTrue() {
        // Given - URL with duck.ai host
        let aiURL = URL(string: "https://duck.ai/chat")!
        let tab = Tab(link: Link(title: "AI Chat", url: aiURL))

        // Then
        XCTAssertTrue(tab.isAITab)
    }

    func testWhenTabHasDuckDuckGoAIChatQueryThenIsAITabReturnsTrue() {
        // Given - duckduckgo.com URL with ia=chat
        let aiURL = URL(string: "https://duckduckgo.com/?ia=chat")!
        let tab = Tab(link: Link(title: "AI Chat", url: aiURL))

        // Then
        XCTAssertTrue(tab.isAITab)
    }

    func testWhenTabHasNoLinkThenIsAITabReturnsFalse() {
        // Given
        let tab = Tab()

        // Then
        XCTAssertFalse(tab.isAITab)
    }

    func testWhenTabHasDuckDuckGoSearchURLThenTypeIsSerp() {
        let tab = Tab(link: Link(title: "Search", url: URL(string: "https://duckduckgo.com/?q=cats")!))

        XCTAssertEqual(tab.type, .serp)
    }

    func testWhenTabHasRegularWebURLThenTypeIsWeb() {
        let tab = Tab(link: Link(title: "Example", url: Constants.url))

        XCTAssertEqual(tab.type, .web)
    }

    func testWhenTabHasDuckAIURLThenTypeIsAIChat() {
        let tab = Tab(link: Link(title: "AI Chat", url: URL(string: "https://duck.ai/chat")!))

        XCTAssertEqual(tab.type, .aiChat)
    }

    func testWhenAIChatTabEncodedThenDecodesWithCorrectType() {
        // Given - Tab with Duck AI URL
        let aiURL = URL(string: "https://duck.ai/chat")!
        let tabToEncode = Tab(link: Link(title: "AI Chat", url: aiURL))

        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: tabToEncode,
                                                           requiringSecureCoding: false) else {
            XCTFail("Data is nil")
            return
        }

        // When
        let decodedTab = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab

        // Then
        XCTAssertNotNil(decodedTab)
        XCTAssertTrue(decodedTab?.isAITab ?? false)
    }

    func testWhenWebTabEncodedThenDecodesWithCorrectType() {
        // Given - Tab with regular URL
        let tabToEncode = Tab(link: link())

        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: tabToEncode,
                                                           requiringSecureCoding: false) else {
            XCTFail("Data is nil")
            return
        }

        // When
        let decodedTab = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab

        // Then
        XCTAssertNotNil(decodedTab)
        XCTAssertFalse(decodedTab?.isAITab ?? true)
    }

    func testWhenTabEncodedBeforeTypePropertyAddedIsDecodedThenDefaultsToWebType() {
        // Given
        let tab = Tab(coder: CoderStub(properties: ["link": link(), "viewed": false]))

        // Then
        XCTAssertNotNil(tab?.link)
        XCTAssertFalse(tab?.isAITab ?? true)
    }

    func testWhenTabLinkChangesToAIURLThenIsAITabReturnsTrue() {
        // Given
        let tab = Tab(link: link())
        XCTAssertFalse(tab.isAITab)

        // When - Change to Duck AI URL
        let aiURL = URL(string: "https://duck.ai/chat")!
        tab.link = Link(title: "AI Chat", url: aiURL)

        // Then
        XCTAssertTrue(tab.isAITab)
    }

    func testWhenTabLinkChangesFromAIURLToRegularURLThenIsAITabReturnsFalse() {
        // Given - Tab with Duck AI URL
        let aiURL = URL(string: "https://duck.ai/chat")!
        let tab = Tab(link: Link(title: "AI Chat", url: aiURL))
        XCTAssertTrue(tab.isAITab)

        // When - Change to regular URL
        tab.link = link()

        // Then
        XCTAssertFalse(tab.isAITab)
    }

    func testWhenSameObjectThenEqualsPasses() {
        let link = Link(title: Constants.title, url: Constants.url)
        let tab = Tab(link: link)
        XCTAssertEqual(tab, tab)
    }

    func testWhenLinksDifferentThenEqualsFails() {
        let lhs = Tab(link: Link(title: Constants.title, url: Constants.url))
        let rhs = Tab(link: Link(title: Constants.title, url: Constants.differentUrl))
        XCTAssertNotEqual(lhs, rhs)
    }

    // MARK: - Custom Debug URL Tests

    func testWhenTabHasCustomDebugURLThenIsAITabReturnsTrue() {
        // Given
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = "https://dev.duck.ai"
        let customURL = URL(string: "https://dev.duck.ai/chat")!
        let tab = Tab(link: Link(title: "Dev AI", url: customURL), aichatDebugSettings: debugSettings)

        // Then
        XCTAssertTrue(tab.isAITab)
    }

    func testWhenTabHostMatchesCustomDebugHostThenIsAITabReturnsTrue() {
        // Given
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = "https://staging.example.com/some/path"
        let url = URL(string: "https://staging.example.com/different/path")!
        let tab = Tab(link: Link(title: "Staging", url: url), aichatDebugSettings: debugSettings)

        // Then - Should match based on host, not full URL
        XCTAssertTrue(tab.isAITab)
    }

    func testWhenTabHostMatchesCustomDebugHostWithDifferentCaseThenIsAITabReturnsTrue() {
        // Given
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = "https://Dev.Duck.AI"
        let url = URL(string: "https://dev.duck.ai/chat")!
        let tab = Tab(link: Link(title: "Dev AI", url: url), aichatDebugSettings: debugSettings)

        // Then
        XCTAssertTrue(tab.isAITab)
    }

    func testWhenCustomDebugURLIsNilThenFallsBackToStandardCheck() {
        // Given
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = nil
        let regularURL = URL(string: "https://example.com")!
        let tab = Tab(link: Link(title: "Regular", url: regularURL), aichatDebugSettings: debugSettings)

        // Then
        XCTAssertFalse(tab.isAITab)
    }

    func testWhenCustomDebugURLIsEmptyThenFallsBackToStandardCheck() {
        // Given
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = ""
        let regularURL = URL(string: "https://example.com")!
        let tab = Tab(link: Link(title: "Regular", url: regularURL), aichatDebugSettings: debugSettings)

        // Then
        XCTAssertFalse(tab.isAITab)
    }

    func testWhenCustomDebugURLIsMalformedThenIsAITabReturnsFalse() {
        // Given - Malformed URL without scheme results in nil host
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = "mydevserver"
        let aboutBlankURL = URL(string: "about:blank")!
        let tab = Tab(link: Link(title: "Blank", url: aboutBlankURL), aichatDebugSettings: debugSettings)

        // Then - Should not match even though both hosts are nil
        XCTAssertFalse(tab.isAITab)
    }

    func testWhenURLIsDuckAIThenIsAITabReturnsTrueRegardlessOfDebugSettings() {
        // Given - Standard duck.ai URL should work even with different debug settings
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = "https://other.domain.com"
        let duckAIURL = URL(string: "https://duck.ai/chat")!
        let tab = Tab(link: Link(title: "AI", url: duckAIURL), aichatDebugSettings: debugSettings)

        // Then
        XCTAssertTrue(tab.isAITab)
    }

    func testWhenTabWithCustomDebugURLEncodedThenDecodesSuccessfully() {
        // Given - Tab with custom debug URL
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = "https://dev.duck.ai"
        let customURL = URL(string: "https://dev.duck.ai/chat")!
        let tabToEncode = Tab(link: Link(title: "Dev AI", url: customURL), aichatDebugSettings: debugSettings)

        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: tabToEncode,
                                                           requiringSecureCoding: false) else {
            XCTFail("Data is nil")
            return
        }

        // When
        let decodedTab = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab

        // Then - Tab restores successfully with correct link
        XCTAssertNotNil(decodedTab)
        XCTAssertEqual(decodedTab?.link?.url.absoluteString, "https://dev.duck.ai/chat")
    }


    // MARK: - AI Chat Conversation Title Tests

    func testWhenAITabHasTitleThenConversationTitleReturnsDisplayTitle() {
        let aiURL = URL(string: "https://duck.ai/chat")!
        let tab = Tab(link: Link(title: "Pricing notation in decimals", url: aiURL))

        XCTAssertEqual(tab.aiChatConversationTitle, "Pricing notation in decimals")
    }

    func testWhenAITabHasDuckDuckGoSuffixThenConversationTitleStripsIt() {
        let aiURL = URL(string: "https://duckduckgo.com/?ia=chat")!
        let tab = Tab(link: Link(title: "My Chat at DuckDuckGo", url: aiURL))

        XCTAssertEqual(tab.aiChatConversationTitle, "My Chat")
    }

    func testWhenAITabHasEmptyTitleThenConversationTitleReturnsNil() {
        let aiURL = URL(string: "https://duck.ai/chat")!
        let tab = Tab(link: Link(title: "", url: aiURL))

        XCTAssertNil(tab.aiChatConversationTitle)
    }

    func testWhenAITabHasNilTitleThenConversationTitleReturnsNil() {
        let aiURL = URL(string: "https://duck.ai/chat")!
        let tab = Tab(link: Link(title: nil, url: aiURL))

        XCTAssertNil(tab.aiChatConversationTitle)
    }

    func testWhenAITabHasNoLinkThenConversationTitleReturnsNil() {
        let tab = Tab()

        XCTAssertNil(tab.aiChatConversationTitle)
    }

    func testWhenNonAITabHasTitleThenConversationTitleReturnsNil() {
        let tab = Tab(link: Link(title: "Some Page", url: URL(string: "https://example.com")!))

        XCTAssertNil(tab.aiChatConversationTitle)
    }

    // MARK: - Contextual Chat URL Tests

    func testWhenTabWithContextualChatURLEncodedThenDecodesSuccessfully() {
        let contextualURL = "https://duck.ai/?chatId=abc123&placement=sidebar"
        let tabToEncode = Tab(link: link(), contextualChatURL: contextualURL)

        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: tabToEncode,
                                                           requiringSecureCoding: false) else {
            XCTFail("Data is nil")
            return
        }

        let decodedTab = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab

        XCTAssertNotNil(decodedTab)
        XCTAssertEqual(decodedTab?.contextualChatURL, contextualURL)
    }

    func testWhenTabEncodedWithoutContextualChatURLThenDecodesWithNil() {
        let tab = Tab(coder: CoderStub(properties: ["link": link(), "viewed": false]))

        XCTAssertNotNil(tab)
        XCTAssertNil(tab?.contextualChatURL)
    }

    func testWhenTabWithNilContextualChatURLEncodedThenDecodesWithNil() {
        let tabToEncode = Tab(link: link(), contextualChatURL: nil)

        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: tabToEncode,
                                                           requiringSecureCoding: false) else {
            XCTFail("Data is nil")
            return
        }

        let decodedTab = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab

        XCTAssertNotNil(decodedTab)
        XCTAssertNil(decodedTab?.contextualChatURL)
    }

    // MARK: - Per-Tab Model Selection Persistence

    func testWhenTabWithSelectedModelEncodedThenDecodesSuccessfully() {
        let tabToEncode = Tab(
            link: link(),
            fireTab: false,
            unifiedInputState: UnifiedInputTabState(
                selectedModelID: "claude-opus-4-6",
                selectedReasoningMode: .extendedReasoning,
                selectedTool: .webSearch
            )
        )

        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: tabToEncode,
                                                           requiringSecureCoding: false) else {
            XCTFail("Data is nil")
            return
        }

        let decodedTab = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab

        XCTAssertEqual(decodedTab?.unifiedInputState.selectedModelID, "claude-opus-4-6")
        XCTAssertEqual(decodedTab?.unifiedInputState.selectedReasoningMode, .extendedReasoning)
        XCTAssertEqual(decodedTab?.unifiedInputState.selectedTool, .webSearch)
    }

    func testWhenTabWithNilSelectedModelEncodedThenDecodesAsNil() {
        let tabToEncode = Tab(link: link(), fireTab: false)

        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: tabToEncode,
                                                           requiringSecureCoding: false) else {
            XCTFail("Data is nil")
            return
        }

        let decodedTab = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? Tab

        XCTAssertNil(decodedTab?.unifiedInputState.selectedModelID)
        XCTAssertNil(decodedTab?.unifiedInputState.selectedReasoningMode)
        XCTAssertNil(decodedTab?.unifiedInputState.selectedTool)
    }

    func testWhenTabEncodedBeforeSelectedModelPropertiesAddedThenDecodesWithNil() {
        let tab = Tab(coder: CoderStub(properties: ["link": link(), "viewed": false]))

        XCTAssertNotNil(tab)
        XCTAssertNil(tab?.unifiedInputState.selectedModelID)
        XCTAssertNil(tab?.unifiedInputState.selectedReasoningMode)
        XCTAssertNil(tab?.unifiedInputState.selectedTool)
    }

    func testWhenTabHasInvalidReasoningModeRawValueThenDecodesAsNil() {
        let tab = Tab(coder: CoderStub(properties: [
            "link": link(),
            "viewed": false,
            "selectedReasoningMode": "not-a-real-mode"
        ]))

        XCTAssertNotNil(tab)
        XCTAssertNil(tab?.unifiedInputState.selectedReasoningMode)
    }

    func testWhenTabHasInvalidSelectedToolRawValueThenDecodesAsNil() {
        let tab = Tab(coder: CoderStub(properties: [
            "link": link(),
            "viewed": false,
            "selectedTool": "not-a-real-tool"
        ]))

        XCTAssertNotNil(tab)
        XCTAssertNil(tab?.unifiedInputState.selectedTool)
    }

    func testWhenTabEncodedBeforeDuckAIEntrySourceAddedThenDecodesWithNil() {
        let tab = Tab(coder: CoderStub(properties: ["link": link(), "viewed": false]))

        XCTAssertNotNil(tab)
        XCTAssertNil(tab?.duckAIEntrySource)
    }

    func testWhenTabHasInvalidDuckAIEntrySourceRawValueThenDecodesAsNil() {
        let tab = Tab(coder: CoderStub(properties: [
            "link": link(),
            "viewed": false,
            "duckAIEntrySource": "not-a-real-source"
        ]))

        XCTAssertNotNil(tab)
        XCTAssertNil(tab?.duckAIEntrySource)
    }

    // MARK: - promptPageType

    func testWhenTabHasNoLinkThenPromptPageTypeIsNTP() {
        XCTAssertEqual(Tab(link: nil).promptPageType, .ntp)
    }

    func testWhenTabLinkIsWebsiteThenPromptPageTypeIsWebsite() {
        XCTAssertEqual(Tab(link: link()).promptPageType, .website)
    }

    func testWhenTabLinkIsSearchThenPromptPageTypeIsSERP() {
        let tab = Tab(link: Link(title: nil, url: URL(string: "https://duckduckgo.com/?q=cats")!))

        XCTAssertEqual(tab.promptPageType, .serp)
    }

    func testWhenTabLinkIsChatQueryThenPromptPageTypeIsDuckAI() {
        let tab = Tab(link: Link(title: nil, url: URL(string: "https://duckduckgo.com/?q=cats&ia=chat")!))

        XCTAssertEqual(tab.promptPageType, .duckAI)
    }

    func testWhenTabLinkIsDuckAIHostThenPromptPageTypeIsDuckAI() {
        let tab = Tab(link: Link(title: nil, url: URL(string: "https://duck.ai/chat")!))

        XCTAssertEqual(tab.promptPageType, .duckAI)
    }

    func testWhenTabLinkMatchesDebugCustomURLHostThenPromptPageTypeIsDuckAI() {
        let debugSettings = MockAIChatDebugSettings()
        debugSettings.customURL = "https://duckai.example.com/"
        let tab = Tab(link: Link(title: nil, url: URL(string: "https://duckai.example.com/?chat=1")!),
                      aichatDebugSettings: debugSettings)

        XCTAssertTrue(tab.isAITab)
        XCTAssertEqual(tab.promptPageType, .duckAI)
    }

    private func link() -> Link {
        return Link(title: "title", url: URL(string: "http://example.com")!)
    }

}

final class TabViewControllerAIChatNewWindowDecisionTests: XCTestCase {

    func testWhenNewTargetBlankFromAIChatToExternalHTTPSThenOpenInNewTab() {
        let url = URL(string: "https://example.com/cat")!
        let navigationAction = MockNavigationAction(request: URLRequest(url: url))

        let decision = TabViewController.aiChatNewWindowDecision(currentURL: aiChatURL(),
                                                                 navigationAction: navigationAction)

        XCTAssertEqual(decision, .openInNewTab(url))
    }

    func testWhenNewTargetBlankFromAIChatToAnotherAIChatURLThenLoadInSameTab() {
        let url = URL(string: "https://duck.ai/chat?duckai=4&chatID=123")!
        let navigationAction = MockNavigationAction(request: URLRequest(url: url))

        let decision = TabViewController.aiChatNewWindowDecision(currentURL: aiChatURL(),
                                                                 navigationAction: navigationAction)

        XCTAssertEqual(decision, .loadInTab(url))
    }

    func testWhenNewTargetBlankFromAIChatToNonHTTPSchemeThenIgnore() {
        let url = URL(string: "mailto:test@example.com")!
        let navigationAction = MockNavigationAction(request: URLRequest(url: url))

        let decision = TabViewController.aiChatNewWindowDecision(currentURL: aiChatURL(),
                                                                 navigationAction: navigationAction)

        XCTAssertEqual(decision, .ignore)
    }

    func testWhenNewTargetBlankFromNonAIChatTabThenIgnore() {
        let url = URL(string: "https://example.com/cat")!
        let navigationAction = MockNavigationAction(request: URLRequest(url: url))

        let decision = TabViewController.aiChatNewWindowDecision(currentURL: URL(string: "https://example.com")!,
                                                                 navigationAction: navigationAction)

        XCTAssertEqual(decision, .ignore)
    }

    func testWhenLinkActivatedWithTargetFrameFromAIChatThenIgnore() {
        let url = URL(string: "https://example.com/cat")!
        let targetFrame = WKFrameInfo.mock(isMainFrame: true, securityOriginHost: "example.com")
        let navigationAction = MockNavigationAction(request: URLRequest(url: url), targetFrame: targetFrame)

        let decision = TabViewController.aiChatNewWindowDecision(currentURL: aiChatURL(),
                                                                 navigationAction: navigationAction)

        XCTAssertEqual(decision, .ignore)
    }

    func testWhenNavigationTypeIsNotLinkActivatedFromAIChatThenIgnore() {
        let url = URL(string: "https://example.com/cat")!
        let navigationAction = MockNavigationAction(request: URLRequest(url: url), navigationType: .other)

        let decision = TabViewController.aiChatNewWindowDecision(currentURL: aiChatURL(),
                                                                 navigationAction: navigationAction)

        XCTAssertEqual(decision, .ignore)
    }

    private func aiChatURL() -> URL {
        URL(string: "https://duck.ai/chat?duckai=4")!
    }
}

final class TabViewControllerInPageDuckAIEntryTests: XCTestCase {

    private let homepage = URL(string: "https://duckduckgo.com/")!
    private let duckAIChat = URL(string: "https://duck.ai/chat?ia=chat&origin=funnel_home_website&q=hello&prompt=1")!

    func testWhenHomepageLinkTargetsDuckAIInMainFrameThenSourceIsHomepage() {
        let source = TabViewController.inPageDuckAIEntrySource(currentURL: homepage,
                                                               navigationAction: mainFrameNavigation(to: duckAIChat),
                                                               pendingNativeLoadURL: nil)

        XCTAssertEqual(source, .ddgHomepage)
    }

    func testWhenHomepageScriptOrFormNavigatesToDuckAIThenSourceIsHomepage() {
        for navigationType in [WKNavigationType.other, .formSubmitted] {
            let source = TabViewController.inPageDuckAIEntrySource(currentURL: homepage,
                                                                   navigationAction: mainFrameNavigation(to: duckAIChat, type: navigationType),
                                                                   pendingNativeLoadURL: nil)

            XCTAssertEqual(source, .ddgHomepage, "\(navigationType.rawValue)")
        }
    }

    func testWhenNavigationIsBackForwardOrReloadThenNoSource() {
        for navigationType in [WKNavigationType.backForward, .reload] {
            let source = TabViewController.inPageDuckAIEntrySource(currentURL: homepage,
                                                                   navigationAction: mainFrameNavigation(to: duckAIChat, type: navigationType),
                                                                   pendingNativeLoadURL: nil)

            XCTAssertNil(source, "\(navigationType.rawValue)")
        }
    }

    func testWhenNavigationIsTheTabsOwnLoadThenNoSource() {
        let source = TabViewController.inPageDuckAIEntrySource(currentURL: homepage,
                                                               navigationAction: mainFrameNavigation(to: duckAIChat, type: .other),
                                                               pendingNativeLoadURL: duckAIChat)

        XCTAssertNil(source)
    }

    func testWhenNavigationTargetsSubframeThenNoSource() {
        let request = URLRequest(url: duckAIChat)
        let subframe = WKFrameInfo.mock(isMainFrame: false, securityOriginHost: "duckduckgo.com", request: request)
        let navigationAction = MockNavigationAction(request: request, navigationType: .linkActivated, targetFrame: subframe)

        let source = TabViewController.inPageDuckAIEntrySource(currentURL: homepage,
                                                               navigationAction: navigationAction,
                                                               pendingNativeLoadURL: nil)

        XCTAssertNil(source)
    }

    func testWhenSERPLinkNavigatesToDuckAIThenSourceIsSERP() {
        let serp = URL(string: "https://duckduckgo.com/?q=test&ia=web")!

        let source = TabViewController.inPageDuckAIEntrySource(currentURL: serp,
                                                               navigationAction: mainFrameNavigation(to: duckAIChat),
                                                               pendingNativeLoadURL: nil)

        XCTAssertEqual(source, .serp)
    }

    func testWhenNonHomepageScriptNavigatesToDuckAIThenNoSource() {
        let serp = URL(string: "https://duckduckgo.com/?q=test&ia=web")!

        let source = TabViewController.inPageDuckAIEntrySource(currentURL: serp,
                                                               navigationAction: mainFrameNavigation(to: duckAIChat, type: .other),
                                                               pendingNativeLoadURL: nil)

        XCTAssertNil(source)
    }

    private func mainFrameNavigation(to url: URL, type: WKNavigationType = .linkActivated) -> WKNavigationAction {
        let request = URLRequest(url: url)
        let mainFrame = WKFrameInfo.mock(isMainFrame: true, securityOriginHost: "duckduckgo.com", request: request)
        return MockNavigationAction(request: request, navigationType: type, targetFrame: mainFrame)
    }
}

private class CoderStub: NSCoder {

    private let properties: [String: Any]

    init(properties: [String: Any]) {
        self.properties = properties
    }

    override func containsValue(forKey key: String) -> Bool {
        return properties.keys.contains(key)
    }

    override func decodeObject(forKey key: String) -> Any? {
        return properties[key]
    }

    override func decodeBool(forKey key: String) -> Bool {
        return (properties[key] as? Bool)!
    }

    override func decodeInteger(forKey key: String) -> Int {
        return (properties[key] as? Int) ?? 0
    }

}

private class MockTabObserver: NSObject, TabObserver {
    
    var didChangeTab: Tab?
    
    func didChange(tab: Tab) {
        didChangeTab = tab
    }
}
