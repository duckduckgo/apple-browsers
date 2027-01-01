//
//  SelectionToolsTabExtension.swift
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
import BrowserServicesKit
import Combine
import DDGNavigation
import Foundation
import WebKit

/// Keeps a tab's reported selection, so the toolbar can come back for it when the tab is selected again, and tells the
/// tab's page when the selection tools change.
@MainActor
final class SelectionToolsTabExtension {

    private(set) var selection: SelectionToolbarSelection?
    var toolbarHiddenForTab: Bool?
    var countedSelection: SelectionToolbarSelection?
    var dismissedSelectionID: Int?
    /// The counted selection the page last cleared. Only the page's next report tells whether the user cleared it.
    private var countedBeforeClear: SelectionToolbarSelection?
    private let eventSubject = PassthroughSubject<SelectionToolsEvent, Never>()
    private weak var webView: WKWebView?
    private weak var subfeature: SelectionToolsSubfeature?
    private var isDuckAITab = false
    private var cancellables = Set<AnyCancellable>()

    init(subfeaturePublisher: some Publisher<SelectionToolsSubfeature?, Never>,
         availabilityPublisher: some Publisher<SelectionToolsAvailability, Never>,
         contentPublisher: some Publisher<Tab.TabContent, Never>,
         webViewPublisher: some Publisher<WKWebView, Never>) {
        webViewPublisher
            .sink { [weak self] in self?.webView = $0 }
            .store(in: &cancellables)

        // Duck.ai asks about text its own way. The page's own-site check misses Duck.ai at a custom debug URL.
        contentPublisher
            .map { content -> Bool in if case .aiChat = content { true } else { false } }
            .sink { [weak self] in self?.isDuckAITab = $0 }
            .store(in: &cancellables)

        // User scripts are rebuilt when the tools change, so reports follow the tab's current subfeature.
        // They arrive on the main actor.
        subfeaturePublisher
            .handleEvents(receiveOutput: { [weak self] in self?.subfeature = $0 })
            .map { subfeature -> AnyPublisher<SelectionToolsEvent, Never> in
                subfeature?.eventPublisher ?? Empty().eraseToAnyPublisher()
            }
            .switchToLatest()
            .sink { [weak self] in self?.handle($0) }
            .store(in: &cancellables)

        // The page starts with the availability its injected config gave it, so only later changes are news to it.
        // Subscribed once for the tab, not once per subfeature: a rebuild swapping the subfeature in mid-change would
        // otherwise skip the change as the new subscription's first value.
        availabilityPublisher
            .dropFirst()
            .sink { [weak self] in self?.availabilityDidChange(to: $0) }
            .store(in: &cancellables)
    }

    private func handle(_ event: SelectionToolsEvent) {
        guard !isDuckAITab else { return }
        switch event {
        case .toolbarRequested(let selection, let forContextMenu):
            // A right-click makes the page clear the selection just before the context menu reports it again. The
            // toolbar that comes back after the menu is then the same showing, not a new one.
            if forContextMenu, let counted = countedBeforeClear, counted.offersSame(as: selection) {
                countedSelection = counted
            }
            countedBeforeClear = nil
            self.selection = selection
        case .moved(let rect, let devicePixelRatio, _):
            selection = selection?.moved(to: rect, devicePixelRatio: devicePixelRatio)
        case .cleared:
            selection = nil
            toolbarHiddenForTab = nil
            if let countedSelection {
                countedBeforeClear = countedSelection
            }
            countedSelection = nil
        case .menuActionsReported, .dismissed:
            break
        }
        eventSubject.send(event)
    }

    private func availabilityDidChange(to availability: SelectionToolsAvailability) {
        if let webView, let subfeature {
            subfeature.pushConfig(into: webView)
        }
        if availability != .toolbar {
            clearSelection()
        }
    }

    private func clearSelection() {
        toolbarHiddenForTab = nil
        countedSelection = nil
        countedBeforeClear = nil
        dismissedSelectionID = nil
        guard selection != nil else { return }
        selection = nil
        eventSubject.send(.cleared)
    }
}

extension SelectionToolsTabExtension {

    func dismissToolbar(forSelectionID selectionID: Int?) {
        dismissedSelectionID = selectionID
        toolbarHiddenForTab = nil
        eventSubject.send(.dismissed)
    }
}

extension SelectionToolsTabExtension: NavigationResponder {

    /// A new document replaced the page that reported the selection. Same-document navigations don't commit, and a
    /// navigation that never commits (a download, a 204, a stop) leaves the page and its selection in place.
    func didCommit(_ navigation: Navigation) {
        clearSelection()
    }
}

protocol SelectionToolsTabExtensionProtocol: AnyObject, NavigationResponder {
    /// The selection the page last reported, where it last was.
    var selection: SelectionToolbarSelection? { get }
    /// The toolbar the tab hid when another tab took over: whether it was collapsed, to come back as it was. `nil` when
    /// none was showing.
    var toolbarHiddenForTab: Bool? { get set }
    /// The selection the toolbar was last counted as shown for, so coming back to it isn't counted again. `nil` once
    /// it's gone.
    var countedSelection: SelectionToolbarSelection? { get set }
    /// The page's id for the selection the user closed the toolbar on, which keeps it hidden for that selection. Outlives
    /// the page clearing the selection: the page does so on any click, even one that keeps the selection. `nil` once a
    /// new document commits, since each counts its ids afresh, or the toolbar is turned off.
    var dismissedSelectionID: Int? { get set }
    var eventPublisher: AnyPublisher<SelectionToolsEvent, Never> { get }
    /// Keeps the toolbar hidden for the selection the user closed it on, in every window showing the tab.
    func dismissToolbar(forSelectionID selectionID: Int?)
}

extension SelectionToolsTabExtension: SelectionToolsTabExtensionProtocol, TabExtension {
    typealias PublicProtocol = SelectionToolsTabExtensionProtocol
    nonisolated func getPublicProtocol() -> PublicProtocol { self }

    var eventPublisher: AnyPublisher<SelectionToolsEvent, Never> {
        eventSubject.eraseToAnyPublisher()
    }
}

extension TabExtensions {
    var selectionTools: SelectionToolsTabExtensionProtocol? {
        resolve(SelectionToolsTabExtension.self)
    }
}
