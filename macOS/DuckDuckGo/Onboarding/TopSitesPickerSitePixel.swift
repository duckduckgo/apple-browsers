//
//  TopSitesPickerSitePixel.swift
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
import PixelKit

/// One pixel per site the user picks on the onboarding top sites picker, sent only while
/// `onboardingFavoritesStepSitePixels` is on. Temporary, for the favorites step experiment.
///
/// Privacy triage: https://app.asana.com/1/137249556945/task/1221070872437730
/// Each pixel names a single site and nothing that could join the picks of one install back
/// together: no count, no onboarding parameters, and `petal=randomize` so the timestamps
/// can't line them up either.
enum TopSitesPickerSitePixel: PixelKit.Event {
    /// The picker's sites, by the ids the onboarding page uses. Any other id is reported as `other`.
    enum Site: String, CaseIterable {
        case gmail
        case outlook
        case yahooMail
        case youtube
        case reddit
        case facebook
        case netflix
        case wikipedia
        case amazon
        case other
    }

    case sitePicked(Site)

    var namePrefix: PixelKitNamePrefix { .none }

    var name: String {
        "onboarding_top-sites-picker_site-picked_macos"
    }

    var parameters: [String: String]? {
        switch self {
        case .sitePicked(let site):
            return ["site": site.rawValue, "petal": "randomize"]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { [] }

    var error: NSError? { nil }
}
