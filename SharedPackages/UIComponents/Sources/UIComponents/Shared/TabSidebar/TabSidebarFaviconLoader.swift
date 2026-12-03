//
//  TabSidebarFaviconLoader.swift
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
import DesignResourcesKitIcons
import SwiftUI

#if os(macOS)

/// A tab's favicon. While loading it shrinks into a circle and a ring spins around it.
struct TabSidebarLoadingFavicon: View {
    let item: TabSidebarItem

    @Environment(\.designSystemPalette) private var palette
    @Environment(\.tabSidebarLoadingColor) private var loadingColor

    private var scale: CGFloat { item.isLoading ? TabSidebarMetrics.loadingFaviconScale : 1 }

    var body: some View {
        favicon
            .frame(width: TabSidebarMetrics.faviconSize, height: TabSidebarMetrics.faviconSize)
            .clipShape(RoundedRectangle(cornerRadius: item.isLoading ? TabSidebarMetrics.faviconSize / 2 : 0, style: .circular))
            .scaleEffect(scale)
            .overlay {
                if item.isLoading {
                    TabSidebarLoadingRing(color: Color(designSystemColor: loadingColor, palette: palette))
                        .frame(width: TabSidebarMetrics.loadingRingSize, height: TabSidebarMetrics.loadingRingSize)
                        .transition(.opacity)
                }
            }
            .animation(TabSidebarMetrics.loadingFade, value: item.isLoading)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var favicon: some View {
        if let favicon = item.favicon {
            favicon
                .resizable()
                .scaledToFit()
        } else if item.isLoading {
            Circle().fill(Color(designSystemColor: .controlsFillTertiary, palette: palette))
        } else {
            Image(nsImage: DesignSystemImages.Glyphs.Size16.globe)
                .renderingMode(.template)
                .foregroundColor(Color(designSystemColor: .iconsSecondary, palette: palette))
        }
    }
}

/// An arc over 60% of the circle, transparent at its tail and solid at its head, turning clockwise.
private struct TabSidebarLoadingRing: View {
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            arc
                .rotationEffect(.degrees(reduceMotion ? 0 : 360 * phase(time, period: TabSidebarMetrics.loadingRevolution)))
                // Reduce Motion: the arc stays still and breathes instead.
                .opacity(reduceMotion ? 0.55 + 0.45 * cos(2 * .pi * phase(time, period: 1.2)) : 1)
        }
        .allowsHitTesting(false)
    }

    private var arc: some View {
        let width = TabSidebarMetrics.loadingRingWidth
        let arc = TabSidebarMetrics.loadingRingArc
        // Trim and gradient both start at 3 o'clock; the turn puts the tail at 12.
        return Circle()
            .inset(by: width / 2)
            .trim(from: 0, to: arc)
            .stroke(AngularGradient(colors: [color.opacity(0), color],
                                    center: .center,
                                    startAngle: .zero,
                                    endAngle: .degrees(360 * arc)),
                    style: StrokeStyle(lineWidth: width, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }

    private func phase(_ time: TimeInterval, period: TimeInterval) -> Double {
        (time / period).truncatingRemainder(dividingBy: 1)
    }
}

#endif

private struct TabSidebarLoadingColorKey: EnvironmentKey {
    static let defaultValue: DesignSystemColor = .accentPrimary
}

extension EnvironmentValues {
    /// The ring around a loading tab's favicon.
    var tabSidebarLoadingColor: DesignSystemColor {
        get { self[TabSidebarLoadingColorKey.self] }
        set { self[TabSidebarLoadingColorKey.self] = newValue }
    }
}
