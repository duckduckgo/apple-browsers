//
//  ExcludedDomainsModel.swift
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

import AppKit
import Combine
import Foundation
import NetworkProtectionIPC
import NetworkProtectionProxy
import NetworkProtectionUI
import PixelKit
import VPN

protocol ExcludedDomainsViewModel {
    var domains: [String] { get }
    var needsReconnectToApplyChanges: Bool { get }

    func add(domain: String)
    func remove(domain: String)
    func reconnectVPN()

    @MainActor
    func askUserToReportIssues(withDomain domain: String, in window: NSWindow?) async
}

final class DefaultExcludedDomainsViewModel {
    let proxySettings = TransparentProxySettings(defaults: .netP)
    private let pixelKit: PixelFiring?
    private let tunnelController: TunnelController
    private let connectionStatusObserver: ConnectionStatusObserver
    private let initialDomainsHash: Int

    init(tunnelController: TunnelController = TunnelControllerProvider.shared.tunnelController,
         connectionStatusObserver: ConnectionStatusObserver = VPNControllerXPCClient.shared.connectionStatusObserver,
         pixelKit: PixelFiring? = PixelKit.shared) {
        self.pixelKit = pixelKit
        self.tunnelController = tunnelController
        self.connectionStatusObserver = connectionStatusObserver
        self.initialDomainsHash = Set(proxySettings.excludedDomains).hashValue
    }
}

extension DefaultExcludedDomainsViewModel: ExcludedDomainsViewModel {
    var domains: [String] {
        proxySettings.excludedDomains
    }

    /// Connections opened before a change keep their old routing until the VPN reconnects.
    var needsReconnectToApplyChanges: Bool {
        guard Set(domains).hashValue != initialDomainsHash, case .connected = connectionStatusObserver.recentValue else {
            return false
        }

        return true
    }

    func add(domain: String) {
        guard !proxySettings.excludedDomains.contains(domain) else {
            return
        }

        proxySettings.excludedDomains.append(domain)
    }

    func remove(domain: String) {
        proxySettings.excludedDomains.removeAll { cursor in
            domain == cursor
        }
    }

    func reconnectVPN() {
        Task {
            await tunnelController.stop()

            // `stop()` returns before the tunnel is down, and starting while still connected stops the VPN instead
            // The timeout restarts on every status change, so a slow stop gets a fresh window once `.disconnecting`
            let disconnected = connectionStatusObserver.publisher
                .timeout(.seconds(10), scheduler: DispatchQueue.main)
                .first { $0 == .disconnected }

            // If `stop()` failed, an unbounded wait would restart the VPN on the user's next manual disconnect
            guard await disconnected.values.first(where: { _ in true }) != nil else {
                return
            }

            await tunnelController.start()
        }
    }

    @MainActor
    func askUserToReportIssues(withDomain domain: String, in window: NSWindow? = nil) async {
        let parentWindow = window ?? Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.window
        await ReportSiteIssuesPresenter(userDefaults: .netP).show(withDomain: domain, in: parentWindow) { view, window in
            await presentAsAppModal(view, in: window)
        }
    }
}
