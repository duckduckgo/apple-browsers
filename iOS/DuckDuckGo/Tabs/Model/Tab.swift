//
//  Tab.swift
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

import Core
import AIChat

/// Type representing the type of tab, e.g. `web` or `aiChat`
enum TabType {
    case web
    case aiChat
    case serp
}

protocol TabObserver: AnyObject {
 
    func didChange(tab: Tab)
    
}

final class ExternalPDF {
    let url: URL
    private let hasSecurityScope: Bool
    private let importedCopyDirectory: URL?
    private let importedCopyReservation: ExternalPDFImport.Reservation?
    private let fileManager: FileManager

    init?(url: URL, browsingMode: BrowsingMode? = nil, fileManager: FileManager = .default) {
        guard url.isFileURL, url.pathExtension.lowercased() == "pdf" else { return nil }
        self.fileManager = fileManager
        let openedURL: URL
        if let browsingMode, ExternalPDFImport.isInboxPDF(url, fileManager: fileManager) {
            guard let imported = try? ExternalPDFImport.takeInboxPDF(url, in: browsingMode, fileManager: fileManager) else { return nil }
            openedURL = imported
            let directory = imported.deletingLastPathComponent()
            importedCopyDirectory = directory
            importedCopyReservation = ExternalPDFImport.Reservation(directory)
        } else {
            openedURL = url
            importedCopyDirectory = nil
            importedCopyReservation = nil
        }
        self.url = openedURL
        hasSecurityScope = openedURL.startAccessingSecurityScopedResource()
    }

    convenience init?(sessionBookmark: Data) {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: sessionBookmark,
                                 options: [.withoutUI, .withoutImplicitStartAccessing],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &isStale) else { return nil }
        self.init(url: url)
    }

    func makeSessionBookmark() -> Data? {
        try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    deinit {
        if hasSecurityScope {
            url.stopAccessingSecurityScopedResource()
        }
        if let importedCopyDirectory {
            try? fileManager.removeItem(at: importedCopyDirectory)
            importedCopyReservation?.release()
        }
    }
}

public class Tab: NSObject, NSCoding {

    struct WeaklyHeldTabObserver {
        weak var observer: TabObserver?
    }
    
    struct NSCodingKeys {
        static let uid = "uid"
        static let link = "link"
        static let viewed = "viewed"
        static let desktop = "desktop"
        static let lastViewedDate = "lastViewedDate"
        static let daxEasterEggLogoURL = "daxEasterEggLogoURL"
        static let contextualChatURL = "contextualChatURL"
        static let type = "type"
        static let supportsTabHistory = "supportsTabHistory"
        static let fireTab = "fireTab"
        static let isExternalLaunch = "isExternalLaunch"
        static let shouldSuppressTrackerAnimationOnFirstLoad = "shouldSuppressTrackerAnimationOnFirstLoad"
        static let selectedModelID = "selectedModelID"
        static let selectedReasoningMode = "selectedReasoningMode"
        static let selectedTool = "selectedTool"
        static let duckAIEntrySource = "duckAIEntrySource"
        static let linkPreviewDomains = "linkPreviewDomains"
    }

    private var observersHolder = [WeaklyHeldTabObserver]()
    
    let uid: String
    private(set) var linkPreviewDomains = Set<String>()
    let favoritesExpansionState = FavoritesExpansionState(store: FavoritesExpansionStore())
    /// Set only for decoded tabs and cleared when their restoring main-frame navigation commits.
    ///
    /// Deliberately outlives the provisional load that starts it: a provisional load replaced before
    /// it commits (link cleaning, HTTPS upgrade, a policy-driven reload) is still the same logical
    /// restoration, and the replacement must be attributed to it too.
    private(set) var hasPendingSessionRestoration = false

    /// The date this tab was last displayed.
    ///
    /// Used for inactive-tab bucket aggregation in `TabSwitcherOpenDailyPixel` and the redesigned
    /// New Tab Page's last-viewed caption. Before adding other uses, read through
    /// https://app.asana.com/0/69071770703008/1208795393823862/f and reopen if necessary.
    private(set) var lastViewedDate: Date?

    var isDesktop: Bool = false {
        didSet {
            notifyObservers()
        }
    }
    
    /// Remembers input focus across tab switches for this page; deliberately not persisted.
    var wasInputFocusedBeforeTabSwitch = false
    var delegateSessionFindInPageQuery = ""
    var externalPDF: ExternalPDF? {
        didSet {
            externalPDFSessionBookmark = nil
            if externalPDF?.url != oldValue?.url {
                externalPDFHistoryHost = nil
            }
        }
    }
    var externalPDFSessionBookmark: Data?
    var externalPDFHistoryHost: String?

    var isShowingExternalPDF: Bool {
        guard let url = link?.url else { return false }
        return url == externalPDF?.url
    }

    var externalPDFContentURL: URL? {
        URL(string: "\(ExternalPDFSchemeHandler.scheme)://\(externalPDFHistoryHost ?? uid.lowercased())/document.pdf")
    }

    func externalPDF(forContentURL url: URL?) -> ExternalPDF? {
        guard let url, url == externalPDFContentURL else { return nil }
        return externalPDF
    }

    var link: Link? {
        didSet {
            if link != nil {
                wasInputFocusedBeforeTabSwitch = false
            }
            notifyObservers()
        }
    }
    
    var viewed: Bool = false {
        didSet {
            if viewed {
                lastViewedDate = Date()
            }
            notifyObservers()
        }
    }
    
    /// Returns true if the tab is a `aiChat` tab
    var isAITab: Bool {
        type == .aiChat
    }

    var isHomeTab: Bool {
        link == nil
    }

    /// The conversation-specific title for Duck.ai tabs (e.g. "Pricing notation in decimals").
    ///
    /// Returns `nil` for non-AI tabs or when the page title hasn't loaded yet.
    /// The `" at DuckDuckGo"` suffix is stripped automatically by `Link.displayTitle`.
    var aiChatConversationTitle: String? {
        guard isAITab, let title = link?.title, !title.isEmpty else { return nil }
        return link?.displayTitle
    }

    /// URL of the Dax Easter Egg logo for this tab, displayed in the privacy icon and used for full-screen presentation.
    var daxEasterEggLogoURL: String? {
        didSet {
            Logger.daxEasterEgg.debug("Tab model - Setting logo URL: \(self.daxEasterEggLogoURL ?? "nil") for tab [\(self.uid)]")
        }
    }

    /// URL of the contextual AI chat session for this tab, used to restore chat state across app restarts.
    var contextualChatURL: String?

    /// Whether this NTP was shown by the idle-return flow. One-shot: cleared when the user leaves the NTP.
    var openedAfterIdle: Bool = false

    /// Indicates whether this tab was created after tab history tracking was implemented.
    /// Legacy tabs (created before this feature) will have incomplete history and should not support tab burning.
    /// - `true`: Tab was created with history tracking enabled (supports tab burning)
    /// - `false`: Legacy tab without complete history (does not support tab burning)
    let supportsTabHistory: Bool
    
    /// Indicates whether this tab is a fire tab or not.
    let fireTab: Bool

    /// Indicates whether this tab was created from an external launch (URL or shortcut).
    /// Used to determine animation behavior for externally-launched tabs.
    var isExternalLaunch: Bool = false

    /// Indicates whether tracker animations should be suppressed on the first load of this tab.
    /// Set based on launch source: suppressed for all tabs on cold start with standard launch.
    var shouldSuppressTrackerAnimationOnFirstLoad: Bool = false

    /// Per-tab AI Chat configuration (model, reasoning mode, tool). Persisted via
    /// NSCoding so reopening the app restores the tab's selected AI settings.
    var unifiedInputState: UnifiedInputTabState

    @MainActor lazy var iPadOmnibarDraft = IPadOmnibarDraft()

    var newChatInputRequest: DuckAINewChatInputRequest?

    var duckAIEntrySource: AIChatEntryPointSource? {
        didSet { isDuckAIEntrySourceAwaitingPageLoad = duckAIEntrySource != nil }
    }

    /// True between a door stamping `duckAIEntrySource` and the next page load, which takes it.
    private var isDuckAIEntrySourceAwaitingPageLoad = false

    /// A load that failed before committing leaves its door unused.
    func discardDuckAIEntrySourceAwaitingPageLoad() {
        isDuckAIEntrySourceAwaitingPageLoad = false
    }

    /// The door stamped for the page now loading, if any. Each stamp attributes one page load only.
    func takeDuckAIEntrySourceForPageLoad() -> AIChatEntryPointSource? {
        defer { isDuckAIEntrySourceAwaitingPageLoad = false }
        return isDuckAIEntrySourceAwaitingPageLoad ? duckAIEntrySource : nil
    }

    /// Type of tab: web or AI Chat, derived from the current URL
    var type: TabType {
        guard let link else { return .web }
        if link.url.isDuckAIURL(debugSettings: aichatDebugSettings) {
            return .aiChat
        } else if link.url.isDuckDuckGoSearch {
            return .serp
        }
        return .web
    }
    
    private let aichatDebugSettings: AIChatDebugSettingsHandling

    public init(uid: String? = nil,
                link: Link? = nil,
                viewed: Bool = false,
                desktop: Bool = AppWidthObserver.shared.isLargeWidth,
                lastViewedDate: Date? = nil,
                daxEasterEggLogoURL: String? = nil,
                contextualChatURL: String? = nil,
                supportsTabHistory: Bool = true,
                fireTab: Bool,
                isExternalLaunch: Bool = false,
                shouldSuppressTrackerAnimationOnFirstLoad: Bool = false,
                unifiedInputState: UnifiedInputTabState = UnifiedInputTabState(),
                duckAIEntrySource: AIChatEntryPointSource? = nil,
                aichatDebugSettings: AIChatDebugSettingsHandling = AIChatDebugSettings()) {
        self.uid = uid ?? UUID().uuidString
        self.link = link
        self.viewed = viewed
        self.isDesktop = desktop
        self.lastViewedDate = lastViewedDate
        self.daxEasterEggLogoURL = daxEasterEggLogoURL
        self.contextualChatURL = contextualChatURL
        self.supportsTabHistory = supportsTabHistory
        self.fireTab = fireTab
        self.isExternalLaunch = isExternalLaunch
        self.shouldSuppressTrackerAnimationOnFirstLoad = shouldSuppressTrackerAnimationOnFirstLoad
        self.unifiedInputState = unifiedInputState
        self.duckAIEntrySource = duckAIEntrySource
        self.aichatDebugSettings = aichatDebugSettings
    }

    public convenience required init?(coder decoder: NSCoder) {
        let uid = decoder.decodeObject(forKey: NSCodingKeys.uid) as? String
        let link = decoder.decodeObject(forKey: NSCodingKeys.link) as? Link
        let viewed = decoder.containsValue(forKey: NSCodingKeys.viewed) ? decoder.decodeBool(forKey: NSCodingKeys.viewed) : true
        let desktop = decoder.containsValue(forKey: NSCodingKeys.desktop) ? decoder.decodeBool(forKey: NSCodingKeys.desktop) : false
        let lastViewedDate = decoder.containsValue(forKey: NSCodingKeys.lastViewedDate) ? decoder.decodeObject(forKey: NSCodingKeys.lastViewedDate) as? Date : nil
        let daxEasterEggLogoURL = decoder.decodeObject(forKey: NSCodingKeys.daxEasterEggLogoURL) as? String
        let contextualChatURL = decoder.decodeObject(forKey: NSCodingKeys.contextualChatURL) as? String
        // Legacy tabs created before tab history tracking will not have this key, so default to false
        let supportsTabHistory = decoder.containsValue(forKey: NSCodingKeys.supportsTabHistory) ? decoder.decodeBool(forKey: NSCodingKeys.supportsTabHistory) : false
        let fireTab = decoder.containsValue(forKey: NSCodingKeys.fireTab) ? decoder.decodeBool(forKey: NSCodingKeys.fireTab) : false
        // External launch flags are transient and always reset to false on decode
        let isExternalLaunch = false
        let shouldSuppressTrackerAnimationOnFirstLoad = false
        let selectedModelID = decoder.decodeObject(forKey: NSCodingKeys.selectedModelID) as? String
        let selectedReasoningModeRaw = decoder.decodeObject(forKey: NSCodingKeys.selectedReasoningMode) as? String
        let selectedReasoningMode = selectedReasoningModeRaw.flatMap(AIChatReasoningMode.init(rawValue:))
        let selectedToolRaw = decoder.decodeObject(forKey: NSCodingKeys.selectedTool) as? String
        let selectedTool = selectedToolRaw.flatMap(AIChatRAGTool.init(rawValue:))
        let unifiedInputState = UnifiedInputTabState(
            selectedModelID: selectedModelID,
            selectedReasoningMode: selectedReasoningMode,
            selectedTool: selectedTool
        )
        let duckAIEntrySourceRaw = decoder.decodeObject(forKey: NSCodingKeys.duckAIEntrySource) as? String
        let duckAIEntrySource = duckAIEntrySourceRaw.flatMap(AIChatEntryPointSource.init(rawValue:))

        Logger.daxEasterEgg.debug("Tab decode - Restoring logo URL: \(daxEasterEggLogoURL ?? "nil") for tab [\(uid ?? "no-uid")]")

        self.init(uid: uid, link: link, viewed: viewed, desktop: desktop, lastViewedDate: lastViewedDate, daxEasterEggLogoURL: daxEasterEggLogoURL, contextualChatURL: contextualChatURL, supportsTabHistory: supportsTabHistory, fireTab: fireTab, isExternalLaunch: isExternalLaunch, shouldSuppressTrackerAnimationOnFirstLoad: shouldSuppressTrackerAnimationOnFirstLoad, unifiedInputState: unifiedInputState, duckAIEntrySource: duckAIEntrySource)
        hasPendingSessionRestoration = true
        if decoder.containsValue(forKey: NSCodingKeys.linkPreviewDomains) {
            linkPreviewDomains = Set(decoder.decodeObject(forKey: NSCodingKeys.linkPreviewDomains) as? [String] ?? [])
        }
    }

    /// Ends session-restoration attribution for this tab, once a restoring navigation has committed.
    func clearPendingSessionRestoration() {
        hasPendingSessionRestoration = false
    }

    public func encode(with coder: NSCoder) {
        Logger.daxEasterEgg.debug("Tab encode - Saving logo URL: \(self.daxEasterEggLogoURL ?? "nil") for tab [\(self.uid)]")

        coder.encode(uid, forKey: NSCodingKeys.uid)
        coder.encode(Array(linkPreviewDomains), forKey: NSCodingKeys.linkPreviewDomains)
        coder.encode(restorableLink, forKey: NSCodingKeys.link)
        coder.encode(viewed, forKey: NSCodingKeys.viewed)
        coder.encode(isDesktop, forKey: NSCodingKeys.desktop)
        coder.encode(lastViewedDate, forKey: NSCodingKeys.lastViewedDate)
        coder.encode(daxEasterEggLogoURL, forKey: NSCodingKeys.daxEasterEggLogoURL)
        coder.encode(contextualChatURL, forKey: NSCodingKeys.contextualChatURL)
        coder.encode(supportsTabHistory, forKey: NSCodingKeys.supportsTabHistory)
        coder.encode(fireTab, forKey: NSCodingKeys.fireTab)
        coder.encode(unifiedInputState.selectedModelID, forKey: NSCodingKeys.selectedModelID)
        coder.encode(unifiedInputState.selectedReasoningMode?.rawValue, forKey: NSCodingKeys.selectedReasoningMode)
        coder.encode(unifiedInputState.selectedTool?.rawValue, forKey: NSCodingKeys.selectedTool)
        coder.encode(duckAIEntrySource?.rawValue, forKey: NSCodingKeys.duckAIEntrySource)
        // Note: isExternalLaunch and shouldSuppressTrackerAnimationOnFirstLoad are not encoded as they are transient flags
        // Note: type is not encoded as it's now a computed property based on the link URL
    }

    private var restorableLink: Link? {
        guard let link else { return nil }
        if link.url.isFileURL, externalPDF != nil || externalPDFSessionBookmark != nil {
            return nil
        }
        return link
    }

    /// Returns a frozen deep copy containing only the fields that are persisted via NSCoding.
    func archivalSnapshot() -> Tab {
        let snapshot = Tab(uid: uid,
                           link: restorableLink?.copy() as? Link,
                           viewed: viewed,
                           desktop: isDesktop,
                           lastViewedDate: lastViewedDate,
                           daxEasterEggLogoURL: daxEasterEggLogoURL,
                           contextualChatURL: contextualChatURL,
                           supportsTabHistory: supportsTabHistory,
                           fireTab: fireTab,
                           unifiedInputState: unifiedInputState,
                           duckAIEntrySource: duckAIEntrySource)
        snapshot.linkPreviewDomains = linkPreviewDomains
        return snapshot
    }

    func recordLinkPreviewDomain(for url: URL?) {
        guard let host = url?.host, linkPreviewDomains.insert(host).inserted else { return }
        notifyObservers()
    }

    public override func isEqual(_ other: Any?) -> Bool {
        guard let other = other as? Tab else { return false }
        return uid == other.uid
    }
    
    public override var hash: Int {
        return uid.hashValue
    }

    func toggleDesktopMode() {
        isDesktop = !isDesktop
    }
    
    func didUpdatePreview() {
        notifyObservers()
    }
    
    func didUpdateFavicon() {
        notifyObservers()
    }
    
    func addObserver(_ observer: TabObserver) {
        guard indexOf(observer) == nil else { return }
        observersHolder.append(WeaklyHeldTabObserver(observer: observer))
    }
    
    func removeObserver(_ observer: TabObserver) {
        guard let index = indexOf(observer) else { return }
        observersHolder.remove(at: index)
    }
    
    private func indexOf(_ observer: TabObserver) -> Int? {
        pruneHolders()
        return observersHolder.firstIndex(where: { $0.observer === observer })
    }
    
    private func notifyObservers() {
        observersHolder.forEach { $0.observer?.didChange(tab: self) }
        pruneHolders()
    }

    private func pruneHolders() {
        observersHolder = observersHolder.filter { $0.observer != nil }
    }

}

extension Tab: UnifiedInputTabStateProviding {}

// MARK: - URL+AIChat Debug Support

private extension URL {
    /// Returns `true` if the URL is a Duck AI URL or matches the custom debug domain.
    ///
    /// - Matching is based on the host only, not the full URL.
    /// - If `debugSettings.customURL` is `nil`, empty, or invalid, returns the standard `isDuckAIURL` result.
    func isDuckAIURL(debugSettings: AIChatDebugSettingsHandling) -> Bool {
        if isDuckAIURL { return true }
        guard let customURLString = debugSettings.customURL,
              !customURLString.isEmpty,
              let customURL = URL(string: customURLString),
              let customHost = customURL.host,
              let host = self.host else { return false }
        return host.lowercased() == customHost.lowercased()
    }
}
