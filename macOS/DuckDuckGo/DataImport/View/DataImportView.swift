//
//  DataImportView.swift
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

import AppKit
import BrowserServicesKit
import DesignResourcesKitIcons
import PixelKit
import PrivacyConfig
import SwiftUI
import UIComponents
import UniformTypeIdentifiers
import SwiftUIExtensions

@MainActor
struct DataImportView: ModalView {
    @Environment(\.dismiss) private var dismiss

    @State var model: DataImportViewModel

    let importFlowLauncher: DataImportFlowRelaunching

    @State private var isInternalUser = false
    let internalUserDecider: InternalUserDecider = Application.appDelegate.internalUserDecider
    let windowControllersManager: WindowControllersManagerProtocol = Application.appDelegate.windowControllersManager

    private let syncFeatureVisibility: SyncFeatureVisibility
    private let pinningManager: PinningManager

    init(model: DataImportViewModel? = nil, importFlowLauncher: DataImportFlowRelaunching, syncFeatureVisibility: SyncFeatureVisibility, pinningManager: PinningManager) {
        let model = model ?? DataImportViewModel(syncFeatureVisibility: syncFeatureVisibility)
        self._model = State(initialValue: model)
        self.importFlowLauncher = importFlowLauncher
        self.syncFeatureVisibility = syncFeatureVisibility
        self.pinningManager = pinningManager
    }

    struct ProgressState {
        let text: String?
        let fraction: Double?
        let updated: CFTimeInterval
    }
    @State private var progress: ProgressState?

#if DEBUG
    @State private var debugViewDisabled: Bool = true
#endif

    @State private var areErrorsExpanded = false

    private var errorMessages: [String] {
        model.errors.flatMap { errorsByDataType in
            DataImport.DataType.allCases.compactMap { dataType in
                errorsByDataType[dataType].map { "\(dataType.rawValue.uppercased()): \($0)" }
            }
        }
    }

    private var shouldShowDebugView: Bool {
#if DEBUG
        return !debugViewDisabled || !errorMessages.isEmpty
#else
        return !errorMessages.isEmpty && isInternalUser
#endif
    }

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            switch model.screen {
            case .sourceAndDataTypesPicker:
                ImportSourcePickerView(
                    availableSources: model.visibleImportSources,
                    selectedSource: model.importSource,
                    selectedImportTypes: Array(model.pickerSelectedDataTypes),
                    selectableImportTypes: Array(model.pickerSelectableDataTypes),
                    shouldShowSyncFeature: syncFeatureVisibility.shouldShowSyncFeature,
                    isPickerExpanded: model.isPickerExpanded,
                    onSourceSelected: { source in
                        model.update(with: source)
                    },
                    onTypesSelected: { types in
                        model.selectDataTypes(types)
                    },
                    onSyncSelected: {
                        model.launchSync(using: dismiss.callAsFunction) {
                            importFlowLauncher.relaunchDataImport(model: model)
                        }
                    },
                    onExpandedStateChanged: { isExpanded in
                        model.isPickerExpanded = isExpanded
                    }
                )
            case .profilePicker:
                NewProfilePickerView(
                    profiles: model.browserProfiles?.validImportableProfiles ?? [],
                    selectedProfile: model.selectedProfile
                ) { profile in
                    model.selectProfile(profile)
                }
            case .fileImport(let dataType, let summary):
                FileImportScreenView(
                    importSource: model.importSource,
                    kind: .individual(dataType: dataType),
                    summary: summary,
                    isSelectFileButtonDisabled: model.isSelectFileButtonDisabled,
                    selectFile: { model.selectFile() },
                    onFileDrop: { model.initiateImport(fileURL: $0) }
                )
            case .archiveImport(let dataTypes, let summary):
                FileImportScreenView(
                    importSource: model.importSource,
                    kind: .archive(dataTypes: dataTypes),
                    summary: summary,
                    isSelectFileButtonDisabled: model.isSelectFileButtonDisabled,
                    selectFile: { model.selectFile() },
                    onFileDrop: { model.initiateImport(fileURL: $0) }
                )
            case .moreInfo:
                NewImportMoreInfoView()
            case .getFileReadPermission(let url):
                RequestFilePermissionView(source: model.importSource, url: url, requestDataDirectoryPermission: SafariDataImporter.requestDataDirectoryPermission) { _ in
                    model.initiateImport()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            case .getDirectoryReadPermission:
                RequestDirectoryReadPermissionView(source: model.importSource)
            case .directoryReadPermissionCancelled:
                RequestDirectoryReadPermissionView(source: model.importSource, mode: .retryAfterCancel)
            case .directoryReadPermissionDenied:
                RequestDirectoryReadPermissionView(source: model.importSource, mode: .retryAfterError)
            case .passwordEntryHelp:
                PasswordEntryRetryPromptView()
            case .summary(let summary):
                NewImportSummaryView(
                    summary: summary,
                    isHistoryImportEnabled: model.isHistoryImportEnabled,
                    sourceImage: model.importSource.importSourceImage ?? DesignSystemImages.Color.Size24.document,
                    reportModel: $model.reportModel,
                    pinningManager: pinningManager,
                    onAddExtension: { listing in
                        // A tab opened under the sheet stays blocked, so the flow finishes first.
                        model.performAction(for: .done, dismiss: dismiss.callAsFunction)
                        windowControllersManager.show(url: listing.storeURL, source: .ui, newTab: true, selected: true)
                    }
                ) { type in
                    model.showSummaryDetail(summary: summary, type: type)
                }
            case .summaryDetail(let summary, _):
                // This view is currently only used for passwords
                if let result = summary[.passwords] {
                    DataImportSummaryDetailView(result: result)
                } else {
                    EmptyView()
                }
            }

            // if import in progress…
            if let importProgress = model.importProgress, !model.shouldHideProgress {
                progressView(importProgress)
                    .padding(.leading, 20)
                    .padding(.trailing, 20)
                    .padding(.bottom, 8)
            }

            viewFooter()
                .padding(.bottom, 26)
                .padding(.horizontal, 20)

            if shouldShowDebugView {
                debugView()
            }
        }
        .font(.system(size: 13))
        .frame(width: 420)
        .fixedSize()
        .background(
            Color(designSystemColor: .surfaceSecondary)
        )
        .onReceive(internalUserDecider.isInternalUserPublisher.removeDuplicates()) {
            isInternalUser = $0
        }
        .onChange(of: model.importTaskId) { _ in
            NotificationCenter.default.post(name: .dataImportStarted, object: nil)
            Task {
                if let importProgress = model.importProgress {
                    await handleImportProgress(importProgress)
                }
            }
        }
    }

    private func progressView(_ progress: TaskProgress<DataImportViewModel, Never, DataImportProgressEvent>) -> some View {
        // Progress bar with label: Importing [bookmarks|passwords]…
        ProgressView(value: self.progress?.fraction) {
            Text(self.progress?.text ?? "")
        }
    }

    // under line buttons
    private func viewFooter() -> some View {
        HStack(spacing: 8) {
            if !model.shouldHidePasswordExplainerView {
                passwordsExplainerView()
            }
            Spacer()
            ForEach(Array(model.buttons.enumerated()), id: \.offset) { _, button in
                Button {
                    model.performAction(for: button, dismiss: dismiss.callAsFunction)
                } label: {
                    Text(button.title(dataType: model.screen.fileImportDataType))
                        .frame(minWidth: 80 - 16 - 1)
                }
                .ifLet(button.shortcut) { $0.keyboardShortcut($1) }
                .disabled(button.isDisabled)
                .applyFooterButtonStyle(for: button)
            }
        }
        .opacity(model.shouldHideFooter ? 0 : 1)
    }

    @State private var showPasswordsExplainerPopover = false
    @State private var popoverCloseTask: Task<Void, Never>?

    private func passwordsExplainerView() -> some View {
        HStack(spacing: 8) {
            ZStack(alignment: .center) {
                // Invisible rectangle to push the popover away from the icon slightly
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 16, height: 24)
                    .popover(isPresented: $showPasswordsExplainerPopover, arrowEdge: .bottom) {
                        Text(model.isPasswordManagerAutolockEnabled ? UserText.importLoginsPasswordsExplainer : UserText.importLoginsPasswordsExplainerAutolockOff)
                            .padding()
                            .frame(width: 280)
                    }

                Image(nsImage: DesignSystemImages.Glyphs.Size16.lock)
                    .renderingMode(.template)
                    .foregroundColor(Color(designSystemColor: showPasswordsExplainerPopover ? .iconsPrimary : .iconsTertiary))
            }
            Text(UserText.importLoginsPasswordsExplainerEncrypted)
                .font(.system(size: 11))
                .foregroundColor(Color(designSystemColor: showPasswordsExplainerPopover ? .iconsPrimary : .iconsTertiary))

        }
        .padding(8) // Increase the hit area of the view by 8px on all sides
        .contentShape(Rectangle())
        .padding(-8)
        .onHover { isHovering in
            popoverCloseTask?.cancel()

            if isHovering {
                showPasswordsExplainerPopover = true
            } else {
                popoverCloseTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    if !Task.isCancelled {
                        showPasswordsExplainerPopover = false
                    }
                }
            }
        }
    }

    private func handleImportProgress(_ progress: TaskProgress<DataImportViewModel, Never, DataImportProgressEvent>) async {
        // receive import progress update events
        // the loop is completed on the import task
        // cancellation/completion or on did disappear
        for await event in progress {
            switch event {
            case .progress(let progress):
                let currentTime = CACurrentMediaTime()
                // throttle progress updates
                if (self.progress?.updated ?? 0) < currentTime - 0.2 {
                    self.progress = .init(text: progress.description,
                                          fraction: progress.fraction,
                                          updated: currentTime)
                }

                // update view model on completion
            case .completed(.success(let newModel)):
                self.model = newModel
            }
        }
    }

    private func debugView() -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 10) {
#if DEBUG
                Text("DEBUG:" as String).bold()
                    .padding(.top, 10)
                    .padding(.leading, 20)

                ForEach(model.selectableImportTypes.filter(model.selectedDataTypes.contains), id: \.self) { selectedDataType in
                    failureReasonPicker(for: selectedDataType)
                        .padding(.leading, 20)
                        .padding(.trailing, 20)
                }

                if !errorMessages.isEmpty {
                    Divider()
                }
#endif

                if !errorMessages.isEmpty {
                    errorsView(errorMessages)
                }
            }
            Spacer()
            Button {
#if DEBUG
                debugViewDisabled = true
#endif
                model.errors.removeAll()
            } label: {
                Image(.closeLarge)
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .background(Color(NSColor(red: 1, green: 0, blue: 0, alpha: 0.2)))
    }

    private func errorsView(_ messages: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                areErrorsExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: messages.count == 1 ? "1 error" : "\(messages.count) errors").bold()
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(areErrorsExpanded ? 90 : 0))
                }
            }
            .buttonStyle(.link)

            if areErrorsExpanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(messages.indices, id: \.self) { idx in
                            Text(verbatim: messages[idx])
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(height: 100)
            }
        }
        .padding(.vertical, 10)
        .padding(.leading, 20)
    }

#if DEBUG
    private var noFailure: String { "No failure" }
    private var zeroSuccess: String { "Success (0 imported)" }
    private var allFailureReasons: [String?] {
        [noFailure, zeroSuccess, nil] + DataImport.ErrorType.allCases.map { $0.rawValue }
    }

    private func failureReasonPicker(for dataType: DataImport.DataType) -> some View {
        Picker(selection: Binding {
            allFailureReasons.firstIndex(where: { failureReason in
                model.testImportResults[dataType]?.error?.errorType.rawValue == failureReason
                || (failureReason == zeroSuccess && model.testImportResults[dataType] == .success(.empty))
                || (failureReason == noFailure && model.testImportResults[dataType] == nil)
            })!
        } set: { newValue in
            let reason = allFailureReasons[newValue]!
            switch reason {
            case noFailure: model.testImportResults[dataType] = nil
            case zeroSuccess: model.testImportResults[dataType] = .success(.empty)
            default:
                let errorType = DataImport.ErrorType(rawValue: reason)!
                let error = DataImportViewModel.TestImportError(action: dataType.importAction, errorType: errorType)
                model.testImportResults[dataType] = .failure(error)
            }
        }) {
            ForEach(allFailureReasons.indices, id: \.self) { idx in
                if let failureReason = allFailureReasons[idx] {
                    Text(failureReason)
                } else {
                    Divider()
                }
            }
        } label: {
            Text("\(dataType.displayName) import error:" as String)
                .frame(width: 150, alignment: .leading)
        }
    }
#endif

}

extension DataImportProgressEvent {

    var fraction: Double? {
        switch self {
        case .initial:
            nil
        case .importingBookmarks(numberOfBookmarks: _, fraction: let fraction):
            fraction
        case .importingPasswords(numberOfPasswords: _, fraction: let fraction):
            fraction
        case .importingCreditCards(numberOfCreditCards: _, fraction: let fraction):
            fraction
        case .importingHistory(numberOfVisits: _, fraction: let fraction):
            fraction
        case .done:
            nil
        }
    }

    var description: String? {
        switch self {
        case .initial:
            nil
        case .importingBookmarks(numberOfBookmarks: let num, fraction: _):
            UserText.importingBookmarks(num)
        case .importingPasswords(numberOfPasswords: let num, fraction: _):
            UserText.importingPasswords(num)
        case .importingCreditCards(numberOfCreditCards: let num, fraction: _):
            UserText.importingCreditCards(num)
        case .importingHistory(numberOfVisits: let num, fraction: _):
            UserText.importingHistory(num)
        case .done:
            nil
        }
    }

}

extension DataImportViewModel.ButtonType {

    var shortcut: KeyboardShortcut? {
        switch self {
        case .initiateImport: .defaultAction
        case .selectFile: .defaultAction
        case .skip: .cancelAction
        case .cancel: .cancelAction
        case .cancelImport: .cancelAction
        case .back: .cancelAction
        case .close: .cancelAction
        case .done: .cancelAction
        case .submit: .defaultAction
        case .continue: .defaultAction
        case .sync: .defaultAction
        case .grantDirectoryAccess: .defaultAction
        case .showSystemPasswordPrompt: .defaultAction
        }
    }

    var isPrimaryAction: Bool {
        shortcut == .defaultAction
    }
}

private extension View {

    @ViewBuilder
    func applyFooterButtonStyle(for button: DataImportViewModel.ButtonType) -> some View {
        if button.isPrimaryAction {
            buttonStyle(DefaultActionButtonStyle(enabled: !button.isDisabled, stateColors: .themedActionButton))
        } else {
            buttonStyle(DismissActionButtonStyle(stateColors: .themedDismissButton))
        }
    }
}

extension DataImportViewModel.ButtonType {

    func title(dataType: DataImport.DataType?) -> String {
        switch self {
        case .initiateImport:
            UserText.importNowButtonTitle
        case .skip:
            switch dataType {
            case .some(.bookmarks):
                UserText.skipBookmarksImport
            case .some(.passwords):
                UserText.skipPasswordsImport
            case .some(.creditCards), .some(.history), nil: // Shouldn't really happen
                UserText.cancel
            }
        case .cancel:
            UserText.cancel
        case .cancelImport:
            UserText.importBrowserDataRequestAccessDeniedCancelTitle
        case .back:
            UserText.navigateBack
        case .done:
            UserText.done
        case .submit:
            UserText.submitReport
        case .continue:
            UserText.continue
        case .selectFile:
            UserText.importDataSelectFileButtonTitle
        case .sync:
            UserText.importDataCompleteSyncButtonTitle
        case .close:
            UserText.close
        case .grantDirectoryAccess(let source):
            UserText.importBrowserDataRequestAccessButton(for: source)
        case .showSystemPasswordPrompt:
            UserText.passwordEntryHelpShowMacOSMessageButton
        }
    }

}
