//
//  AIChatSharedContentGroups.swift
//  DuckDuckGo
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

import AIChatShare
import AppEnvironment
import Foundation
import FoundationExtensions

public typealias AIChatSharedContent = AIChatShare.AIChatSharedContent
public typealias AIChatSharedContentStore = AIChatShare.AIChatSharedContentStore
public typealias AIChatShareItem = AIChatShare.AIChatShareItem
public typealias AIChatShareDeepLink = AIChatShare.AIChatShareDeepLink
public typealias AIChatSharedContentCollector = AIChatShare.AIChatSharedContentCollector

/// Shares for Duck.ai wait in the app group of the extension that made them: Ask Duck.ai's in the app-configuration
/// group, the DuckDuckGo share extension's in the statistics group, the only one it has.
extension AIChatSharedContentStore {

    public static func appConfigurationGroup() -> AIChatSharedContentStore? {
        appGroup(Global.appConfigurationGroupName)
    }

    public static func statisticsGroup() -> AIChatSharedContentStore? {
        appGroup(Bundle.main.appGroup(bundle: .statistics))
    }

}

public protocol AIChatSharedContentStoresProviding: Sendable {
    var stores: [AIChatSharedContentStore] { get }
}

extension AIChatSharedContentStoresProviding {

    public func store(containing contentID: UUID) -> AIChatSharedContentStore? {
        stores.first { $0.contains(contentID: contentID) }
    }
}

public struct AIChatSharedContentStores: AIChatSharedContentStoresProviding {

    public init() {}

    public var stores: [AIChatSharedContentStore] {
        [.appConfigurationGroup(), .statisticsGroup()].compactMap { $0 }
    }
}
