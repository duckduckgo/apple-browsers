//
//  WKWebViewConfigurationExtensions.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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
import Common
import FoundationExtensions
import Network
import PrivacyConfig
import UserScript
import WebExtensions
import WebKit

extension WKWebViewConfiguration {

    static var sharedVisitedLinkStore: WKVisitedLinkStoreWrapper?

    @MainActor
    func applyStandardConfiguration(featureFlagger: FeatureFlagger,
                                    contentBlocking: some ContentBlockingProtocol,
                                    burnerMode: BurnerMode,
                                    earlyAccessHandlers: [UserScript] = [],
                                    userContentController: UserContentController? = nil) {
        if case .burner(let websiteDataStore) = burnerMode {
            self.websiteDataStore = websiteDataStore
            // Fire Window: disable audio/video item info reporting to macOS Control Center / Lock Screen
            preferences[.mediaSessionEnabled] = false

        } else if let sharedVisitedLinkStore = Self.sharedVisitedLinkStore {
            // share visited link store between regular tabs
            self.visitedLinkStore = sharedVisitedLinkStore
        } else {
            // set shared object if not set yet
            Self.sharedVisitedLinkStore = self.visitedLinkStore
        }

        applyWebViewProxyIfNeeded()

        allowsAirPlayForMediaPlayback = true
        preferences.isElementFullscreenEnabled = true

        if !NSApp.isSandboxed {
            preferences[.allowsPictureInPictureMediaPlayback] = true
        }

        preferences[.developerExtrasEnabled] = true
        preferences[.backspaceKeyNavigationEnabled] = false
        preferences.javaScriptCanOpenWindowsAutomatically = true
        preferences.isFraudulentWebsiteWarningEnabled = false

        lazy var duckHandler = DuckURLSchemeHandler(featureFlagger: featureFlagger)
        if urlSchemeHandler(forURLScheme: URL.NavigationalScheme.duck.rawValue) == nil {
            setURLSchemeHandler(duckHandler, forURLScheme: URL.NavigationalScheme.duck.rawValue)
        }

        if featureFlagger.isFeatureOn(.debugURLScheme),
           urlSchemeHandler(forURLScheme: URL.debugURLScheme) == nil {
            setURLSchemeHandler(duckHandler, forURLScheme: URL.debugURLScheme)
        }

        if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
            attachWebExtensions(of: webExtensionManager)
        }

        self.userContentController = userContentController ?? UserContentController(assetsPublisher: contentBlocking.contentBlockingAssetsPublisher,
                                                                                    privacyConfigurationManager: contentBlocking.privacyConfigurationManager,
                                                                                    earlyAccessHandlers: earlyAccessHandlers)
        self.processPool.geolocationProvider = GeolocationProvider(processPool: self.processPool)
    }

    @MainActor
    private func applyWebViewProxyIfNeeded() {
        guard #available(macOS 14.0, *),
              let proxy = LaunchOptionsHandler().webViewProxy,
              let port = NWEndpoint.Port(rawValue: proxy.port) else {
            return
        }
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(proxy.host),
            port: port
        )
        websiteDataStore.proxyConfigurations = [
            ProxyConfiguration(socksv5Proxy: endpoint)
        ]
    }
}

extension WKPreferences {

#if SPARKLE_BUILD
    // WebKit also ships builds with no-op implementations of these selectors.
    static let supportsAdaptiveDarkMode: Bool = {
        let preferences = WKPreferences()
        preferences.adaptiveDarkModeEnabled = true
        return preferences.adaptiveDarkModeEnabled
    }()

    var adaptiveDarkModeEnabled: Bool {
        get {
            let key = "_axCustomColorModeEnabled"
            guard responds(to: NSSelectorFromString(key)) else { return false }
            return value(forKey: key) as? Bool ?? false
        }
        set {
            let selector = NSSelectorFromString("_setAXCustomColorModeEnabled:")
            guard responds(to: selector), let method = class_getInstanceMethod(type(of: self), selector) else { return }
            typealias Setter = @convention(c) (WKPreferences, ObjectiveC.Selector, ObjCBool) -> Void
            let setter = unsafeBitCast(method_getImplementation(method), to: Setter.self)
            setter(self, selector, ObjCBool(newValue))
        }
    }
#else
    static let supportsAdaptiveDarkMode = false
#endif

    // !!! Do not change the key names as they are directly mirrored into WKPreferences keys !!!
    enum Key: String {
        case allowsPictureInPictureMediaPlayback
        case mediaSessionEnabled
        case developerExtrasEnabled
        case backspaceKeyNavigationEnabled
        case fullScreenEnabled
    }

    subscript(_ key: Key, default defaultValue: Bool = false) -> Bool {
        get {
            value(forKey: key.rawValue) as? Bool ?? defaultValue
        }
        set {
            setValue(newValue, forKey: key.rawValue)
        }
    }

    // prevent crashing on undefined key
    open override func setValue(_ value: Any?, forUndefinedKey key: String) {
        assertionFailure("WKPreferences.setValueForUndefinedKey: \(key)")
    }

}
