//
//  AIChatUserScriptResponses.swift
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

/// Simple OK response payload used by user-script handlers.
public struct AIChatOKResponse: Codable, Equatable {
    public let ok: Bool
    public init(ok: Bool = true) { self.ok = ok }
}

/// Success response carrying a payload from a user-script handler.
public struct AIChatPayloadResponse: Encodable {

    private enum CodingKeys: String, CodingKey {
        case ok, payload, reason
    }

    public let ok: Bool
    public let payload: Encodable

    public init(ok: Bool = true,
                payload: Encodable) {
        self.ok = ok
        self.payload = payload
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.ok, forKey: .ok)
        try container.encode(self.payload, forKey: .payload)
    }
}

/// Error payload used by user-script handlers when a request cannot be fulfilled.
public struct AIChatErrorResponse: Codable, Equatable {
    public let ok: Bool
    public let reason: String
    public init(reason: String) {
        self.ok = false
        self.reason = reason
    }
}
