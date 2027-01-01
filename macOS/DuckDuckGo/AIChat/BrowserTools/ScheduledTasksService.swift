//
//  ScheduledTasksService.swift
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

import Combine
import DataBrokerProtection_macOS
import Foundation
import LoginItems

enum ScheduledTasksError: Error {
    /// The login item is waiting for the user in System Settings > Login Items.
    case needsApproval
    case agentUnavailable
    case invalidTask
}

/// The browser's side of scheduled jobs. The background agent owns and runs them; this asks it over XPC.
@MainActor
final class ScheduledTasksService {

    private let loginItem: LoginItem
    private let send: (ScheduledTasksRequest) async -> ScheduledTasksResponse?
    private let changes = PassthroughSubject<Void, Never>()
    private var changeObserver: DarwinNotificationObserver?

    /// Fires when the agent saved a change, including runs that happened while the browser was closed.
    var didChange: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }

    init(loginItem: LoginItem = .dbpBackgroundAgent,
         send: @escaping (ScheduledTasksRequest) async -> ScheduledTasksResponse? = { await DataBrokerProtectionManager.shared.scheduledTasksRequest($0) }) {
        self.loginItem = loginItem
        self.send = send
    }

    func list() async -> [ScheduledTask] {
        observeChangesIfNeeded()
        guard await loginItem.status().isEnabled else { return [] }
        return await send(.list)?.tasks ?? []
    }

    /// Registers the login item on the first job. The system may ask the user to approve it.
    func add(_ task: NewScheduledTask) async -> Result<ScheduledTask, ScheduledTasksError> {
        observeChangesIfNeeded()
        if await loginItem.status() != .enabled {
            do {
                try await loginItem.enable()
            } catch {
                return .failure(.agentUnavailable)
            }
            if await loginItem.status() == .requiresApproval { return .failure(.needsApproval) }
        }
        guard let response = await send(.add(task)) else { return .failure(.agentUnavailable) }
        guard let added = response.addedTask else { return .failure(.invalidTask) }
        return .success(added)
    }

    func update(taskId: String, action: ScheduledTaskAction) async -> [ScheduledTask]? {
        observeChangesIfNeeded()
        guard await loginItem.status().isEnabled else { return nil }
        return await send(.update(taskId: taskId, action: action))?.tasks
    }

    /// Creates a prompt job for the Scheduled page and returns the full list.
    func create(title: String, prompt: String, intervalMinutes: Int) async -> [ScheduledTask]? {
        let new = NewScheduledTask(kind: .prompt, title: title, prompt: prompt, intervalMinutes: intervalMinutes)
        guard case .success = await add(new) else { return nil }
        return await send(.list)?.tasks
    }

    func recordRun(taskId: String, chatId: String) async -> [ScheduledTask]? {
        observeChangesIfNeeded()
        guard await loginItem.status().isEnabled else { return nil }
        return await send(.recordRun(taskId: taskId, chatId: chatId))?.tasks
    }

    /// For the Debug menu.
    func send(debug request: ScheduledTasksRequest) async -> ScheduledTasksResponse? {
        await send(request)
    }

    private func observeChangesIfNeeded() {
        guard changeObserver == nil else { return }
        changeObserver = DarwinNotificationObserver(name: ScheduledTasksChangeSignal.name(appGroup: Bundle.main.appGroupName)) { [weak self] in
            Task { @MainActor in self?.changes.send() }
        }
    }
}

/// Wraps a Darwin notification, the only kind that crosses from the sandboxed agent to the app without a connection.
private final class DarwinNotificationObserver {

    private let handler: () -> Void
    private let name: CFString

    init(name: String, handler: @escaping () -> Void) {
        self.handler = handler
        self.name = name as CFString
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        Unmanaged.passUnretained(self).toOpaque(),
                                        { _, observer, _, _, _ in
            guard let observer else { return }
            Unmanaged<DarwinNotificationObserver>.fromOpaque(observer).takeUnretainedValue().handler()
        }, self.name, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(), CFNotificationName(name), nil)
    }
}
