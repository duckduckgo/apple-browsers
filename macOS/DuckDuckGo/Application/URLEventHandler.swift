//
//  URLEventHandler.swift
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import Common
import FoundationExtensions
import Foundation
import AppKit
import PixelKit
import Subscription
import NetworkProtectionUI
import VPNAppLauncher
import DataBrokerProtection_macOS
import DataBrokerProtectionCore
import os.log
import BrowserServicesKit

// @MainActor
final class URLEventHandler {

    @MainActor
    private static let vpnURLEventHandler = VPNURLEventHandler()

    private let handler: (URL) -> Void
    /// Looked up when a pixel fires: AppDelegate creates this handler before it sets up PixelKit.
    private let pixelFiring: () -> PixelFiring?

    private var didFinishLaunching = false
    private var urlsToOpen = [URL]()

    init(handler: ((URL) -> Void)? = nil, pixelFiring: @escaping @autoclosure () -> PixelFiring? = PixelKit.shared) {
        self.handler = handler ?? Self.openURL
        self.pixelFiring = pixelFiring

        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleUrlEvent(event:reply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    struct AppDidFinishLaunchingResult {
        let urlsToOpen: Int

        var willOpenWindows: Bool {
            urlsToOpen > 0
        }
    }
    func applicationDidFinishLaunching() -> AppDidFinishLaunchingResult {
        let result = AppDidFinishLaunchingResult(urlsToOpen: urlsToOpen.count)
        for url in urlsToOpen {
            DispatchQueue.main.async {
                self.handler(url)
            }
        }
        urlsToOpen = []

        didFinishLaunching = true
        return result
    }

    @objc func handleUrlEvent(event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let stringValue = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue else {
            Logger.general.error("UrlEventListener: unable to determine path")
            let error = NSError(domain: "CouldNotGetPath", code: -1, userInfo: nil)
            PixelKit.fire(DebugEvent(GeneralPixel.appOpenURLFailed, error: error))
            return
        }

        guard let url = URL.makeURL(from: stringValue) else {
            Logger.general.debug("UrlEventListener: failed to construct URL from path \(stringValue)")
            let error = NSError(domain: "CouldNotConstructURL", code: -1, userInfo: nil)
            PixelKit.fire(DebugEvent(GeneralPixel.appOpenURLFailed, error: error))
            return
        }

        PixelKit.fire(GeneralPixel.navigationToExternalURL, frequency: .dailyAndStandard)

        handleURLs([url])
    }

    /// A page continued from another of the user's Apple devices through Handoff opens like an external link.
    /// Returns `false` for any other activity.
    func handleUserActivity(_ userActivity: NSUserActivity) -> Bool {
        guard let url = BrowsingHandoff.incomingURL(from: userActivity) else { return false }
        pixelFiring()?.fire(BrowsingHandoffPixel.pageOpened, frequency: .dailyAndCount)
        handleURLs([url])
        return true
    }

    func handleFiles(_ files: [String]) {
        let urls: [URL] = files.compactMap {
            if let url = URL(string: $0),
               let scheme = url.navigationalScheme,
               URL.NavigationalScheme.validSchemes.contains(scheme) {
                guard !url.isFileURL || FileManager.default.fileExists(atPath: url.path) else { return nil }
                return url
            } else if FileManager.default.fileExists(atPath: $0) {
                let url = URL(fileURLWithPath: $0)
                return url
            }
            return nil
        }

        handleURLs(urls)
    }

    private func handleURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }

        if didFinishLaunching {
            NotificationCenter.default.post(name: .externalURLHandled, object: nil)
            urls.forEach {
                self.handler($0)
            }
        } else {
            self.urlsToOpen.append(contentsOf: urls)
        }
    }

    private static func openURL(_ url: URL) {
        if url.scheme?.isNetworkProtectionScheme == true {
            Task { @MainActor in
                await vpnURLEventHandler.handle(url)
            }
        }

        if url.scheme?.isDataBrokerProtectionScheme == true {
            handleDataBrokerProtectionURL(url)
        }

        DispatchQueue.main.async {
            if url.isFileURL && url.pathExtension == WebKitDownloadTask.downloadExtension {
                guard let mainViewController = {
                    if let mainWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController {
                        return mainWindowController.mainViewController
                    }
                    return WindowsManager.openNewWindow(with: .newtab, source: .ui, isBurner: false)?.contentViewController as? MainViewController
                }() else { return }

                if !mainViewController.navigationBarViewController.isDownloadsPopoverShown {
                    mainViewController.navigationBarViewController.toggleDownloadsPopover(keepButtonVisible: false)
                }

                return
            }

            if url.scheme?.isNetworkProtectionScheme == false && url.scheme?.isDataBrokerProtectionScheme == false {
                Application.appDelegate.windowControllersManager.show(url: url, source: .appOpenUrl, newTab: true)
            }
        }
    }

    /// Handles DBP URLs
    ///
    private static func handleDataBrokerProtectionURL(_ url: URL) {
        // Strip query items before matching so commands that carry parameters still match by path.
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems
        components?.queryItems = nil
        let strippedURL = components?.url ?? url

        switch strippedURL {
        case DataBrokerProtectionNotificationCommand.showDashboard(freeScanEntryPoint: nil).url:
            let freeScanEntryPoint = queryItems?
                .first(where: { $0.name == DataBrokerProtectionNotificationCommand.freeScanEntryPointQueryItem })?
                .value
                .flatMap(FreemiumDBPEntryPoint.init(rawValue:))
            let context: DataBrokerProtectionTabContext = freeScanEntryPoint.map { .freemium($0) } ?? .subscribed
            NotificationCenter.default.post(name: DataBrokerProtectionNotifications.shouldReloadUI, object: nil)
            DispatchQueue.main.async {
                Application.appDelegate.windowControllersManager.showTab(with: .dataBrokerProtection(context))
            }
        case DataBrokerProtectionNotificationCommand.showFeedbackForm.url:
            DispatchQueue.main.async {
                Application.appDelegate.windowControllersManager.showShareFeedbackModal(source: .pir,
                                                                                         reportType: .reportIssue,
                                                                                         subcategory: PIRFeedbackSubcategory.somethingElse.rawValue)
            }
        default:
            return
        }
    }
}

extension Notification.Name {
    static let externalURLHandled = Notification.Name("com.duckduckgo.externalURLHandled")
}

extension String {
    static let dataBrokerProtectionScheme = "databrokerprotection"
    static let networkProtectionScheme = "networkprotection"

    var isDataBrokerProtectionScheme: Bool {
        return self == String.dataBrokerProtectionScheme
    }

    var isNetworkProtectionScheme: Bool {
        return self == String.networkProtectionScheme
    }
}
