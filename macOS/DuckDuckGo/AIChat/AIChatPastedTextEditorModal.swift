//
//  AIChatPastedTextEditorModal.swift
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
import DesignResourcesKit
import DesignResourcesKitIcons
import SwiftUI
import SwiftUIExtensions

/// Edit dialog for a pasted-text chip, laid out like `AIChatAttachTabsModal`.
struct AIChatPastedTextEditorModal: ModalView {

    private enum Layout {
        static let width: CGFloat = 480
        static let textHeight: CGFloat = 240
    }

    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var viewModel: AIChatPastedTextEditorViewModel

    init(viewModel: AIChatPastedTextEditorViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(UserText.aiChatPastedTextAttachmentTitle)
                .font(.system(size: 16).weight(.bold))
                .foregroundColor(Color(designSystemColor: .textPrimary))
                .padding(.horizontal, 20)
                .padding(.top, 20)

            Text(UserText.aiChatPastedTextEditorSubtitle)
                .font(.system(size: 13))
                .foregroundColor(Color(designSystemColor: .textSecondary))
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 14)

            AIChatPastedTextEditorTextView(text: $viewModel.text)
                .frame(height: Layout.textHeight)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(designSystemColor: .surfaceTertiary, palette: themeManager.designColorPalette)))
                .padding(.horizontal, 20)

            footer
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 14)

            Divider()

            HStack(spacing: 8) {
                Button {
                    dismiss()
                } label: {
                    Text(UserText.cancel)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                }
                .buttonStyle(StandardButtonStyle(topPadding: 0, bottomPadding: 0, pillShape: true))
                .keyboardShortcut(.cancelAction)

                Button {
                    viewModel.save()
                    dismiss()
                } label: {
                    Text(UserText.aiChatPastedTextEditorSave)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                }
                .buttonStyle(DefaultActionButtonStyle(enabled: viewModel.canSave, topPadding: 0, bottomPadding: 0, pillShape: true))
                .disabled(!viewModel.canSave)
                .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: Layout.width)
        .background(Color(designSystemColor: .surfaceSecondary, palette: themeManager.designColorPalette))
    }

    private var footer: some View {
        let isOver = viewModel.excess != nil
        return HStack(spacing: 4) {
            if isOver {
                Image(nsImage: DesignSystemImages.Glyphs.Size16.alert)
                    .renderingMode(.template)
            }
            Text(viewModel.footerText)
                .font(.system(size: 13))
        }
        .foregroundColor(Color(designSystemColor: isOver ? .destructivePrimary : .textSecondary))
    }
}

/// A plain-text area that opens focused with the caret after the last character, which `TextEditor` can't do.
private struct AIChatPastedTextEditorTextView: NSViewRepresentable {

    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.delegate = context.coordinator
        textView.string = text
        textView.setAccessibilityLabel(UserText.aiChatPastedTextAttachmentTitle)
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
            textView.scrollRangeToVisible(textView.selectedRange())
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}
