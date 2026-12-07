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
import NetworkProtectionIPC
import NetworkProtectionProxy
import NetworkProtectionUI
import PixelKit
import VPN

protocol ExcludedDomainsViewModel {
    var domains: [String] { get }
    var needsReconnectToApplyChangesPublisher: AnyPublisher<Bool, Never> { get }

    func add(domain: String)
    func remove(domain: String)

    @MainActor
    func askUserToReportIssues(withDomain domain: String, in window: NSWindow?) async
}

final class DefaultExcludedDomainsViewModel {
    let proxySettings = TransparentProxySettings(defaults: .netP)
    private let pixelKit: PixelFiring?
    private let connectionStatusObserver: ConnectionStatusObserver
    private var appliedDomains: Set<String> = []
    private var isConnected = false
    private let needsReconnectToApplyChanges = CurrentValueSubject<Bool, Never>(false)
    private var connectionStatusCancellable: AnyCancellable?

    init(connectionStatusObserver: ConnectionStatusObserver = VPNControllerXPCClient.shared.connectionStatusObserver,
         pixelKit: PixelFiring? = PixelKit.shared) {
        self.pixelKit = pixelKit
        self.connectionStatusObserver = connectionStatusObserver

        startObservingConnectionStatus()
    }

    private func startObservingConnectionStatus() {
        connectionStatusCancellable = connectionStatusObserver.publisher.sink { [weak self] status in
            guard let self else { return }

            if case .connected = status {
                if !isConnected {
                    appliedDomains = Set(domains)
                }
                isConnected = true
            } else {
                isConnected = false
            }
            updateReconnectNotice()
        }
    }

    private func updateReconnectNotice() {
        needsReconnectToApplyChanges.send(isConnected && Set(domains) != appliedDomains)
    }
}

extension DefaultExcludedDomainsViewModel: ExcludedDomainsViewModel {
    var domains: [String] {
        proxySettings.excludedDomains
    }

    /// Connections opened before a change keep their old routing until the VPN reconnects.
    var needsReconnectToApplyChangesPublisher: AnyPublisher<Bool, Never> {
        needsReconnectToApplyChanges.removeDuplicates().eraseToAnyPublisher()
    }

    func add(domain: String) {
        guard !proxySettings.excludedDomains.contains(domain) else {
            return
        }

        proxySettings.excludedDomains.append(domain)
        updateReconnectNotice()
    }

    func remove(domain: String) {
        proxySettings.excludedDomains.removeAll { cursor in
            domain == cursor
        }
        updateReconnectNotice()
    }

    @MainActor
    func askUserToReportIssues(withDomain domain: String, in window: NSWindow? = nil) async {
        let parentWindow = window ?? Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.window
        await ReportSiteIssuesPresenter(userDefaults: .netP).show(withDomain: domain, in: parentWindow) { view, window in
            await presentAsAppModal(view, in: window)
        }
    }
}
