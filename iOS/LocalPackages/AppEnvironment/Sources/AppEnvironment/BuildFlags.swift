//
//  BuildFlags.swift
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

import Foundation

public enum BuildFlags {

    private static let buildChannel = Bundle.main.object(forInfoDictionaryKey: "DuckDuckGoBuildChannel") as? String

    static let isDebugBuild: Bool = {
        switch buildChannel {
        case "debug", "alpha-debug": return true
        case "production", "alpha", "experimental": return false
        default:
#if DEBUG
            return true
#else
            return false
#endif
        }
    }()

    public static let isInternalBuild = buildChannel == "alpha" || buildChannel == "alpha-debug" || buildChannel == "experimental"
    public static let isDebugOrInternalBuild = isDebugBuild || isInternalBuild
    public static let isProductionBuild = !isDebugOrInternalBuild
}
