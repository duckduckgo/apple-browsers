//
//  SyncFailedPixelError.swift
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
import Networking

public extension Error {

    /// This error with its network or HTTP status cause exposed as an underlying error.
    ///
    /// Not done on `APIRequest.Error` and `SyncError` themselves, because that would add parameters to every
    /// other pixel that reports them, and to the sync setup wide event, whose schema allows one underlying level.
    var syncFailedPixelError: Error {
        switch self as Error {
        case APIRequest.Error.urlSession(let underlying):
            return addingUnderlyingError(underlying)
        case SyncError.unexpectedStatusCode(let code):
            return addingUnderlyingError(NSError(domain: "HTTPStatus", code: code))
        default:
            return self
        }
    }

    private func addingUnderlyingError(_ underlying: Error) -> NSError {
        let nsError = self as NSError
        return NSError(domain: nsError.domain, code: nsError.code, userInfo: [NSUnderlyingErrorKey: underlying])
    }
}
