//
//  OnDemandController.swift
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
import NetworkExtension
import os.log

@MainActor
protocol OnDemandControlling {
    func disableOnDemandIfSupportedByOS() async throws
}

@MainActor
struct OnDemandController: OnDemandControlling {
    func disableOnDemandIfSupportedByOS() async throws {
        enum DisableOnDemandError: LocalizedError {
            case notSupportedByOS

            func localizedDescription(in locale: Locale = .current) -> String {
                switch self {
                case .notSupportedByOS:
                    return "Disabling on-demand is not supported by the OS"
                }
            }
        }

#if os(iOS)
        // Loading preferences from the extension on iOS 16 can raise an Objective-C exception.
        guard #available(iOS 17.0, *) else {
            throw DisableOnDemandError.notSupportedByOS
        }
#endif

        Logger.networkProtection.log("🔴 Disabling Connect On Demand and shutting down the tunnel")
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()

        guard let manager = managers.first else {
            throw DisableOnDemandError.notSupportedByOS
        }

        manager.isOnDemandEnabled = false
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
    }
}
