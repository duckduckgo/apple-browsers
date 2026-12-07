//
//  ErrorPageHTMLFactory.swift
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

import ContentScopeScripts
import Foundation
import MaliciousSiteProtection
import DDGNavigation
import OfflineGames
import PrivacyConfig
import SpecialErrorPages
import WebKit

enum ErrorPageHTMLFactory {

    /// `offersGames` adds the games card when the page failed for lack of a connection.
    static func html(for error: WKError, header: String? = nil, themeName: ThemeName, offersGames: Bool = false) -> String {
        buildHTML(for: error, header: header, offersGames: offersGames)
            .replaceThemePlaceholder(themeName: themeName)
    }
}

private extension ErrorPageHTMLFactory {

    static func buildHTML(for error: WKError, header: String?, offersGames: Bool) -> String {
        switch error as NSError {
        case is MaliciousSiteError:
            return SpecialErrorPageHTMLTemplate.htmlFromTemplate

        case is URLError where error.isServerCertificateUntrusted:
            return SpecialErrorPageHTMLTemplate.htmlFromTemplate

        default:
            let configuration: ErrorPageHTMLConfiguration? = error.isWebContentProcessTerminated ? .reportBrokenSite : nil
            let html = ErrorPageHTMLTemplate(error: WKError(_nsError: error as NSError),
                                             header: header ?? UserText.errorPageHeader,
                                             configuration: configuration)
                .makeHTMLFromTemplate()
            return offersGames && OfflineGame.isOffline(error) ? html.addingOfflineGameCard(failingURL: error.failingUrl) : html
        }
    }
}

private extension ErrorPageHTMLConfiguration {

    static let reportBrokenSite = ErrorPageHTMLConfiguration(
        linkText: UserText.sendFeedback,
        linkFunction: "function() { window.location.href = '\(URL.errorPageReportBrokenSite.absoluteString)'; }"
    )
}

private extension String {

    /// Adds the game card under the error description. Play opens the games list in this tab.
    /// `daxReload()` loads the failed site again (this page's own URL is duck://error);
    /// `daxNetwork()` is how the tab reports the connection, and reloads once it is back.
    func addingOfflineGameCard(failingURL: URL?) -> String {
        guard let card = OfflineGame.cardHTML else { return self }
        // JSONEncoder escapes "/" by default, so the URL cannot end this inline script.
        func literal(_ value: String) -> String? {
            (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) }
        }
        // Like Tab.reload(): only retry web URLs, never a javascript: one.
        let reload = failingURL.flatMap { $0.isHttp || $0.isHttps || $0.isDebugURLScheme ? literal($0.absoluteString) : nil }
            .map { "location.replace(\($0))" } ?? "location.reload()"
        let script = """
        <script>
        window.daxReload = function() { \(reload); };
        window.daxNetwork = function(online) { if (online) daxReload(); };
        window.daxPlay = function() { location.href = '\(OfflineGame.indexURL.absoluteString)'; };
        </script>
        """
        return replacingOccurrences(of: "</body>", with: card + script + "</body>")
    }

    func replaceThemePlaceholder(themeName: ThemeName) -> String {
        replacingOccurrences(of: "$THEME_VARIANT$", with: "\(themeName.rawValue)")
    }
}

extension WKError {

    var requiresSpecialErrorHTMLPage: Bool {
        _nsError is MaliciousSiteError || _nsError.isServerCertificateUntrusted
    }
}
