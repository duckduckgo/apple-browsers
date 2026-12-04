//
//  RemoveDeviceView.swift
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
import SwiftUIExtensions
import DesignResourcesKit

struct RemoveDeviceView: View {

    @EnvironmentObject var model: ManagementDialogModel

    let device: SyncDevice
    var onCancel: (() -> Void)?

    @State private var isRemoving = false

    private var illustration: Image {
        switch device.kind {
        case .current, .desktop:
            return Image(.syncRemoveDeviceDesktop)
        case .mobile, .tablet, .thirdParty, .unknown:
            return Image(.syncRemoveDeviceMobile)
        }
    }

    var body: some View {
        SyncSetupDialog(spacing: 20.0) {
            VStack(alignment: .center, spacing: 20) {
                illustration
                    .accessibilityHidden(true)
                if model.isImprovedPairingFlowEnabled {
                    SyncUIViews.DialogTitle(text: UserText.removeDeviceConfirmTitleImproved(device.name))
                    SyncUIViews.CenteredBody(text: UserText.removeDeviceConfirmMessageImproved(device.name))
                } else {
                    SyncUIViews.DialogTitle(text: UserText.removeDeviceConfirmTitle)
                    SyncUIViews.CenteredMarkdownBody(text: UserText.removeDeviceConfirmMessage(device.name))
                }
            }
        } buttons: {
            Spacer()

            Button(UserText.cancel) {
                if let onCancel {
                    onCancel()
                } else {
                    model.cancelPressed()
                }
            }
            .buttonStyle(DismissActionButtonStyle(stateColors: .themedDismissButton))
            .disabled(isRemoving)

            Button {
                remove()
            } label: {
                HStack(spacing: 6) {
                    if isRemoving {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(model.isImprovedPairingFlowEnabled ? UserText.removeDeviceConfirmButtonImproved : UserText.removeDeviceConfirmButton)
                }
            }
            .buttonStyle(DismissActionButtonStyle(textColor: Color(designSystemColor: .destructivePrimary),
                                                  stateColors: .themedDismissButton))
            .disabled(isRemoving)
        }
    }

    private func remove() {
        guard !isRemoving else { return }
        isRemoving = true
        model.delegate?.removeDeviceConfirmed(device)
    }
}

#if DEBUG
#Preview("This Device") {
    RemoveDeviceView(device: SyncDevice(kind: .current, name: "Work Laptop", id: "current-device"))
        .environmentObject(ManagementDialogModel())
}

#Preview("Other Device") {
    RemoveDeviceView(device: SyncDevice(kind: .mobile, name: "Androidz", id: "mobile-device"))
        .environmentObject(ManagementDialogModel())
}

#Preview("Improved Pairing Flow") {
    RemoveDeviceView(device: SyncDevice(kind: .current, name: "Work Laptop", id: "current-device"))
        .environmentObject({
            let model = ManagementDialogModel()
            model.isImprovedPairingFlowEnabled = true
            return model
        }())
}
#endif
