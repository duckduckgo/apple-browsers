//
//  WebJSAlert.swift
//  DuckDuckGo
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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
import Core
import PixelKit

class WebJSAlert {

    enum JSAlertType {
        case confirm(handler: (_ confirm: Bool) -> Void)
        case text(handler: (_ text: String?) -> Void, defaultText: String?)
        case alert(handler: () -> Void)
    }

    let domain: String
    let message: String
    private let alertType: JSAlertType
    private var handlerCalled = false
    private let pixelFiring: PixelFiring?

    var text: String? {
        guard case .text(handler: _, defaultText: let defaultText) = alertType else { return nil }
        return defaultText ?? ""
    }

    var isSimpleAlert: Bool {
        guard case .alert = alertType else { return false }
        return true
    }
    
    init(domain: String, message: String, alertType: WebJSAlert.JSAlertType, pixelFiring: PixelFiring? = PixelKit.shared) {
        self.domain = domain
        self.message = message
        self.alertType = alertType
        self.pixelFiring = pixelFiring
    }

    func complete(with result: Bool, text: String?) {
        guard !handlerCalled else {
            pixelFiring?.fire(WebJSAlertPixel.duplicateCompletion, frequency: .dailyAndCount)
            return
        }
        handlerCalled = true

        switch alertType {
        case .confirm(handler: let handler):
            handler(result)
        case .text(handler: let handler, defaultText: _):
            handler(text)
        case .alert(handler: let handler):
            handler()
        }
    }

    deinit {
        guard !handlerCalled else { return }
        complete(with: false, text: nil)
    }

}
