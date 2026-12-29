//
//  UTIAttachmentErrorSlot.swift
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

import Foundation
import UIKit

/// The footer's one attachment error. A temporary error wins for a few seconds, then any persistent one still set comes back.
@MainActor
final class UTIAttachmentErrorSlot {

    typealias Scheduler = (TimeInterval, DispatchWorkItem) -> Void

    static let temporaryDisplayDuration: TimeInterval = 6

    var onChange: (() -> Void)?

    private(set) var temporaryMessage: String?
    private(set) var persistentMessage: String?
    private let schedule: Scheduler
    private var temporaryHide: DispatchWorkItem?

    init(schedule: @escaping Scheduler = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }) {
        self.schedule = schedule
    }

    var message: String? { temporaryMessage ?? persistentMessage }

    /// The newest temporary error replaces the previous one and restarts the timer. It answers an action, so VoiceOver reads it.
    func showTemporary(_ message: String) {
        temporaryHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in self?.clearTemporary() }
        temporaryHide = hide
        schedule(Self.temporaryDisplayDuration, hide)
        UIAccessibility.post(notification: .announcement, argument: message)
        guard temporaryMessage != message else { return }
        temporaryMessage = message
        onChange?()
    }

    func clearTemporary() {
        temporaryHide?.cancel()
        temporaryHide = nil
        guard temporaryMessage != nil else { return }
        temporaryMessage = nil
        onChange?()
    }

    func setPersistent(_ message: String?) {
        guard persistentMessage != message else { return }
        persistentMessage = message
        onChange?()
    }

    /// Teardown: drops both errors without notifying.
    func reset() {
        dropTemporary()
        persistentMessage = nil
    }

    /// A pose change ends the moment a temporary error answered; the persistent one still applies.
    func dropTemporary() {
        temporaryHide?.cancel()
        temporaryHide = nil
        temporaryMessage = nil
    }

    /// A temporary error stacks under the terms and ahead of the attachment-privacy notice instead of being hidden by them.
    func footerItem(stackingWith items: [UTIFooterItem], mapper: UTIFooterMessageMapper = UTIFooterMessageMapper()) -> UTIFooterItem? {
        guard let message else { return nil }
        let type: UTIFooterItem.MessageType
        if temporaryMessage == nil {
            type = .error(.persistent)
        } else if items.contains(where: { if case .required = $0.type { true } else { false } }) {
            type = .required(blocksSend: false)
        } else {
            type = .error(.temporary)
        }
        return UTIFooterItem(id: .attachmentError, message: mapper.temporaryErrorMessage(message), type: type)
    }
}
