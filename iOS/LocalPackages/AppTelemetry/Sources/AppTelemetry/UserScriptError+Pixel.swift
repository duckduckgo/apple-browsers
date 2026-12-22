//
//  UserScriptError+Pixel.swift
//  DuckDuckGo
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

import AppExtensionTelemetry
import Foundation
import enum UserScript.UserScriptError
import PixelKit

extension UserScriptError {

    public enum Source: String {
        case browser
        case dbp
    }

    public func fireLoadJSFailedPixelIfNeeded(source: Source = .browser, pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        guard case let UserScriptError.failedToLoadJS(jsFile, error) = self else {
            return
        }
        let params = [
            PixelParameters.jsFile: jsFile,
            PixelParameters.source: source.rawValue
        ]
        pixelFiring?.fire(Pixel.Event.userScriptLoadJSFailed.withError(error), frequency: .dailyAndCount, options: .parameters(params))
        Thread.sleep(forTimeInterval: 1.0) // give time for the pixel to be sent
    }
}
