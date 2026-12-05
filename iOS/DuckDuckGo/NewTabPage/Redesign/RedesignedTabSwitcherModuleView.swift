//
//  RedesignedTabSwitcherModuleView.swift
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

import SwiftUI
import DesignResourcesKit

/// The redesigned stand-in for the escape hatch's expanded tab switcher pill, shown when there is no return card.
struct RedesignedTabSwitcherModuleView: View {
    static let height: CGFloat = TabSwitcherPill.compactSize + EscapeHatchView.materialPadding * 2

    let count: Int
    let onTap: () -> Void

    @StateObject private var tabCountModel: TabCountModel

    init(count: Int, onTap: @escaping () -> Void) {
        self.count = count
        self.onTap = onTap
        _tabCountModel = StateObject(wrappedValue: TabCountModel(count: count))
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Metrics.contentSpacing) {
                Text(UserText.escapeHatchShowAllTabs)
                    .daxButton()
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                    .lineLimit(1)
                Spacer(minLength: Metrics.contentSpacing)
                TabCountBadge(model: tabCountModel)
                    .foregroundColor(Color(designSystemColor: .icons))
            }
            .padding(.horizontal, Metrics.horizontalPadding)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .background { RedesignedNewTabPageModuleBackground() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onChange(of: count) { tabCountModel.count = $0 }
        .accessibilityLabel(Text(UserText.tabSwitcherAccessibilityLabel))
        .accessibilityValue(Text(UserText.numberOfTabs(count)))
        .accessibilityIdentifier("NewTabPage.escapeHatch.tabSwitcher")
    }

    private enum Metrics {
        static let horizontalPadding: CGFloat = 24
        static let contentSpacing: CGFloat = 12
    }
}
