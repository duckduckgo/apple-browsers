//
//  MockChromeWebStore.swift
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

import Foundation
import PrivacyConfig
import WebExtensions

@available(macOS 15.4, *)
final class MockChromeWebStore: ChromeWebStoreManaging {
    var entries: [(identifier: String, listing: ChromeWebStoreListing)]
    var installedIdentifiers: Set<String> = []

    init(entries: [(identifier: String, listing: ChromeWebStoreListing)]) {
        self.entries = entries
    }

    var catalogExtensionIDs: [String] { entries.map(\.identifier) }
    func status(for identifier: String) -> ChromeWebStoreStatus { installedIdentifiers.contains(identifier) ? .installed : .installable }
    func install(identifier: String, downloadURL: URL) async -> Bool { false }
    func remove(identifier: String) async -> Bool { false }
    func checkForUpdatesNow() async {}
    func catalogEntry(of identifier: String) -> ExtensionsCatalogSubfeature? { entries.first { $0.identifier == identifier }?.listing.entry }
    func listing(of subfeature: ExtensionsCatalogSubfeature) -> ChromeWebStoreListing? { entries.first { $0.listing.entry == subfeature }?.listing }
}
