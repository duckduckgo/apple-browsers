//
//  DeviceActivityView.swift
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

@MainActor
struct DeviceActivityView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.designSystemPalette) private var palette
    @ObservedObject var model: DeviceActivityViewModel
    @State private var loadPageAfter: String?

    private enum Layout {
        static let rowHeight: CGFloat = 58
        static let statusHeight: CGFloat = 44
        static let visibleRows: CGFloat = 3
    }

    let isSingleDevice: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 20) {
                Image(nsImage: DesignSystemImages.Color.Size72.syncActivity)
                    .accessibilityHidden(true)
                Text(UserText.deviceActivityTitle)
                    .font(.system(size: 17, weight: .bold))
                    .frame(minHeight: 22)
                    .accessibilityAddTraits(.isHeader)
                Text(UserText.deviceActivityIntro)
                    .multilineTextAlignment(.center)

                if model.entries.isEmpty && (model.phase == .initial || model.phase == .loading) {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, minHeight: Layout.statusHeight)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.entries) { entry in
                                activityRow(entry)
                                    .overlay(alignment: .bottom) {
                                        if entry.id != model.entries.last?.id {
                                            SyncedDevicesSeparator()
                                        }
                                    }
                            }
                            if model.phase == .failed {
                                HStack(spacing: 12) {
                                    Image(nsImage: DesignSystemImages.Glyphs.Size16.infoSolid)
                                        .accessibilityHidden(true)
                                    Text(UserText.deviceActivityLoadError)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14)
                                .frame(maxWidth: .infinity, minHeight: Layout.statusHeight, alignment: .leading)
                            } else if model.phase == .moreAvailable || model.phase == .loading {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(maxWidth: .infinity, minHeight: Layout.statusHeight)
                                    .id(model.entries.last?.id)
                                    .onAppear { loadPageAfter = model.entries.last?.id }
                            } else if model.entries.isEmpty {
                                Text(isSingleDevice ? UserText.deviceActivitySingleDevice : UserText.deviceActivityEmpty)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity, minHeight: Layout.statusHeight)
                            }
                        }
                    }
                    .frame(height: panelHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .syncRoundedBorder(cornerRadius: 12)
                }
            }
            .padding(20)

            Button(UserText.done) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
        }
        .frame(width: 420)
        .background(Color(designSystemColor: .surfaceSecondary, palette: palette))
        .onChange(of: model.phase) { phase in
            if phase == .accountChanged { dismiss() }
        }
        .onAppear { model.screenDidAppear() }
        .task(id: loadPageAfter) {
            await model.loadNextPage()
        }
        .task(id: model.entries.first?.id) {
            await model.markAsReviewedAfterDelay()
        }
    }

    private var panelHeight: CGFloat {
        let showsStatusRow = model.entries.isEmpty || model.phase != .finished
        let height = CGFloat(model.entries.count) * Layout.rowHeight + (showsStatusRow ? Layout.statusHeight : 0)
        return min(Layout.visibleRows * Layout.rowHeight, height)
    }

    private func activityRow(_ entry: DeviceActivityEntry) -> some View {
        let isNew = model.isNewActivity(entry)
        return HStack(spacing: 12) {
            activityIcon(entry)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(entry.action == .synced ? UserText.deviceActivitySynced : UserText.deviceActivityRemoved)
                        .fixedSize()
                    Text(entry.device.name)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(-entry.date.timeIntervalSinceNow < 60 ? UserText.deviceActivityJustNow : entry.date.formatted(.relative(presentation: .numeric)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, minHeight: Layout.rowHeight, alignment: .leading)
        .background {
            (isNew ? Color(designSystemColor: .accentAltPrimary) : Color.clear)
                .animation(.easeInOut(duration: 1), value: isNew)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isNew ? Text(UserText.deviceActivityNotYetReviewed) : Text(verbatim: ""))
    }

    @ViewBuilder
    private func activityIcon(_ entry: DeviceActivityEntry) -> some View {
        if entry.action == .removed {
            let icons = DesignSystemImages.Color.Size16.self
            let image = switch entry.device.kind {
            case .current, .desktop: icons.deviceLaptopRemoved
            case .mobile: icons.deviceMobileBlocked
            case .tablet: icons.deviceTabletSoftAlert
            case .thirdParty: icons.globeSoftAlert
            case .unknown: icons.deviceAllSoftAlert
            }
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .foreground)
                // Overfill the artwork’s 7-point dot to tint its antialiased edge.
                let dot = Path(ellipseIn: CGRect(x: 8.5, y: 8.5, width: 8, height: 8))
                context.fill(dot, with: .color(Color(designSystemColor: .statusRed)))
            }
            .frame(width: 16, height: 16)
            .mask(Image(nsImage: image))
            .padding(.leading, 8)
        } else {
            SyncedDeviceIcon(kind: entry.device.kind)
        }
    }
}
