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
            return offersGames && OfflineGame.isOffline(error) ? html.addingOfflineGameCard() : html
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

    /// Adds the games link under the error description. It opens the games list in this tab.
    func addingOfflineGameCard() -> String {
        guard let card = String.offlineGamesCard else { return self }
        let script = """
        <script>
        window.daxPlay = function() { location.href = '\(OfflineGame.indexURL.absoluteString)'; };
        </script>
        """
        return replacingOccurrences(of: "</body>", with: card + script + "</body>")
    }

    /// games-card.html with its text filled in. Its link calls `window.daxPlay()`.
    static var offlineGamesCard: String? {
        guard let url = Bundle.main.url(forResource: "games-card", withExtension: "html"),
              let html = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return html
            .replacingOccurrences(of: "$GAMES_PLAY$", with: UserText.offlineGamesCardPlay.escapedUnicodeHtmlString(), options: .literal)
            .replacingOccurrences(of: "$GAMES_FONT$", with: offlineGamesPixelFontStyle ?? "", options: .literal)
            .replacingOccurrences(of: "$GAMES_DAX$", with: offlineGamesDaxImage ?? "", options: .literal)
    }

    private static var offlineGamesDaxImage: String? {
        guard let url = OfflineGamesFont.daxImageURL, let image = try? Data(contentsOf: url) else { return nil }
        return "<img src=\"data:image/png;base64,\(image.base64EncodedString())\" alt=\"\">"
    }

    /// Sets the link in the games' pixel font, when the font has every character of the link's text.
    private static var offlineGamesPixelFontStyle: String? {
        guard OfflineGamesFont.font(ofSize: 16, drawing: UserText.offlineGamesCardPlay) != nil,
              let url = OfflineGamesFont.woff2URL,
              let font = try? Data(contentsOf: url) else { return nil }
        return """
        @font-face { font-family: "Dax Pixel"; src: url(data:font/woff2;base64,\(font.base64EncodedString())); }
        .dax-games-link { font: 16px "Dax Pixel", -apple-system, system-ui, sans-serif; }
        """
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
