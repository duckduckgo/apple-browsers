//
//  ManagementView.swift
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

import PreferencesUI_macOS
import DesignResourcesKit
import SwiftUI
import SwiftUIExtensions

#if DEBUG
import PreviewSnapshots
#endif

enum Const {
    enum Fonts {
        static let preferencePaneTitle: Font = .title2.weight(.semibold)
        static let preferencePaneSectionHeader: Font = .title3.weight(.semibold)
        static let preferencePaneOptionTitle: Font = .title3
        static let preferencePaneCaption: Font = .subheadline
    }
}

public struct ManagementView<ViewModel>: View where ViewModel: ManagementViewModel {
    @ObservedObject public var model: ViewModel
    @State private var deviceActivityViewModel: DeviceActivityViewModel?

    private var syncStatus: StatusIndicator {
        model.isSyncEnabled ? .on : .off
    }

    public init(model: ViewModel) {
        self.model = model
    }

    public var body: some View {
        PreferencePane {
            TextMenuItemHeader(UserText.sync)
                .padding(.bottom, -22)

            syncContent
        }
        .sheet(item: $deviceActivityViewModel) { viewModel in
            DeviceActivityView(model: viewModel, isSingleDevice: model.isOnlyCurrentDevice)
        }
        .onChange(of: model.deviceActivityAccountID) { _ in deviceActivityViewModel = nil }
        .onChange(of: model.deviceActivityNavigationRequest) { request in
            guard request != nil, deviceActivityViewModel == nil else { return }
            let eventIDs = Set(model.pendingDeviceActivity.map(\.id))
            deviceActivityViewModel = model.makeDeviceActivityViewModel(dismissing: eventIDs)
        }
        .onAppear {
            model.settingsScreenDidAppear()
        }
    }

    @ViewBuilder
    private var syncContent: some View {
        StatusIndicatorView(status: syncStatus, isLarge: true)

        if model.isSyncEnabled {
            SyncEnabledView<ViewModel>(notificationSettings: model.notificationSettings) { displayedEventIDs in
                deviceActivityViewModel = model.makeDeviceActivityViewModel(dismissing: displayedEventIDs)
            }
            .environmentObject(model)
        } else {
            SyncSetupView<ViewModel>()
                .environmentObject(model)
        }
    }
}

#if DEBUG
struct ManagementView_Previews: PreviewProvider {
    typealias State = PreviewManagementViewModel

    static var previews: some View {
        snapshots.previews
    }

    static let snapshots = PreviewSnapshots<State>(
        configurations: [
            .init(name: "Disabled", state: .disabled),
            .init(name: "Enabled", state: .enabled)
        ],
        configure: { model in
            ScrollView {
                ManagementView(model: model)
                    .padding()
            }
            .frame(width: 600, height: 900)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    )
}
#endif
