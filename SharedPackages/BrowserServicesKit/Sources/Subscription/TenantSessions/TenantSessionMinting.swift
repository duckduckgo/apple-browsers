//
//  TenantSessionMinting.swift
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

/// Mints token sessions for tenants from the main app's session.
public protocol TenantSessionMinting {
    /// Mints `count` token sessions, none of them stored, that each start with a refresh token that was never used.
    /// - Parameter count: How many sessions to return, at least 1.
    /// - Returns: `count` new token containers.
    /// - Throws: The error of `OAuthClient.mintSessions(count:)`.
    func mintTenantSessions(count: Int) async throws -> [TokenContainer]
}
