//
//  AutofillDeleteButtonCell.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

struct AutofillDeleteButtonCell: View {
    let deleteButtonText: String
    let confirmationTitle: String
    var confirmationMessage: String = ""
    var confirmationButtonTitle: String
    var deleteButtonAccessibilityIdentifier: String?
    var confirmationButtonAccessibilityIdentifier: String?
    let onDelete: () -> Void
    
    @State private var actionSheetConfirmDeletePresented: Bool = false
    
    var body: some View {
        HStack {
            deleteButtonWithConfirmation
                .foregroundColor(Color.red)
                .accessibilityIdentifier(ifPresent: deleteButtonAccessibilityIdentifier)
        }
        .listRowBackground(Color(designSystemColor: .surfaceTertiary))
    }

    @ViewBuilder
    private var deleteButtonWithConfirmation: some View {
        if let confirmationButtonAccessibilityIdentifier {
            deleteButton
                .confirmationDialog(Text(confirmationTitle),
                                    isPresented: $actionSheetConfirmDeletePresented,
                                    titleVisibility: .visible) {
                    Button(confirmationButtonTitle, role: .destructive, action: onDelete)
                        .accessibilityIdentifier(confirmationButtonAccessibilityIdentifier)
                } message: {
                    Text(confirmationMessage)
                }
        } else {
            deleteButton
                .actionSheet(isPresented: $actionSheetConfirmDeletePresented, content: {
                    let deleteAction = ActionSheet.Button.destructive(Text(confirmationButtonTitle)) {
                        onDelete()
                    }
                    return ActionSheet(title: Text(confirmationTitle),
                                       message: Text(confirmationMessage),
                                       buttons: [deleteAction, ActionSheet.Button.cancel()])
                })
        }
    }

    private var deleteButton: some View {
        Button {
            actionSheetConfirmDeletePresented.toggle()
        } label: {
            HStack {
                Text(deleteButtonText)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

#Preview {
    List {
        AutofillDeleteButtonCell(
            deleteButtonText: "Delete Password",
            confirmationTitle: "Are you sure you want to delete this saved password?",
            confirmationButtonTitle: "Delete Password",
            onDelete: {}
        )
    }
}
