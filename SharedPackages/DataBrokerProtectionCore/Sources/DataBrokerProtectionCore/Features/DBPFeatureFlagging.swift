//
//  DBPFeatureFlagging.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

public typealias DBPFeatureFlagging = ForegroundRunningFeatureFlagging
    & ContinuedProcessingFeatureFlagging
    & CustomWebViewUserAgentFeatureFlagging
    & OptOutRetryErrorFeatureFlagging
    & ExtractedProfileRefreshFeatureFlagging
    & ChallengeSolverFeatureFlagging
    & UserAssistanceFeatureFlagging
    & EntitlementCheckErrorHandlingFeatureFlagging

public protocol ForegroundRunningFeatureFlagging {
    var isForegroundRunningOnAppActiveFeatureOn: Bool { get }
}

public protocol ContinuedProcessingFeatureFlagging {
    var isContinuedProcessingFeatureOn: Bool { get }
}

public protocol CustomWebViewUserAgentFeatureFlagging {
    var isCustomWebViewUserAgentOn: Bool { get }
}

public protocol OptOutRetryErrorFeatureFlagging {
    var isOptOutRetryErrorFrequencyExperimentOn: Bool { get }
}

public protocol ExtractedProfileRefreshFeatureFlagging {
    var isExtractedProfileRefreshOn: Bool { get }
}

/// Gates user-assisted opt-outs. When off, opt-outs that need the user wait and no "Needs you" list is shown.
public protocol UserAssistanceFeatureFlagging {
    var isUserAssistanceOn: Bool { get }
}

public protocol ChallengeSolverFeatureFlagging {
    var isChallengeSolverOn: Bool { get }
}

public protocol EntitlementCheckErrorHandlingFeatureFlagging {
    var isEntitlementCheckErrorHandlingOn: Bool { get }
}

public struct DisabledOptOutRetryErrorFeatureFlagger: OptOutRetryErrorFeatureFlagging {
    public let isOptOutRetryErrorFrequencyExperimentOn = false

    public init() {}
}

public protocol FreemiumPIRFeatureFlagging {
    var isFreemiumPIREnabled: Bool { get }
}
