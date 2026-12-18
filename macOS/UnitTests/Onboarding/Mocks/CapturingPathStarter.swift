//
//  CapturingPathStarter.swift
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
@testable import DuckDuckGo_Privacy_Browser

final class CapturingPathStarter: ContextualOnboardingPathStarting {
    private(set) var startedPaths: [ContextualOnboardingPathKind] = []
    private(set) var startedQueries: [String] = []
    private(set) var startedModelIDs: [String?] = []
    /// Lets a test check what else had happened when the path started.
    var onStart: ((ContextualOnboardingPathKind) -> Void)?

    func startPath(_ kind: ContextualOnboardingPathKind, query: String, modelID: String?) {
        startedPaths.append(kind)
        startedQueries.append(query)
        startedModelIDs.append(modelID)
        onStart?(kind)
    }
}
