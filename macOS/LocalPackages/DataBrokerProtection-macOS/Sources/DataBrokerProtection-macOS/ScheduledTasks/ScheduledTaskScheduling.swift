//
//  ScheduledTaskScheduling.swift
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

/// The rules for which jobs are due and when each runs next. Pure, so the agent's timing is testable without a clock.
public enum ScheduledTaskScheduling {

    public static let minimumIntervalMinutes = 15
    public static let defaultIntervalMinutes = 60

    public static func dueTasks(in tasks: [ScheduledTask], now: Date) -> [ScheduledTask] {
        tasks.filter { $0.status == .active && ($0.nextRunAt.map { $0 <= now } ?? false) }
    }

    /// Missed runs collapse into one: the next run counts from `now`, never from the planned time.
    public static func nextRunAt(after now: Date, for task: ScheduledTask) -> Date? {
        guard task.kind != .reminder, let minutes = task.intervalMinutes else { return nil }
        return now.addingTimeInterval(TimeInterval(minutes) * 60)
    }

    /// Nil when the job is not usable: a watch needs an http(s) URL, a reminder needs a time.
    public static func makeTask(from new: NewScheduledTask, id: String, now: Date) -> ScheduledTask? {
        let title = new.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        switch new.kind {
        case .reminder:
            guard let notifyAt = new.notifyAt else { return nil }
            return ScheduledTask(id: id, kind: .reminder, title: title, url: validURL(new.url), nextRunAt: notifyAt)
        case .prompt:
            guard let prompt = new.prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty else { return nil }
            let minutes = max(new.intervalMinutes ?? defaultIntervalMinutes, minimumIntervalMinutes)
            return ScheduledTask(id: id, kind: .prompt, title: title, prompt: prompt, intervalMinutes: minutes,
                                 nextRunAt: now.addingTimeInterval(TimeInterval(minutes) * 60))
        case .priceWatch, .stockWatch:
            guard let url = validURL(new.url) else { return nil }
            let minutes = max(new.intervalMinutes ?? defaultIntervalMinutes, minimumIntervalMinutes)
            return ScheduledTask(id: id,
                                 kind: new.kind,
                                 title: title,
                                 url: url,
                                 targetPrice: new.kind == .priceWatch ? new.targetPrice : nil,
                                 currency: new.currency,
                                 intervalMinutes: minutes,
                                 nextRunAt: now)
        }
    }

    private static func validURL(_ string: String?) -> String? {
        guard let string, let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return string
    }
}
