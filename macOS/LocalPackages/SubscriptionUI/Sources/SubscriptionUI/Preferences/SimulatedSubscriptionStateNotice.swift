//
//  SimulatedSubscriptionStateNotice.swift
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

import DesignResourcesKit
import Subscription
import SwiftUI

/// Debug-only notice shown to internal users while the debug menu replaces the real subscription state.
struct SimulatedSubscriptionStateNotice: View {

    let state: SimulatedSubscriptionState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "⚠️ Simulated subscription state: \(state.title)")
                .font(.headline)
            Text(verbatim: "This is not the real subscription. Remove it in Debug > Subscription > Simulate Subscription State.")
                .font(.subheadline)
        }
        .foregroundColor(Color(designSystemColor: .statusWarningContentPrimary))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(designSystemColor: .statusWarningFillPrimary)))
    }
}
