//
//  CrashReportPrompt.swift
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

import UIKit

/// The crash report opt-in sheet as a launch prompt. A crash report arrives early in a launch, so the sheet
/// waits for launch handling, including the after-inactivity treatment, and opens over wherever the user lands.
@MainActor
final class CrashReportPrompt {

    /// Presents the sheet from `anchor`, calling `didClose` once however it closes. Returns whether it was presented.
    typealias Presentation = (_ anchor: UIViewController, _ didClose: @escaping () -> Void) -> Bool

    /// Returns nil while the sheet has to wait.
    var anchorProvider: (() -> UIViewController?)?

    private(set) var isPresenting = false
    private var pendingPresentation: Presentation?
    private var closeActions: [() -> Void] = []

    /// Shows the sheet now if launch prompts can be shown, otherwise with the next launch prompts.
    func enqueue(_ presentation: @escaping Presentation) {
        pendingPresentation = presentation
        presentIfNeeded()
    }

    /// Returns whether the sheet is on screen, or was just presented.
    @discardableResult
    func presentIfNeeded() -> Bool {
        guard !isPresenting else {
            return true
        }

        guard let presentation = pendingPresentation, let anchor = anchorProvider?() else {
            return false
        }

        pendingPresentation = nil
        isPresenting = presentation(anchor) { [weak self] in
            self?.didClose()
        }
        return isPresenting
    }

    /// Runs `action` once the sheet on screen closes. Returns false, keeping nothing, when none is.
    func runOnceClosed(_ action: @escaping () -> Void) -> Bool {
        guard isPresenting else {
            return false
        }

        closeActions.append(action)
        return true
    }

    private func didClose() {
        guard isPresenting else {
            return
        }

        isPresenting = false
        let actions = closeActions
        closeActions = []
        actions.forEach { $0() }
    }

}
