//
//  SelectionToolsSubfeature.swift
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
import Common
import DDGNavigation
import UserScript
import WebKit

/// Native side of the content-scope-scripts `selectionTools` feature, which runs in the isolated world of the top
/// frame. It picks the actions that fit the selections the page reports and relays where the selection is.
///
/// The script reads a DOM the page controls, so nothing here trusts a report: it only says what was selected, and
/// native alone decides what to offer for it.
final class SelectionToolsSubfeature: NSObject, Subfeature {

    let messageOriginPolicy: MessageOriginPolicy = .all
    /// Selections in frames aren't offered the tools, and the page's URL wouldn't describe them.
    let messageFramePolicy: MessageFramePolicy = .mainFrame
    let featureName = SelectionToolsMessage.featureName

    weak var broker: UserScriptMessageBroker?

    var eventPublisher: AnyPublisher<SelectionToolsEvent, Never> {
        eventSubject.eraseToAnyPublisher()
    }

    /// The page starts with the availability its injected config gave it, so only later changes are news to it.
    var availabilityChanges: AnyPublisher<SelectionToolsAvailability, Never> {
        configs.availabilityPublisher.dropFirst().eraseToAnyPublisher()
    }

    private let eventSubject = PassthroughSubject<SelectionToolsEvent, Never>()
    private let configs: SelectionToolsConfigs
    private let skillActions: SelectionSkillActions

    init(configs: SelectionToolsConfigs, skillActions: SelectionSkillActions) {
        self.configs = configs
        self.skillActions = skillActions
    }

    func with(broker: UserScriptMessageBroker) {
        self.broker = broker
    }

    func handler(forMethodNamed methodName: String) -> Subfeature.Handler? {
        guard let message = SelectionToolsMessage(rawValue: methodName) else { return nil }
        return { [weak self] in try await self?.receive(message, params: $0, original: $1) }
    }

    /// Tells the page at the web view's URL what the tools may do there now.
    @MainActor
    @discardableResult
    func pushConfig(into webView: WKWebView) -> SelectionToolsPageConfig {
        let config = configs.availability(for: webView.url).pageConfig
        broker?.push(method: SelectionToolsMessage.configChanged, params: config, for: self, into: webView)
        return config
    }

    @MainActor
    private func receive(_ message: SelectionToolsMessage, params: Any, original: WKScriptMessage) async throws -> Encodable? {
        events(for: message, params: params, pageURL: original.frameInfo.safeRequest?.url).forEach(eventSubject.send)
        return nil
    }

    func events(for message: SelectionToolsMessage, params: Any, pageURL: URL?) -> [SelectionToolsEvent] {
        let availability = configs.availability(for: pageURL)

        switch message {
        case .selectionChanged:
            // A page that hasn't heard the toolbar was turned off yet must not bring it back.
            guard availability == .toolbar,
                  let report: SelectionReport = DecodableHelper.decode(from: params),
                  let selection = toolbarSelection(for: report, pageURL: pageURL) else {
                return []
            }
            return [.toolbarRequested(selection, forContextMenu: false)]

        case .contextMenuOpened:
            // The menu's Duck.ai items keep working with the toolbar hidden.
            guard availability != .unavailable, let report: SelectionReport = DecodableHelper.decode(from: params) else { return [] }
            let hasSelection = !report.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            var events: [SelectionToolsEvent] = [.menuActionsReported(SelectionMenuActionsReport(
                text: report.text,
                sourceLanguage: report.language,
                actions: hasSelection ? skillActions.actions(for: facts(of: report)) : [],
                selectionType: report.selectionType,
                selectedTextKey: report.selectedTextKey
            ))]
            // The toolbar comes back for the selection, collapsed, once the menu closes.
            if availability == .toolbar, let selection = toolbarSelection(for: report, pageURL: pageURL) {
                events.append(.toolbarRequested(selection, forContextMenu: true))
            }
            return events

        case .selectionMoved:
            guard let moved: SelectionMovedReport = DecodableHelper.decode(from: params) else { return [] }
            return [.moved(moved.rect, devicePixelRatio: moved.devicePixelRatio, occluded: moved.occluded)]

        case .selectionCleared:
            return [.cleared]
        }
    }

    /// `nil` for a report no toolbar can show for: no text, or nowhere to put it.
    private func toolbarSelection(for report: SelectionReport, pageURL: URL?) -> SelectionToolbarSelection? {
        guard !report.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let rect = report.rect,
              let devicePixelRatio = report.devicePixelRatio else {
            return nil
        }
        return SelectionToolbarSelection(text: report.text,
                                         editable: report.editable,
                                         sourceLanguage: report.language,
                                         actions: skillActions.actions(for: facts(of: report)),
                                         rect: rect,
                                         devicePixelRatio: devicePixelRatio,
                                         maxVisibleActions: configs.config(for: pageURL).maxVisibleActions,
                                         selectionType: report.selectionType)
    }

    private func facts(of report: SelectionReport) -> SelectionFacts {
        SelectionFacts(text: report.text, editable: report.editable, selectionType: report.selectionType, language: report.language)
    }
}
