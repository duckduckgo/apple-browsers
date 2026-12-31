//
//  LegacyNamedPixel.swift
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
import PixelKit

/// A pixel identified by a raw name rather than by a `Pixel.Event` case, reproducing legacy
/// `Pixel.fire(pixelNamed:)`.
public struct LegacyNamedPixel: PixelKit.Event {
    public let name: String
    public let namePrefix: PixelKitNamePrefix = .none
    public let platformSuffixPolicy: PixelKitPlatformSuffixPolicy = .standard
    public let allowsDotInName: Bool = true
    public let parameters: [String: String]? = nil
    public let standardParameters: [PixelKitStandardParameter]? = nil
    public let error: NSError?

    public init(name: String, error: Error? = nil) {
        self.name = name
        self.error = error as NSError?
    }

    public func withError(_ error: Error?) -> LegacyNamedPixel {
        LegacyNamedPixel(name: name, error: error)
    }
}
