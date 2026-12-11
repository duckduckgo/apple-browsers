//
//  PromoCoordinationServicePromoQueueTests.swift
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

import Testing
@testable import DuckDuckGo

@MainActor
@Suite("Promo Coordination - Service Promo Queue")
final class PromoCoordinationServicePromoQueueTests {
    private let launchSourceManager = MockLaunchSourceManager()
    private let manager = MockModalPromptCoordinationManager()
    private let presenter = MockModalPromptPresenter()
    private let arbiter = PromoQueueLeaseArbiter()
    private let cooldownPolicy = MockPromoQueueCooldownPolicy()

    init() {
        launchSourceManager.source = .standard
        presenter.presentedViewController = nil
    }

    @available(iOS 16, *)
    @Test("Coordinated modal admission acquires before manager evaluation", .timeLimit(.minutes(1)))
    func coordinatedModalAdmission() {
        let service = makeService()

        service.presentModalPromptIfNeeded(from: presenter, in: launchSourceManager.currentForeground)

        #expect(manager.capturedModalLease != nil)
        #expect(arbiter.snapshot.hasModalLease)
        #expect(manager.reconcilePresentedModalCallCount == 1)
        #expect(cooldownPolicy.modalAdmissionCallCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An intent launch skips modal admission without using a lease or cooldown", .timeLimit(.minutes(1)))
    func intentLaunchSkipsModalAdmission() {
        launchSourceManager.markOpenedWithIntent()
        let service = makeService()

        service.presentModalPromptIfNeeded(from: presenter, in: launchSourceManager.currentForeground)

        #expect(manager.reconcilePresentedModalCallCount == 1)
        #expect(!manager.didCallPresentModalPromptIfNeeded)
        #expect(!arbiter.snapshot.hasModalLease)
        #expect(cooldownPolicy.modalAdmissionCallCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A quick return skips modal admission without using a lease or cooldown", .timeLimit(.minutes(1)))
    func quickReturnSkipsModalAdmission() {
        let service = makeService(isQuickReturn: true)

        service.presentModalPromptIfNeeded(from: presenter, in: launchSourceManager.currentForeground)

        #expect(manager.reconcilePresentedModalCallCount == 1)
        #expect(!manager.didCallPresentModalPromptIfNeeded)
        #expect(!arbiter.snapshot.hasModalLease)
        #expect(cooldownPolicy.modalAdmissionCallCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The next foreground after an intent launch admits the modal", .timeLimit(.minutes(1)))
    func nextForegroundAfterIntentLaunchAdmitsModal() {
        let launchSourceManager = LaunchSourceManager()
        launchSourceManager.markOpenedWithIntent()
        let service = makeService(launchSourceManager: launchSourceManager)
        service.presentModalPromptIfNeeded(from: presenter, in: launchSourceManager.currentForeground)

        launchSourceManager.endForeground()
        service.presentModalPromptIfNeeded(from: presenter, in: launchSourceManager.currentForeground)

        #expect(manager.didCallPresentModalPromptIfNeeded)
        #expect(cooldownPolicy.modalAdmissionCallCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A launch that finishes after its foreground ended makes no admission attempt", .timeLimit(.minutes(1)))
    func staleForegroundMakesNoAdmissionAttempt() {
        let launchSourceManager = LaunchSourceManager()
        let service = makeService(launchSourceManager: launchSourceManager)
        let interruptedForeground = launchSourceManager.currentForeground
        launchSourceManager.markOpenedWithIntent()
        launchSourceManager.endForeground()
        let iconForeground = launchSourceManager.currentForeground

        service.presentModalPromptIfNeeded(from: presenter, in: interruptedForeground)
        #expect(cooldownPolicy.modalAdmissionCallCount == 0)
        #expect(!manager.didCallPresentModalPromptIfNeeded)

        service.presentModalPromptIfNeeded(from: presenter, in: iconForeground)
        #expect(cooldownPolicy.modalAdmissionCallCount == 1)
        #expect(manager.didCallPresentModalPromptIfNeeded)
    }

    @available(iOS 16, macOS 13, *)
    @Test(
        "An admitted modal is no longer wanted after an intent mark or the end of its foreground",
        .timeLimit(.minutes(1)),
        arguments: [true, false]
    )
    func admittedModalIsRecheckedBeforePresentation(foregroundEnds: Bool) throws {
        let launchSourceManager = LaunchSourceManager()
        let service = makeService(launchSourceManager: launchSourceManager)

        service.presentModalPromptIfNeeded(from: presenter, in: launchSourceManager.currentForeground)
        let stillWanted = try #require(manager.capturedStillWanted)
        #expect(stillWanted())

        if foregroundEnds {
            launchSourceManager.endForeground()
        } else {
            launchSourceManager.markOpenedWithIntent()
        }
        #expect(!stillWanted())
    }

    @available(iOS 16, *)
    @Test("Remote-message ownership blocks modal evaluation", .timeLimit(.minutes(1)))
    func remoteMessageBlocksModalEvaluation() throws {
        let remoteMessageLease = try acquiredRemoteMessageLease(from: arbiter.acquireRemoteMessageLease(for: "message"))
        let service = makeService()

        service.presentModalPromptIfNeeded(from: presenter, in: launchSourceManager.currentForeground)

        #expect(!manager.didCallPresentModalPromptIfNeeded)
        #expect(cooldownPolicy.modalAdmissionCallCount == 0)
        #expect(
            arbiter.snapshot.owner == .remoteMessage(
                messageID: "message",
                acquisitionIdentity: remoteMessageLease.acquisitionIdentity,
                appearanceConfirmed: false
            )
        )
        _ = remoteMessageLease
    }

    @available(iOS 16, *)
    @Test("The source gate reconciles modal attachment before RMF acquisition", .timeLimit(.minutes(1)))
    func sourceGateReconcilesBeforeAcquisition() throws {
        let service = makeService()

        let lease = try #require(service.tryAcquireRemoteMessageLease(for: "message"))

        #expect(manager.reconcilePresentedModalCallCount == 1)
        #expect(lease.messageID == "message")
        #expect(cooldownPolicy.remoteMessageAdmissionCallCount == 1)
        #expect(
            arbiter.snapshot.owner == .remoteMessage(
                messageID: "message",
                acquisitionIdentity: lease.acquisitionIdentity,
                appearanceConfirmed: false
            )
        )
    }

    @available(iOS 16, *)
    @Test("RMF-to-modal cooldown releases before provider evaluation", .timeLimit(.minutes(1)))
    func remoteMessageCooldownBlocksModalEvaluation() {
        cooldownPolicy.modalAdmissionDecision = .blocked(until: .distantFuture)
        let service = makeService()

        service.presentModalPromptIfNeeded(from: presenter, in: launchSourceManager.currentForeground)

        #expect(!manager.didCallPresentModalPromptIfNeeded)
        #expect(arbiter.snapshot.owner == nil)
        #expect(cooldownPolicy.modalAdmissionCallCount == 1)
    }

    @available(iOS 16, *)
    @Test("Incoming RMF cooldown releases its temporary acquisition", .timeLimit(.minutes(1)))
    func remoteMessageCooldownReleasesTemporaryLease() throws {
        cooldownPolicy.remoteMessageAdmissionDecision = .blocked(until: .distantFuture)
        let service = makeService()

        #expect(service.tryAcquireRemoteMessageLease(for: "message") == nil)
        #expect(arbiter.snapshot.owner == nil)
        _ = try acquiredModalLease(from: arbiter.acquireModalLease())
    }

    @available(iOS 16, *)
    @Test("The service-owned RMF lease records only its first valid appearance", .timeLimit(.minutes(1)))
    func remoteMessageLeaseRecordsFirstAppearanceOnly() throws {
        let service = makeService()
        let lease = try #require(service.tryAcquireRemoteMessageLease(for: "message"))

        #expect(lease.markShown())
        #expect(!lease.markShown())
        #expect(cooldownPolicy.recordConfirmedRemoteMessageAppearanceCallCount == 1)

        lease.release()
        #expect(!lease.markShown())
        #expect(cooldownPolicy.recordConfirmedRemoteMessageAppearanceCallCount == 1)
    }

    private func makeService(launchSourceManager: LaunchSourceManaging? = nil, isQuickReturn: Bool = false) -> PromoCoordinationService {
        PromoCoordinationService(
            launchSourceManager: launchSourceManager ?? self.launchSourceManager,
            modalPromptCoordinationManager: manager,
            promoQueueLeaseArbiter: arbiter,
            promoQueueCooldownPolicy: cooldownPolicy,
            appRatingPromptCoordinator: MockAppRatingPromptCoordinator(),
            promptExposureReporter: MockPromptExposureReporter(),
            isQuickReturn: { isQuickReturn }
        )
    }

    private func acquiredModalLease(from result: PromoQueueModalLeaseAcquisitionResult) throws -> PromoQueueModalLease {
        guard case .acquired(let lease) = result else {
            throw TestError.expectedAcquiredLease
        }
        return lease
    }

    private func acquiredRemoteMessageLease(
        from result: PromoQueueRemoteMessageLeaseAcquisitionResult
    ) throws -> PromoQueueRemoteMessageArbiterLease {
        guard case .acquired(let lease) = result else {
            throw TestError.expectedAcquiredLease
        }
        return lease
    }
}

private enum TestError: Error {
    case expectedAcquiredLease
}
