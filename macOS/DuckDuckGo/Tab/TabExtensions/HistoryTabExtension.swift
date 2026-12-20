//
//  HistoryTabExtension.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import BrowserServicesKit
import Combine
import CombineExtensions
import Common
import ConcurrencyExtensions
import ContentBlocking
import Foundation
import FoundationExtensions
import History
import HistoryView
import DDGNavigation
import WebKit

protocol HistoryUserScriptProvider {
    @MainActor var historyViewUserScript: HistoryViewUserScript { get }
}
extension UserScripts: HistoryUserScriptProvider {}

final class HistoryTabExtension: NSObject {

    private let historyCoordinating: HistoryCoordinating
    private let isCapturingHistory: Bool

    @MainActor
    private(set) var localHistory: [Visit] {
        get {
            loadRestoredLocalHistoryIfNeeded()
            return _localHistory
        }
        set {
            _localHistory = newValue
        }
    }

    // swiftlint:disable:next identifier_name
    private(set) var _localHistory = [Visit]()

    // Used to identify visits of the tab from previous app sessions
    private var localHistoryIDs = [Visit.ID]()

    private var cancellables = Set<AnyCancellable>()

    private var url: URL? {
        willSet {
            guard let oldValue = url else { return }
            MainActor.assumeMainThread {
                historyCoordinating.commitChanges(url: oldValue)
            }
        }
        didSet {
            visitState = .expected
        }
    }

    private weak var historyViewUserScript: HistoryViewUserScript?

    private weak var webView: WKWebView? {
        didSet {
            historyViewUserScript?.webView = webView
        }
    }

    private enum VisitState {
        case expected
        case added
    }
    private var visitState: VisitState = .expected

    init(isCapturingHistory: Bool,
         historyCoordinating: HistoryCoordinating,
         trackersPublisher: some Publisher<DetectedTracker, Never>,
         urlPublisher: some Publisher<URL?, Never>,
         titlePublisher: some Publisher<String?, Never>,
         scriptsPublisher: some Publisher<some HistoryUserScriptProvider, Never>,
         webViewPublisher: some Publisher<WKWebView, Never>) {

        self.historyCoordinating = historyCoordinating
        self.isCapturingHistory = isCapturingHistory
        super.init()

        trackersPublisher.sink { [weak self] tracker in
            guard let self,
                  let url = URL(string: tracker.request.pageUrl) else { return }

            MainActor.assumeMainThread {
                switch tracker.type {
                case .tracker:
                    self.historyCoordinating.addDetectedTracker(tracker.request, on: url)
                case .trackerWithSurrogate:
                    // `surrogateInjected` is always paired with `resourceObserved` (the `.tracker`
                    // case above) for the same URL by the TrackerProtection subfeature, so counting
                    // it again here would double-count `numberOfTrackersBlocked`.
                    break
                case .thirdPartyRequest:
                    break
                }
            }
        }.store(in: &cancellables)

        urlPublisher
            .assign(to: \.url, onWeaklyHeld: self)
            .store(in: &cancellables)

        titlePublisher
            .sink { [weak self] title in
                guard let self,
                      let title else { return }
                MainActor.assumeMainThread {
                    self.updateVisitTitle(title)
                }
            }
            .store(in: &cancellables)

        scriptsPublisher.sink { [weak self] scripts in
            Task { @MainActor in
                self?.historyViewUserScript = scripts.historyViewUserScript
                self?.historyViewUserScript?.webView = self?.webView
            }
        }.store(in: &cancellables)

        webViewPublisher.sink { [weak self] webView in
            self?.webView = webView
        }.store(in: &cancellables)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(applicationWillTerminate(_:)),
                                               name: NSApplication.willTerminateNotification,
                                               object: nil)
    }

    @MainActor
    private func addVisit() {
        guard isCapturingHistory else { return }

        guard let url else {
            assertionFailure("HistoryTabExtension.state.currentUrl not set")
            return
        }

        // Add to global history
        if let visit = historyCoordinating.addVisit(of: url) {
            // Add to local history
            localHistory.append(visit)
        }

        self.visitState = .added
    }

    @MainActor
    private func updateVisitTitle(_ title: String) {
        guard isCapturingHistory else { return }

        guard let url else { return }
        historyCoordinating.updateTitleIfNeeded(title: title, url: url)
    }

    private func commitBeforeClosing() {
        guard isCapturingHistory else { return }

        guard let url else { return }
        DispatchQueue.main.asyncOrNow { [historyCoordinating] in
            historyCoordinating.commitChanges(url: url)
        }
    }

    @MainActor
    private func loadRestoredLocalHistoryIfNeeded() {
        if !localHistoryIDs.isEmpty {
            _localHistory.append(contentsOf: historyCoordinating.visits(matching: localHistoryIDs))
            localHistoryIDs = []
        }
    }

    @MainActor
    func clearNavigationHistory(keepingCurrent: Bool) {
        var indicesToRemove = localHistory.indices
        if keepingCurrent,
           let lastVisit = localHistory.last, lastVisit.historyEntry?.url == self.url {
            indicesToRemove.removeLast()
        }
        if !indicesToRemove.isEmpty {
            localHistory.removeSubrange(indicesToRemove)
        }
    }

    @objc private func applicationWillTerminate(_: Notification) {
        commitBeforeClosing()
    }

    deinit {
        commitBeforeClosing()
    }

}

extension HistoryTabExtension: NSCodingExtension {

    private enum NSSecureCodingKeys {
        static let visitedDomains = "visitedDomains"
    }

    func awakeAfter(using decoder: NSCoder) {
        localHistoryIDs = decoder.decodeObject(of: [NSArray.self, NSURL.self], forKey: NSSecureCodingKeys.visitedDomains) as? [URL] ?? []
    }

    func encode(using coder: NSCoder) {
        MainActor.assumeMainThread {
            let ids = localHistory.compactMap { $0.identifier }
            coder.encode(ids, forKey: NSSecureCodingKeys.visitedDomains)
        }
    }

}

extension HistoryCoordinating {

    /// Resolves Visit objects from persisted identifiers by looking them up in global history.
    @MainActor
    func visits(matching ids: [Visit.ID]) -> [Visit] {
        ids.compactMap { id in
            allHistoryVisits?.first(where: { $0.identifier == id })
        }
    }

    @MainActor
    func addDetectedTracker(_ tracker: DetectedRequest, on url: URL) {
        trackerFound(on: url)

        guard tracker.isBlocked,
              let entityName = tracker.entityName else { return }

        addBlockedTracker(entityName: entityName, on: url)
    }

}

extension HistoryTabExtension: NavigationResponder {

    func decidePolicy(for navigationAction: NavigationAction, preferences: inout NavigationPreferences) async -> NavigationActionPolicy? {
        let unknownSource = !navigationAction.sourceFrame.url.isDuckURLScheme && !navigationAction.sourceFrame.url.isEmpty
        let isSpecialURL = navigationAction.url.isHistory || navigationAction.url.isNTP
        let isAllowedNavigationType: Bool = {
            switch navigationAction.navigationType {
            case .backForward, .custom:
                return true
            default:
                return false
            }
        }()
        let shouldBeCancelled = !isAllowedNavigationType && isSpecialURL && unknownSource

        if shouldBeCancelled {
            return .cancel
        }

        return .next
    }

    @MainActor
    func didCommit(_ navigation: Navigation) {
        guard navigation.url == self.url,
              navigation.url.isHypertextURL,
              navigation.navigationAction.navigationType != .alternateHtmlLoad, // should not be loading error page
              case .expected = visitState else { return }

        guard !navigation.navigationAction.navigationType.isBackForward else {
            // mark navigation visit as already added to ignore possible next same-document navigations
            self.visitState = .added
            return
        }

        addVisit()
    }

    func navigation(_ navigation: Navigation, didSameDocumentNavigationOf navigationType: WKSameDocumentNavigationType) {
        if navigation.isCurrent, [.sessionStatePush, .anchorNavigation].contains(navigationType) {
            self.url = navigation.navigationAction.url
            addVisit()
        }
    }

    @MainActor
    func navigation(_ navigation: Navigation, didFailWith error: WKError) {
        switch error {
        case URLError.notConnectedToInternet,
             URLError.networkConnectionLost:
            guard let failingUrl = error.failingUrl else { return }
            historyCoordinating.markFailedToLoadUrl(failingUrl)

        default: break
        }
    }
}

protocol HistoryExtensionProtocol: AnyObject, NavigationResponder {
    var localHistory: [Visit] { get }
    func clearNavigationHistory(keepingCurrent: Bool)
    func restoreLocalHistoryIDs(_ urls: [URL])
}

extension HistoryTabExtension: HistoryExtensionProtocol, TabExtension {
    func getPublicProtocol() -> HistoryExtensionProtocol { self }

    /// Seed visited-domain IDs from an unloaded tab's persisted state.
    /// Same data that `awakeAfter(using:)` would set from an NSCoder.
    func restoreLocalHistoryIDs(_ urls: [URL]) {
        localHistoryIDs = urls
    }
}

extension TabExtensions {
    var history: HistoryExtensionProtocol? { resolve(HistoryTabExtension.self) }
}

extension Tab {

    var localHistory: [Visit] {
        self.history?.localHistory ?? []
    }

    var localHistoryDomains: Set<String> {
        // "Ask about page" on a link reads pages with the tab's session but records no visit.
        var localHistoryDomains = self.pageContext?.linkedPageDomains ?? []
        for visit in localHistory {
            if let host = visit.historyEntry?.url.host {
                localHistoryDomains.insert(host)
            }
        }
        return localHistoryDomains
    }

}
