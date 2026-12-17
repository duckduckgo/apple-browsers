//
//  ScheduledTaskStore.swift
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

struct ScheduledTaskStoreContents: Codable, Equatable {
    var tasks: [ScheduledTask] = []
    var runLog: [ScheduledTaskRunLogEntry] = []
}

/// One JSON file in the app group. Only the agent writes it.
struct ScheduledTaskStore {

    static let fileName = "scheduled-tasks.json"
    static let maxRunLogEntries = 200

    let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    init?(appGroup: String) {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        self.init(fileURL: container.appendingPathComponent(Self.fileName))
    }

    func load() -> ScheduledTaskStoreContents {
        guard let data = try? Data(contentsOf: fileURL),
              let contents = try? ScheduledTaskCoding.decoder().decode(ScheduledTaskStoreContents.self, from: data) else {
            return ScheduledTaskStoreContents()
        }
        return contents
    }

    func save(_ contents: ScheduledTaskStoreContents) throws {
        var contents = contents
        contents.runLog = Array(contents.runLog.suffix(Self.maxRunLogEntries))
        let encoder = ScheduledTaskCoding.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(contents).write(to: fileURL, options: .atomic)
    }
}
