//
//  DuckAISharedInput.swift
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

import AIChat
import Core
import Foundation

/// Where a link from Ask Duck.ai in the share sheet goes.
enum DuckAIShareRoute: Equatable {
    /// A new Duck.ai tab with the shared files and text waiting in its input.
    case attach
    /// A new tab with the address bar in Duck.ai mode and the shared files and text waiting in it (iPad without
    /// the full-tab chat input, with the Search / Duck.ai toggle on).
    case attachInAddressBar
    /// Ask to turn Duck.ai on first.
    case askToTurnOnDuckAI
    /// A new Duck.ai chat with only the shared text as an unsent prompt: nothing on this device can take files.
    case textOnly

    static func route(isDuckAIEnabled: Bool, hasNativeChatInput: Bool, addressBarTakesFiles: Bool) -> DuckAIShareRoute {
        guard isDuckAIEnabled else { return .askToTurnOnDuckAI }
        if hasNativeChatInput { return .attach }
        return addressBarTakesFiles ? .attachInAddressBar : .textOnly
    }
}

/// A share read back from the store into memory, ready for the Duck.ai input.
struct DuckAISharedInput: Sendable {

    struct File: Sendable {
        let kind: DuckAISharedContent.File.Kind
        let fileName: String
        let mimeType: String
        let data: Data
    }

    let files: [File]
    let text: String?
    /// Files the manifest lists that couldn't be read.
    let unreadableFileCount: Int

    /// Reads every listed file. Blocks on disk, so call it off the main thread.
    static func load(_ content: DuckAISharedContent, from store: DuckAISharedContentStore) -> DuckAISharedInput {
        var files: [File] = []
        var unreadableFileCount = 0
        for file in content.files {
            guard let kind = file.kind, let mimeType = file.mimeType,
                  let url = try? store.fileURL(for: file, contentID: content.id),
                  let data = try? Data(contentsOf: url) else {
                unreadableFileCount += 1
                continue
            }
            files.append(File(kind: kind, fileName: file.fileName, mimeType: mimeType, data: data))
        }
        return DuckAISharedInput(files: files, text: content.text, unreadableFileCount: unreadableFileCount)
    }

    /// The selected model when it takes every shared file, otherwise the first model the user can pick that does.
    /// Nil when no model takes them all. Uses the attachment policy's test: images need image upload, other files
    /// need their MIME type listed.
    func capableModel(in models: [AIChatModel], selectedModelID: String?) -> AIChatModel? {
        let capable = models.filter { model in
            model.entityHasAccess && files.allSatisfy { file in
                switch file.kind {
                case .image: return model.supportsImageUpload
                case .pdf: return model.supportedFileTypes.contains(file.mimeType)
                }
            }
        }
        return capable.first { $0.id == selectedModelID } ?? capable.first
    }
}
