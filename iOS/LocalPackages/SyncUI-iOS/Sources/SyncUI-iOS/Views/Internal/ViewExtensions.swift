//
//  ViewExtensions.swift
//  DuckDuckGo
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

/// These extension are a sort of poly-fill for functionality not available in iOS 14/15
extension View {

    @ViewBuilder
    func hideScrollContentBackground() -> some View {
        self.scrollContentBackground(.hidden)
    }

    @ViewBuilder
    func disableScrolling() -> some View {
        self.scrollDisabled(true)
    }

    @ViewBuilder
    func regularMaterialBackground() -> some View {
        self.background(.regularMaterial)
    }

    @ViewBuilder
    func thinMaterialBackground() -> some View {
        self.background(.ultraThinMaterial)
    }

    @ViewBuilder
    func monospaceSystemFont(ofSize size: Double) -> some View {
        font(.system(size: size).monospaced())
    }

    @ViewBuilder
    func applyKerning(_ kerning: CGFloat) -> some View {
        self.kerning(kerning)
    }

    @ViewBuilder
    func applyListStyle() -> some View {
        self
            .listStyle(.insetGrouped)
            .hideScrollContentBackground()
            .background(
                Rectangle().ignoresSafeArea().foregroundColor(Color(designSystemColor: .background)))
    }

    @ViewBuilder
    func applyViewModifier(_ modifier: some ViewModifier, if condition: Bool) -> some View {
        if condition {
            self.modifier(modifier)
        } else {
            self
        }
    }

}
