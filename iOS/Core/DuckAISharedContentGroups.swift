//
//  DuckAISharedContentGroups.swift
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

import DuckAIShare
import Foundation
import FoundationExtensions

public typealias DuckAISharedContent = DuckAIShare.DuckAISharedContent
public typealias DuckAISharedContentStore = DuckAIShare.DuckAISharedContentStore
public typealias DuckAIShareItem = DuckAIShare.DuckAIShareItem
public typealias DuckAIShareDeepLink = DuckAIShare.DuckAIShareDeepLink
public typealias DuckAISharedContentCollector = DuckAIShare.DuckAISharedContentCollector

/// Shares for Duck.ai wait in the app group of the extension that made them: Ask Duck.ai's in the app-configuration
/// group, the DuckDuckGo share extension's in the statistics group, the only one it has.
extension DuckAISharedContentStore {

    public static func appConfigurationGroup() -> DuckAISharedContentStore? {
        appGroup(Global.appConfigurationGroupName)
    }

    public static func statisticsGroup() -> DuckAISharedContentStore? {
        appGroup(Bundle.main.appGroup(bundle: .statistics))
    }

    public static func allGroups() -> [DuckAISharedContentStore] {
        [appConfigurationGroup(), statisticsGroup()].compactMap { $0 }
    }

    /// The store holding the share, if any still does.
    public static func containing(contentID: UUID) -> DuckAISharedContentStore? {
        allGroups().first { $0.contains(contentID: contentID) }
    }
}
