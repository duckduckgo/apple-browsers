//
//  LongPressLinkAttachmentManager.swift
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

@MainActor
final class LongPressLinkAttachmentManager {

    private struct Attachment {
        let id: UUID
        let mode: BrowsingMode
        let page: TabViewController?
        let task: Task<Void, Never>

        @MainActor
        func cancel(keeping reusedPage: TabViewController? = nil) {
            task.cancel()
            if let page, page !== reusedPage {
                page.retireLinkAttachmentPage()
            }
        }
    }

    private var attachments: [ObjectIdentifier: Attachment] = [:]

    func start(from source: Tab,
               page: TabViewController?,
               operation: @escaping @MainActor () async -> Void) {
        let sourceID = ObjectIdentifier(source)
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            defer {
                if self?.attachments[sourceID]?.id == id {
                    self?.attachments[sourceID] = nil
                }
            }
            guard !Task.isCancelled else { return }
            await operation()
        }
        let attachment = Attachment(id: id, mode: source.mode, page: page, task: task)
        attachments.updateValue(attachment, forKey: sourceID)?.cancel(keeping: page)
    }

    func cancel(from source: Tab) {
        attachments.removeValue(forKey: ObjectIdentifier(source))?.cancel()
    }

    func willStartBurning(fireRequest: FireRequest) {
        guard fireRequest.options.contains(.data) else { return }

        let mode: BrowsingMode?
        switch fireRequest.scope {
        case .all:
            mode = nil
        case .normalMode:
            mode = .normal
        case .fireMode:
            mode = .fire
        case .tab(let viewModel):
            // Link pages in the same mode use the same website data store.
            mode = viewModel.tab.mode
        }
        for (sourceID, attachment) in attachments where mode == nil || attachment.mode == mode {
            attachments.removeValue(forKey: sourceID)?.cancel()
        }
    }
}
