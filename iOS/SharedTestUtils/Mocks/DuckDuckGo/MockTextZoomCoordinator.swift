//
//  MockTextZoomCoordinator.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import Foundation
@testable import DuckDuckGo
import AppStatistics
import WebKit

class MockTextZoomCoordinator: TextZoomCoordinating {

    let isEnabled: Bool = true

    func textZoomLevel(forHost host: String?) -> TextZoomLevel {
        return .percent100
    }
    
    func set(textZoomLevel level: DuckDuckGo.TextZoomLevel, forHost host: String?) {
    }
    
    func onWebViewCreated(applyToWebView webView: WKWebView) {
    }
    
    func onNavigationCommitted(applyToWebView webView: WKWebView) {
    }
    
    func onTextZoomChange(applyToWebView webView: WKWebView) {
    }
    
    func showTextZoomEditor(inController controller: UIViewController, forWebView webView: WKWebView) {
    }
    
    func makeBrowsingMenuEntry(forLink: Link, inController controller: UIViewController, forWebView webView: WKWebView, useSmallIcon: Bool, percentageInDetail: Bool) -> BrowsingMenuEntry? {
        return nil
    }

    private(set) var resetTextZoomLevelsCallCount = 0
    private(set) var resetTextZoomLevelsExcludingDomainsArg: [String]?
    
    func resetTextZoomLevels(excludingDomains: [String]) {
        resetTextZoomLevelsCallCount += 1
        resetTextZoomLevelsExcludingDomainsArg = excludingDomains
    }

    private(set) var resetTextZoomLevelsForVisitedDomainsCallCount = 0
    private(set) var resetTextZoomLevelsForVisitedDomains: [String]?
    private(set) var resetTextZoomLevelsForVisitedExcludingDomains: [String]?

    func resetTextZoomLevels(forVisitedDomains domains: [String], excludingDomains: [String]) {
        resetTextZoomLevelsForVisitedDomainsCallCount += 1
        resetTextZoomLevelsForVisitedDomains = domains
        resetTextZoomLevelsForVisitedExcludingDomains = excludingDomains
    }

}

final class MockTextZoomCoordinatorProvider: TextZoomCoordinatorProviding {

    private var coordinators: [TextZoomContext: MockTextZoomCoordinator]

    var normalCoordinator: MockTextZoomCoordinator {
        coordinators[.normal]!
    }

    var fireCoordinator: MockTextZoomCoordinator {
        coordinators[.fireMode]!
    }

    init(normalCoordinator: MockTextZoomCoordinator = MockTextZoomCoordinator(),
         fireCoordinator: MockTextZoomCoordinator = MockTextZoomCoordinator()) {
        self.coordinators = [
            .normal: normalCoordinator,
            .fireMode: fireCoordinator
        ]
    }

    func coordinator(for context: TextZoomContext) -> TextZoomCoordinating {
        if let existing = coordinators[context] {
            return existing
        }
        let mock = MockTextZoomCoordinator()
        coordinators[context] = mock
        return mock
    }

}
