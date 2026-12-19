//
//  RemoveDeviceConfirmationAlert.swift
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

struct RemoveDeviceConfirmationAlert: ViewModifier {

    @Binding var isPresented: Bool
    let deviceName: String
    let onConfirm: () -> Void

    func body(content: Content) -> some View {
        content.alert(UserText.simplifiedRemoveDeviceConfirmTitle(deviceName), isPresented: $isPresented) {
            Button(UserText.cancelButton, role: .cancel) {}
            Button(UserText.simplifiedRemoveDeviceConfirmAction, role: .destructive, action: onConfirm)
                .accessibilityIdentifier("SyncRemoveDeviceConfirmButton")
        } message: {
            Text(UserText.simplifiedRemoveDeviceConfirmMessage(deviceName))
        }
    }
}

extension View {

    func removeDeviceConfirmationAlert(isPresented: Binding<Bool>,
                                       deviceName: String,
                                       onConfirm: @escaping () -> Void) -> some View {
        modifier(RemoveDeviceConfirmationAlert(isPresented: isPresented,
                                               deviceName: deviceName,
                                               onConfirm: onConfirm))
    }
}
