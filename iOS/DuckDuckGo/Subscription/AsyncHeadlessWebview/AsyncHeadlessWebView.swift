//
//  AsyncHeadlessWebView.swift
//  DuckDuckGo
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import WebKit
import UserScript
import SwiftUI
import DesignResourcesKit
import Common
import Core
import PrivacyConfig

///
/// Setting for AsyncHeadlessWebView
///
/// Provide `userScriptsDependencies` if WebView is supposed to block trackers, otherwise pass nil
///
struct AsyncHeadlessWebViewSettings {
    let bounces: Bool
    let javascriptEnabled: Bool
    let allowedDomains: [String]?
    let reportsHTTPErrors: Bool
    let userScriptsDependencies: DefaultScriptSourceProvider.Dependencies?
    let featureFlagger: FeatureFlagger

    init(bounces: Bool = true,
         javascriptEnabled: Bool = true,
         allowedDomains: [String]? = nil,
         reportsHTTPErrors: Bool = false,
         userScriptsDependencies: DefaultScriptSourceProvider.Dependencies?,
         featureFlagger: FeatureFlagger) {
        self.bounces = bounces
        self.javascriptEnabled = javascriptEnabled
        self.allowedDomains = allowedDomains
        self.reportsHTTPErrors = reportsHTTPErrors
        self.userScriptsDependencies = userScriptsDependencies
        self.featureFlagger = featureFlagger
    }

    private static let maxAdditionalDomains = 20

    internal static func makeAllowedDomains(baseURL: URL, isInternalUser: Bool, additionalDomains: [String]) -> [String] {
        let duoAuthenticationDomains = ["duckduckgo.com", "duosecurity.com", "login.microsoftonline.com"]
        var allowedDomains = Set<String>()

        // Allow navigation to baseURLs domain
        allowedDomains.insert(baseURL.host ?? "duckduckgo.com")

        // Allow Stripe (checkout and billing)
        allowedDomains.insert("checkout.stripe.com")
        allowedDomains.insert("billing.stripe.com")
        allowedDomains.insert("js.stripe.com")

        // For internal user allow these domains as required for DUO based authentication flow
        if isInternalUser {
            allowedDomains.formUnion(duoAuthenticationDomains)
        }

        allowedDomains.formUnion(validHostnames(from: additionalDomains))

        assert(!allowedDomains.isEmpty, "Allowed domains should not be empty.")
        return Array(allowedDomains)
    }

    private static func validHostnames(from domains: [String]) -> [String] {
        var seen = Set<String>()
        let hostnames = domains
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { isPlainHostname($0) && isRegistrable($0) && seen.insert($0).inserted }
        return Array(hostnames.prefix(maxAdditionalDomains))
    }

    private static func isPlainHostname(_ host: String) -> Bool {
        let hyphen = UInt8(ascii: "-")
        let labels = host.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        let isASCIIDigit: (UInt8) -> Bool = { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        let isASCIILetter: (UInt8) -> Bool = { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }
        guard labels.count >= 2, !labels.allSatisfy({ $0.allSatisfy(isASCIIDigit) }) else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.first != hyphen && label.last != hyphen
                && label.allSatisfy { isASCIILetter($0) || isASCIIDigit($0) || $0 == hyphen }
        }
    }

    private static func isRegistrable(_ host: String) -> Bool {
        TLD().eTLDplus1(host) != nil
    }
}

struct AsyncHeadlessWebView: View {
    @StateObject var viewModel: AsyncHeadlessWebViewViewModel

    var body: some View {
        GeometryReader { geometry in
            HeadlessWebView(
                userScript: viewModel.userScript,
                subFeature: viewModel.subFeature,
                settings: viewModel.settings,
                onScroll: { newPosition in
                    viewModel.updateScrollPosition(newPosition)
                },
                onURLChange: { newURL in
                    viewModel.url = newURL
                },
                onCanGoBack: { value in
                    viewModel.canGoBack = value
                },
                onCanGoForward: { value in
                    viewModel.canGoForward = value
                },
                onContentType: { value in
                    viewModel.contentType = value
                },
                onNavigationError: { value in
                    viewModel.navigationError = value
                },
                navigationCoordinator: viewModel.navigationCoordinator
            )
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}
