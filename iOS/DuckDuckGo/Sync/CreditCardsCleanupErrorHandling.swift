//
//  CreditCardsCleanupErrorHandling.swift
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
import BrowserServicesKit
import Common
import FoundationExtensions
import Persistence
import AppTelemetry
import PixelKit

public class CreditCardsCleanupErrorHandling: EventMapping<CreditCardsCleanupError> {

    public init() {
        super.init { event, _, _, _ in
            if event.cleanupError is CreditCardsCleanupCancelledError {
                PixelKit.fire(Pixel.Event.creditCardsCleanupAttemptedWhileSyncWasEnabled)
            } else {
                let domainEvent = Pixel.Event.creditCardsDatabaseCleanupFailed
                let processedErrors = CoreDataErrorsParser.parse(error: event.cleanupError as NSError)
                let params = processedErrors.errorPixelParameters

                PixelKit.fire(domainEvent.withError(event.cleanupError), options: .parameters(params))
            }
        }
    }

    override init(mapping: @escaping EventMapping<CreditCardsCleanupError>.Mapping) {
        fatalError("Use init()")
    }
}
