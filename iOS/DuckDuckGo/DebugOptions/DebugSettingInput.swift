//
//  DebugSettingInput.swift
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

#if DEBUG

import Foundation
import LaunchProfile

/// Describes the accepted input and encodes values read from the feature's store.
struct DebugSettingInput<T> {
    let descriptor: LaunchProfileValue
    let encodeValue: (T) -> LaunchProfileValue

    func encode(_ value: T?) -> LaunchProfileValue {
        value.map(encodeValue) ?? .null
    }
}

extension DebugSettingInput where T == Bool {
    static var boolean: Self {
        Self(descriptor: .object(["type": .string("boolean")]), encodeValue: LaunchProfileValue.bool)
    }
}

extension DebugSettingInput where T == Int {
    static func integer(minimum: Int) -> Self {
        Self(descriptor: .object(["type": .string("integer"), "minimum": .number(Double(minimum))])) {
            .number(Double($0))
        }
    }
}

extension DebugSettingInput where T == String {
    static var string: Self {
        Self(descriptor: .object(["type": .string("string")]), encodeValue: LaunchProfileValue.string)
    }

    static func choice(_ values: [String]) -> Self {
        Self(descriptor: .object(["type": .string("string"), "enum": .array(values.map(LaunchProfileValue.string))]),
             encodeValue: LaunchProfileValue.string)
    }
}

extension DebugSettingInput where T == URL {
    static var url: Self {
        Self(descriptor: .object(["type": .string("string"), "format": .string("percentEncodedHTTPOrHTTPSURL")])) {
            .string($0.absoluteString)
        }
    }
}

#endif
