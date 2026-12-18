//
//  ScanQRCodeView.swift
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

import DesignResourcesKit
import DesignResourcesKitIcons
import DuckUI
import SwiftUI

#if DEBUG
import PreviewSnapshots
#endif

public struct ScanQRCodeView: View {

    enum Tab {
        case scanQRCode
        case enterCode
    }

    @ObservedObject var model: ScanOrPasteCodeViewModel
    @State private var selectedTab: Tab = .scanQRCode
    @State private var showIntroAnimation = true

    public init(model: ScanOrPasteCodeViewModel) {
        self.model = model
    }

    init(model: ScanOrPasteCodeViewModel, selectedTab: Tab) {
        self.model = model
        _selectedTab = State(initialValue: selectedTab)
    }

    public var body: some View {
        VStack(spacing: 16) {
            segmentedControl
            contentPanel
        }
        .background(SimplifiedSyncStyle.screenBackground)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    model.cancel()
                } label: {
                    Image(uiImage: DesignSystemImages.Glyphs.Size24.close)
                }
                .accessibilityLabel(UserText.simplifiedScanCloseButton)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    model.isShowingSyncCodeSheet = true
                } label: {
                    Image(uiImage: DesignSystemImages.Glyphs.Size24.qr)
                }
                .accessibilityLabel(UserText.simplifiedSyncCodeSheetTitle)
            }
        }
        .sheet(isPresented: $model.isShowingSyncCodeSheet, onDismiss: { model.syncCodeSheetDismissed() }) {
            SyncCodeSheetView(model: model)
        }
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.colorScheme, .dark)
    }

    private var segmentedControl: some View {
        Picker("", selection: $selectedTab) {
            Text(UserText.simplifiedScanTabScanQR)
                .tag(Tab.scanQRCode)
            Text(UserText.simplifiedScanTabEnterCode)
                .tag(Tab.enterCode)
                .accessibilityIdentifier("SyncEnterCodeTab")
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("SyncScanCodeTabs")
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var contentPanel: some View {
        switch selectedTab {
        case .scanQRCode:
            ScanTabView(model: model, isCameraActive: !model.isShowingSyncCodeSheet, showIntroAnimation: $showIntroAnimation)
        case .enterCode:
            EnterCodeTabView(model: model)
        }
    }
}

#if DEBUG
struct ScanQRCodeView_Previews: PreviewProvider {

    static let sampleCode = "https://duckduckgo.com/sync/pairing/#&code2=eyJ2ZXJzaW9uIjoiMiIsImNoYW5uZWxJZCI6IjY4MEQ0NUI1LTVFNkUtNDM0Ny05QzQ0LUI2RkJFODBGQzRBNyIsInB1YmxpY0tleSI6IkFCQ0RFRkdISUpLTE1OT1BRUlNUVVZXWFlaIn0"

    static var previews: some View {
        snapshots.previews
    }

    static let snapshots = PreviewSnapshots<ScanQRCodeView.Tab>(
        configurations: [
            .init(name: "Scan QR Code", state: .scanQRCode),
            .init(name: "Enter Code", state: .enterCode)
        ],
        configure: { tab in
            NavigationView {
                ScanQRCodeView(
                    model: ScanOrPasteCodeViewModel(codeForDisplayOrPasting: sampleCode, qrCodeString: sampleCode, source: .connect),
                    selectedTab: tab
                )
            }
            .navigationViewStyle(.stack)
        }
    )
}
#endif
