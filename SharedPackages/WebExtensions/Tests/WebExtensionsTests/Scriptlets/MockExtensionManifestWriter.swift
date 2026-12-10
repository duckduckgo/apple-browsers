//
//  MockExtensionManifestWriter.swift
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
@testable import WebExtensions

@available(macOS 15.4, iOS 18.4, *)
final class MockExtensionManifestWriter: ExtensionManifestWriting {

    var writeCallCount = 0
    var lastType: DuckDuckGoWebExtensionType?
    var lastExtensionDirectory: URL?
    var shouldThrowError = false

    var onWrite: (() -> Void)?

    func writeManifest(for type: DuckDuckGoWebExtensionType, in extensionDirectory: URL) throws -> Bool {
        writeCallCount += 1
        lastType = type
        lastExtensionDirectory = extensionDirectory
        onWrite?()

        if shouldThrowError {
            throw NSError(domain: "MockExtensionManifestWriter", code: 1)
        }
        return true
    }
}
