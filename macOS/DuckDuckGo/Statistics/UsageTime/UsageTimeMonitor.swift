//
//  UsageTimeMonitor.swift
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
import Combine
import os.log
import PixelKit
import Suggestions

extension UsageActivity {
    @MainActor
    func record() {
        Application.appDelegate?.usageTimeMonitor?.handle(.activity(self))
    }

    static func fromSubmission(url: URL, suggestion: Suggestion? = nil) -> Self? {
        switch suggestion {
        case .internalPage, .openTab: return nil
        case .bookmark: return .bookmark
        case .phrase, .unknown, .askAIChat: return .search
        case .historyEntry, .website, .none:
            return url.isDuckDuckGoSearch && !url.isDuckAIURL ? .search : .address
        }
    }
}

/// AppKit supplies ordered events on the main thread. The worker owns the tracker and the file store.
final class UsageTimeMonitor {
    private let queue = DispatchQueue(label: "com.duckduckgo.usage-time")
    private let now: () -> UsageTimeReading
    private let store: UsageDayStore
    private let loadInstallDate: () -> Date?
    @MainActor private var cachedInstallDate: Date?
    private var tracker = UsageTimeTracker()
    private var lastReportCheck: TimeInterval?
    private var ticksSinceReportCheck = 0
    private var inputMonitor: Any?
    private var subscriptions = Set<AnyCancellable>()
    private var timer: AnyCancellable?
    @MainActor private lazy var mediaMonitor = UsageMediaMonitor { [weak self] playing in
        self?.handle(.media(playing))
    }
#if DEBUG
    @MainActor private var previewTimer: AnyCancellable?

    @MainActor var isPreviewingEvery30Seconds: Bool { previewTimer != nil }

    @MainActor
    func togglePreviewEvery30Seconds(
        ticks: AnyPublisher<Date, Never> = Timer.publish(every: 30, on: .main, in: .common).autoconnect().eraseToAnyPublisher()
    ) {
        if isPreviewingEvery30Seconds {
            previewTimer = nil
        } else {
            previewTimer = ticks.sink { [weak self] _ in self?.preview() }
        }
    }
#endif

    init(directory: URL, now: @escaping () -> UsageTimeReading = UsageTimeReading.now,
         pixelFiring: PixelKitFiring? = PixelKit.shared, loadInstallDate: @escaping () -> Date? = { nil }) {
        self.now = now
        self.loadInstallDate = loadInstallDate
        store = UsageDayStore(directory: directory) {
            pixelFiring?.fire(UsageTimeStoreDiscardedPixel(), frequency: .standard)
        }
    }

    @MainActor
    func start() {
        guard timer == nil else { return }
        handle(.start, installDay: installDate())
        startMediaSampling()
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                           .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            if NSApp.isActive, event.window?.windowController is MainWindowController {
                self?.handle(.input)
            }
            return event
        }
        NotificationCenter.default.publisher(for: .aiChatUserDidSubmitPrompt)
            .sink { [weak self] _ in self?.handle(.activity(.duckAI)) }.store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in
                self?.handle(.stop)
                self?.mediaMonitor.stop()
            }.store(in: &subscriptions)
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                handle(.start, installDay: installDate())
                startMediaSampling()
                scheduleCheckpoints()
            }.store(in: &subscriptions)
        scheduleCheckpoints()
    }

    @MainActor
    private func startMediaSampling() {
        mediaMonitor.start { [weak self] in self?.handle(.tick) }
    }

    @MainActor
    private func scheduleCheckpoints() {
        timer = Timer.publish(every: 60, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                handle(.checkpoint, installDay: installDate())
            }
    }

    @MainActor
    private func installDate() -> Date? {
        if cachedInstallDate == nil { cachedInstallDate = loadInstallDate() }
        return cachedInstallDate
    }

    func handle(_ event: UsageTimeTracker.Event, installDay: Date? = nil) {
        let reading = now()
        queue.async { self.process(event, at: reading, installDay: installDay) }
    }

    private func process(_ event: UsageTimeTracker.Event, at reading: UsageTimeReading, installDay: Date?) {
        let increments = tracker.record(event, at: reading)
        guard !increments.isEmpty else { return }
        let newDay = store.add(increments)
        if event == .checkpoint { ticksSinceReportCheck += 1 }
        let intervalElapsed = reading.uptime - (lastReportCheck ?? 0) >= 300
        let check = event == .start || (event == .checkpoint && (ticksSinceReportCheck >= 5 || intervalElapsed))
        if check {
            lastReportCheck = reading.uptime
            ticksSinceReportCheck = 0
        }
        guard newDay || check || event == .checkpoint || event == .stop else { return }
        do {
            try store.restore()
            let deliveries = try store.checkpoint(at: reading.date, finalize: check ? { record in
                record.reportIfEligible(asOf: reading.date, windows: self.store.windowReport(for: record, installDay: installDay))
            } : nil)
            for delivery in deliveries {
                log(delivery.payload, preview: false)
            }
        } catch {
            Logger.general.error("Usage-time checkpoint failed")
        }
    }

    @MainActor
    func stopForQuit() {
#if DEBUG
        previewTimer = nil
#endif
        timer = nil
        subscriptions.removeAll()
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
        inputMonitor = nil
        let reading = now()
        queue.sync {
            store.add(tracker.record(.stop, at: reading))
            do {
                try store.checkpoint(at: reading.date)
            } catch {
                Logger.general.error("Usage-time quit checkpoint failed")
            }
        }
        mediaMonitor.stop()
    }

    @MainActor
    func preview(completion: ((DailyUsagePayload) -> Void)? = nil) {
        let reading = now()
        let installDay = installDate()
        queue.async {
            var snapshot = self.tracker
            let today = UsageTimeTracker.calendar.startOfDay(for: reading.date)
            var projected: [Date: UsageDayRecord] = [:]
            for increment in snapshot.record(.checkpoint, at: reading) {
                let day = UsageTimeTracker.calendar.startOfDay(for: increment.start)
                var record = projected[day] ?? self.store.days[day] ?? UsageDayRecord(firstSignal: increment.start)
                record.add(increment)
                projected[day] = record
            }
            let record = projected[today] ?? self.store.days[today] ?? UsageDayRecord(firstSignal: reading.date)
            let windows = self.store.windowReport(for: record, installDay: installDay, projectedDays: projected)
            let payload = DailyUsagePayload(record: record, windows: windows)
            self.log(payload, preview: true)
            completion?(payload)
        }
    }

    private func log(_ payload: DailyUsagePayload, preview: Bool) {
        guard let data = try? JSONEncoder().encode(payload), let json = String(data: data, encoding: .utf8) else { return }
        if preview {
            Logger.general.notice("Usage time preview: \(json, privacy: .public)")
        } else {
            Logger.general.notice("m_mac_usage_time_daily \(json, privacy: .public)")
        }
    }
}
