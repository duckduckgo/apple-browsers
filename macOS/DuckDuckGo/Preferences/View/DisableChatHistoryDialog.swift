//
//  DisableChatHistoryDialog.swift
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

import AppKit
import SwiftUI
import SwiftUIExtensions

struct DisableChatHistoryDialog: ModalView {

    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager
    @Environment(\.dismiss) private var dismiss

    var confirmed: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(.disableChatHistoryPictogram)
                .resizable()
                .frame(width: 64, height: 64)

            VStack(spacing: 8) {
                Text(UserText.aiChatDisableChatHistoryConfirmationTitle)
                    .multilineTextAlignment(.center)
                    .fixMultilineScrollableText()
                    .font(.system(size: 15).weight(.semibold))

                Text(UserText.aiChatDisableChatHistoryConfirmationMessage)
                    .multilineTextAlignment(.center)
                    .fixMultilineScrollableText()
                    .font(.system(size: 13))
                    .foregroundColor(Color(designSystemColor: .textSecondary, palette: themeManager.designColorPalette))
            }
            .padding(.bottom, 8)

            VStack(spacing: 8) {
                Button {
                    confirmed?()
                    dismiss()
                } label: {
                    Text(UserText.aiChatDisableChatHistoryConfirmationButton)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                }
                .buttonStyle(DestructiveActionButtonStyle(enabled: true, topPadding: 0, bottomPadding: 0, pillShape: true))

                Button {
                    dismiss()
                } label: {
                    Text(UserText.cancel)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                }
                .buttonStyle(StandardButtonStyle(topPadding: 0, bottomPadding: 0, pillShape: true))
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 260)
        .background(Color(designSystemColor: .surfaceSecondary, palette: themeManager.designColorPalette))
    }
}
