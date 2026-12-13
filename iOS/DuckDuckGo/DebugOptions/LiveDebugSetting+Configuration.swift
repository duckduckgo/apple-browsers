//
//  LiveDebugSetting+Configuration.swift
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

#if DEBUG

import Configuration
import Foundation

extension LiveDebugSetting {

    static func configurationURLs(_ provider: CustomConfigurationURLProviding) -> [LiveDebugSetting] {
        guard let provider = provider as? ConfigurationURLProvider else { return [] }

        return Configuration.allCases.map { configuration in
            let setting = IOSLaunchSettings.customConfigurationURL(configuration, requireExactURL: true) {
                try provider.setCustomURL($0, for: configuration)
            }
            return LiveDebugSetting(
                setting,
                input: .url,
                takesEffect: .nextConfigurationFetch,
                readOverride: { provider.savedURL(for: configuration) },
                effective: { provider.url(for: configuration) },
                reset: { try provider.setCustomURL(nil, for: configuration) }
            )
        }
    }
}

#endif
