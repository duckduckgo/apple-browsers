//
//  AssistedOptOutQueue.swift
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

import ConcurrencyExtensions
import Foundation
import os.log

@MainActor
/// Shows and closes the window where the user works through an assisted opt-out.
public protocol AssistedOptOutPresenting: AnyObject {
    func present(_ session: AssistedOptOutSession)
    func userTurnStarted(in session: AssistedOptOutSession)
    func dismiss(_ session: AssistedOptOutSession)
}

@MainActor
/// Decides which opt-outs need the user, lists them for the dashboard, and runs the one the user starts.
/// Only one assisted attempt runs at a time.
public final class AssistedOptOutQueue {
    public static let defaultAttemptTimeout: TimeInterval = .minutes(10)

    private struct Candidate: Sendable {
        let data: BrokerProfileQueryData
        let job: OptOutJobData
        let id: AssistedOptOutID
    }

    private struct Snapshot {
        let config: UserAssistanceConfig
        let candidates: [Candidate]
        let brokers: [AssistedOptOutList.BrokerRecordCount]
    }

    private let dependencies: BrokerProfileJobDependencyProviding
    private let attemptTimeout: TimeInterval
    private let now: () -> Date
    private let instrumentation: AssistedOptOutInstrumentation?
    public weak var presenter: AssistedOptOutPresenting?

    private var session: AssistedOptOutSession?
    private var runningTask: Task<Void, Never>?
    private var runningCancellation: AttemptCancellation?
    private var cache: Snapshot?

    public init(dependencies: BrokerProfileJobDependencyProviding,
                attemptTimeout: TimeInterval = AssistedOptOutQueue.defaultAttemptTimeout,
                now: @escaping () -> Date = Date.init,
                instrumentation: AssistedOptOutInstrumentation? = nil) {
        self.dependencies = dependencies
        self.attemptTimeout = attemptTimeout
        self.now = now
        self.instrumentation = instrumentation
    }

    private var config: UserAssistanceConfig { dependencies.userAssistanceConfig }

    public var activeSessions: [AssistedOptOutSession] {
        session.map { [$0] } ?? []
    }

    public func invalidate() {
        cache = nil
    }

    public func configurationDidChange() {
        invalidate()
        if dependencies.isPausedForRevokedSigningKey { stopRunningAttempt() }
        cancelAttemptNotEnabled()
    }

    public func assistedOptOutList() async throws -> AssistedOptOutList {
        guard let snapshot = try await availableSnapshot() else { return AssistedOptOutList(optOuts: []) }
        let live = session.map { [$0.dashboardItem] } ?? []
        let waiting = snapshot.candidates.filter { $0.id != session?.id && needsUser($0) }.map {
            AssistedOptOut(id: $0.id.description,
                           dataBroker: .init(name: $0.data.dataBroker.name, url: $0.data.dataBroker.url),
                           state: .waiting)
        }
        return AssistedOptOutList(optOuts: live + waiting, assistedLimit: snapshot.config.maxAssistedRecords, brokers: snapshot.brokers)
    }

    nonisolated static func assistedSlots(among records: [AssistedOptOutID], limit: Int?) -> [AssistedOptOutID] {
        let ordered = records.sorted { $0.extractedProfileId < $1.extractedProfileId }
        return Array(ordered.prefix(limit ?? ordered.count))
    }

    public func start(id: AssistedOptOutID) async throws {
        if let session, session.id == id, session.phase == .failed { invalidate() }
        guard let candidates = try await availableSnapshot()?.candidates else { return }
        if let session, !session.isFinished || session.id == id {
            let isRetry = session.id == id && session.phase == .failed
            if isRetry, !candidates.contains(where: { $0.id == id && needsUser($0) }) {
                self.session = nil
                presenter?.dismiss(session)
                return
            }
            presenter?.present(session)
            if isRetry { session.begin() }
            return
        }
        guard let candidate = candidates.first(where: { $0.id == id && needsUser($0) }),
              let actions = candidate.data.dataBroker.optOutStep()?.actions else { return }
        if let finished = self.session {
            self.session = nil
            presenter?.dismiss(finished)
        }
        let session = AssistedOptOutSession(id: id,
                                            broker: .init(name: candidate.data.dataBroker.name, url: candidate.data.dataBroker.url),
                                            record: AssistedOptOut.Record(candidate.job.extractedProfile),
                                            steps: AssistedOptOutSteps(actions: actions),
                                            instrumentation: instrumentation, now: now)
        session.onBeginRequested = { [weak self] session in
            guard let self else { return }
            guard self.config.isEnabled(forBrokerURL: session.broker.url), !self.dependencies.isPausedForRevokedSigningKey else {
                self.failBeforeRunning(session)
                return
            }
            Task { @MainActor in await self.beginWithCurrentRecord(session) }
        }
        session.onUserTurnStarted = { [weak self] in self?.presenter?.userTurnStarted(in: $0) }
        session.onCancelRequested = { [weak self] in self?.cancel($0.id) }
        self.session = session
        presenter?.present(session)
    }

    /// The user stopped the attempt or closed its window, so the window closes.
    public func cancel(_ id: AssistedOptOutID) {
        guard let session, session.id == id else { return }
        session.markCancelled()
        if let runningCancellation {
            runningCancellation.cancel(byUser: true)
            runningTask?.cancel()
        } else {
            session.finish(outcome: .cancelled)
            self.session = nil
            presenter?.dismiss(session)
        }
    }

    /// The profile or sign-in changed, so the session's record no longer applies and its window closes.
    public func cancelAll() {
        invalidate()
        if let session { cancel(session.id) }
    }

    private func cancelAttemptNotEnabled() {
        if let session, !config.isEnabled(forBrokerURL: session.broker.url) {
            stopRunningAttempt()
        }
    }

    private func stopRunningAttempt() {
        runningCancellation?.cancel(byUser: false)
        runningTask?.cancel()
    }

    /// Loads the record again, so Try again follows the current record cap and broker steps.
    private func beginWithCurrentRecord(_ session: AssistedOptOutSession) async {
        invalidate()
        let snapshot: Snapshot?
        do {
            snapshot = try await availableSnapshot()
        } catch {
            guard self.session === session, runningTask == nil else { return }
            failBeforeRunning(session)
            return
        }
        guard self.session === session, runningTask == nil else { return }
        guard config.isEnabled(forBrokerURL: session.broker.url), !dependencies.isPausedForRevokedSigningKey else {
            failBeforeRunning(session)
            return
        }
        guard let candidate = snapshot?.candidates.first(where: { $0.id == session.id && needsUser($0) }),
              let actions = candidate.data.dataBroker.optOutStep()?.actions else {
            session.finish(outcome: .cancelled)
            self.session = nil
            presenter?.dismiss(session)
            return
        }
        session.update(steps: AssistedOptOutSteps(actions: actions))
        begin(session, candidate: candidate)
    }

    private func failBeforeRunning(_ session: AssistedOptOutSession) {
        session.finish(outcome: .failed)
        session.markFailed()
        presenter?.userTurnStarted(in: session)
    }

    private func begin(_ session: AssistedOptOutSession, candidate: Candidate) {
        guard self.session === session, runningTask == nil else { return }
        guard config.isEnabled(forBrokerURL: session.broker.url), !dependencies.isPausedForRevokedSigningKey else {
            failBeforeRunning(session)
            return
        }
        let cancellation = AttemptCancellation()
        runningCancellation = cancellation
        runningTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.run(session, candidate: candidate, cancellation: cancellation)
            self.runningTask = nil
            self.runningCancellation = nil
            session.finish(outcome: outcome)
            Logger.dataBrokerProtection.log("Assisted opt-out ended: \(outcome.rawValue, privacy: .public)")
            switch outcome {
            case .submitted:
                break
            case .failed, .timedOut:
                // Keep the window open on the error, so the user can try again from there.
                session.markFailed(timedOut: outcome == .timedOut)
                self.presenter?.userTurnStarted(in: session)
            case .cancelled:
                self.session = nil
                self.presenter?.dismiss(session)
            }
            self.invalidate()
        }
    }

    private func run(_ session: AssistedOptOutSession, candidate: Candidate,
                     cancellation: AttemptCancellation) async -> AssistedOptOutOutcome {
        guard await dependencies.isAuthenticatedUser() else { return cancellation.outcome ?? .failed }
        if let outcome = cancellation.outcome { return outcome }
        let subJob = BrokerProfileOptOutSubJob(dependencies: dependencies)
        do {
            let submitted = try await withTimeout(attemptTimeout, throwing: DataBrokerProtectionError.jobTimeout) {
                try await subJob.runAssistedOptOut(for: candidate.job.extractedProfile,
                                                   brokerProfileQueryData: candidate.data,
                                                   observer: session,
                                                   shouldRunNextStep: { !cancellation.isCancelled })
            }
            if let outcome = cancellation.outcome { return outcome }
            if submitted { session.markSubmitted() }
            return submitted ? .submitted : .failed
        } catch {
            Logger.dataBrokerProtection.error("Assisted opt-out error: \(error.localizedDescription, privacy: .private)")
            if let outcome = cancellation.outcome { return outcome }
            if case DataBrokerProtectionError.jobTimeout = error { return .timedOut }
            return .failed
        }
    }

    private func availableSnapshot() async throws -> Snapshot? {
        let isAuthenticated = await dependencies.isAuthenticatedUser()
        guard isAuthenticated else {
            cancelAll()
            return nil
        }
        guard !dependencies.isPausedForRevokedSigningKey else {
            stopRunningAttempt()
            return nil
        }
        cancelAttemptNotEnabled()
        return try loadSnapshot()
    }

    private func loadSnapshot() throws -> Snapshot {
        let config = config
        if let cache, cache.config == config { return cache }
        let database = dependencies.database
        var records: [Candidate] = []
        var brokers: [AssistedOptOutList.BrokerRecordCount] = []
#if DEBUG
        let allowedBrokerURLs = dependencies.dataBrokerProtectionSettings.debugTestBrokerURLs
#else
        let allowedBrokerURLs: [String]? = nil
#endif
        for url in config.enabledBrokers.sorted() {
            guard allowedBrokerURLs?.contains(url) ?? true,
                  let broker = try database.fetchBroker(withURL: url), let brokerID = broker.id,
                  broker.requiresUserAssistance, !broker.isRemoved, !broker.performsOptOutWithinParent() else { continue }
            let brokerRecords = try database.fetchBrokerProfileQueryData(forBrokerId: brokerID).flatMap { data in
                data.optOutJobData.compactMap { job -> Candidate? in
                    guard job.mayHoldAssistedSlot, let extractedID = job.extractedProfile.id else { return nil }
                    return Candidate(data: data, job: job,
                                     id: .init(brokerId: job.brokerId, profileQueryId: job.profileQueryId,
                                               extractedProfileId: extractedID))
                }
            }
            records += brokerRecords
            brokers.append(.init(url: broker.url, recordCount: brokerRecords.count))
        }
        let slots = Set(Self.assistedSlots(among: records.map(\.id), limit: config.maxAssistedRecords))
        let candidates = records.filter { slots.contains($0.id) && $0.job.extractedProfile.removedDate == nil }
        let snapshot = Snapshot(config: config, candidates: candidates, brokers: brokers)
        cache = snapshot
        return snapshot
    }

    private func needsUser(_ candidate: Candidate) -> Bool {
        switch candidate.job.historyEvents.max(by: { $0.date < $1.date })?.type {
        case .optOutSubmittedAndAwaitingEmailConfirmation:
            return false
        case .optOutStarted, .optOutAwaitingUserAssistance:
            return true
        default:
            return candidate.job.preferredRunDate.map { $0 <= now() } ?? true
        }
    }
}

private extension OptOutJobData {
    var mayHoldAssistedSlot: Bool {
        guard !isRemovedByUser else { return false }
        return extractedProfile.removedDate == nil || hasOptOutStarted
    }

    var hasOptOutStarted: Bool {
        historyEvents.contains { $0.type == .optOutStarted || $0.isRemovalRequestSentEvent() }
    }
}

private final class AttemptCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelledByUser: Bool?

    var isCancelled: Bool { lock.withLock { cancelledByUser != nil } }

    /// Only the user's own cancel counts as cancelled. Any other stop is a failure the user can retry.
    var outcome: AssistedOptOutOutcome? {
        lock.withLock { cancelledByUser.map { $0 ? .cancelled : .failed } }
    }

    func cancel(byUser: Bool) { lock.withLock { if byUser || cancelledByUser == nil { cancelledByUser = byUser } } }
}
