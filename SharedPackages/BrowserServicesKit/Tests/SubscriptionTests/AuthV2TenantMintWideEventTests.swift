//
//  AuthV2TenantMintWideEventTests.swift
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

import XCTest
import Networking
@_spi(Testing) import WideEvent
@testable import Subscription

final class AuthV2TenantMintWideEventTests: XCTestCase {

    private var wideEvent: WideEventMock!
    private var isFeatureEnabled: Bool!
    private var process: SubscriptionProcess!

    override func setUp() {
        super.setUp()
        wideEvent = WideEventMock()
        isFeatureEnabled = true
        process = .mainApp
    }

    override func tearDown() {
        wideEvent = nil
        isFeatureEnabled = nil
        process = nil
        super.tearDown()
    }

    private func makeInstrumentation() -> DefaultAuthV2TenantMintInstrumentation {
        DefaultAuthV2TenantMintInstrumentation(wideEvent: wideEvent, isFeatureEnabled: { [unowned self] in isFeatureEnabled }, process: process)
    }

    // MARK: - Metadata

    func testMetadata() {
        let metadata = AuthV2TenantMintWideEventData.metadata

        XCTAssertEqual(metadata.pixelName, "auth_v2_tenant_mint")
        XCTAssertEqual(metadata.featureName, "authv2-tenant-mint")
        XCTAssertEqual(metadata.version, "1.2.0")
#if os(iOS)
        XCTAssertEqual(metadata.type, "ios-authv2-tenant-mint")
#else
        XCTAssertEqual(metadata.type, "macos-authv2-tenant-mint")
#endif
    }

    // MARK: - Encoded parameters

    func testPixelParameters_success() {
        let now = Date()
        let data = AuthV2TenantMintWideEventData(outcome: .success,
                                                 requested: 3,
                                                 mintDuration: .init(start: now, end: now.addingTimeInterval(1.5)))

        let parameters = data.pixelParameters()

        XCTAssertEqual(parameters["feature.data.ext.outcome"], "success")
        XCTAssertEqual(parameters["feature.data.ext.mint_latency_ms_bucketed"], "5000")
        XCTAssertEqual(parameters["feature.data.ext.requested"], "3")
        XCTAssertNil(parameters["feature.data.ext.minted_before_failure"])
        XCTAssertNil(parameters["feature.data.ext.process"])
        XCTAssertNil(parameters["feature.data.ext.error.domain"])
        XCTAssertNil(parameters["feature.data.ext.error.code"])
    }

    func testPixelParameters_latencyUsesRefreshBuckets() {
        let now = Date()
        let cases: [(milliseconds: Int, bucket: String)] = [
            (500, "1000"), (1000, "5000"), (5000, "10000"), (10000, "30000"),
            (30000, "60000"), (60000, "300000"), (300000, "600000")
        ]

        for (milliseconds, bucket) in cases {
            let data = AuthV2TenantMintWideEventData(outcome: .success,
                                                     requested: 1,
                                                     mintDuration: .init(start: now, end: now.addingTimeInterval(TimeInterval(milliseconds) / 1000)))

            XCTAssertEqual(data.pixelParameters()["feature.data.ext.mint_latency_ms_bucketed"], bucket, "\(milliseconds)ms")
        }
    }

    func testPixelParameters_failure_withUnderlyingError() {
        let underlying = NSError(domain: "UnderlyingDomain", code: 77)
        let error = NSError(domain: "MintDomain", code: 42, userInfo: [NSUnderlyingErrorKey: underlying])
        let data = AuthV2TenantMintWideEventData(outcome: .failure,
                                                 requested: 3,
                                                 mintedBeforeFailure: 1,
                                                 errorData: WideEventErrorData(error: error))

        let parameters = data.pixelParameters()
        let errorParameters = data.errorData?.pixelParameters() ?? [:]

        XCTAssertEqual(parameters["feature.data.ext.outcome"], "failure")
        XCTAssertEqual(parameters["feature.data.ext.requested"], "3")
        XCTAssertEqual(parameters["feature.data.ext.minted_before_failure"], "1")
        XCTAssertNil(parameters["feature.data.ext.mint_latency_ms_bucketed"])
        XCTAssertEqual(errorParameters["feature.data.ext.error.domain"], "MintDomain")
        XCTAssertEqual(errorParameters["feature.data.ext.error.code"], "42")
        XCTAssertEqual(errorParameters["feature.data.ext.error.underlying_domain"], "UnderlyingDomain")
        XCTAssertEqual(errorParameters["feature.data.ext.error.underlying_code"], "77")
    }

    func testPixelParameters_process() {
        for process in SubscriptionProcess.allCases {
            let data = AuthV2TenantMintWideEventData(outcome: .success, requested: 1, process: process)

            XCTAssertEqual(data.pixelParameters()["feature.data.ext.process"], process.rawValue)
        }
        XCTAssertEqual(SubscriptionProcess.mainApp.rawValue, "main_app")
        XCTAssertEqual(SubscriptionProcess.macosVPNAgent.rawValue, "macos_vpn_agent")
    }

    func testEncodingAndDecoding_roundTrips() throws {
        let data = AuthV2TenantMintWideEventData(outcome: .failure,
                                                 requested: 2,
                                                 mintedBeforeFailure: 0,
                                                 process: .macosVPNAgent,
                                                 errorData: WideEventErrorData(error: NSError(domain: "D", code: 1)))

        let decoded = try JSONDecoder().decode(AuthV2TenantMintWideEventData.self, from: JSONEncoder().encode(data))

        XCTAssertEqual(decoded.process, .macosVPNAgent)
        XCTAssertEqual(decoded.outcome, .failure)
        XCTAssertEqual(decoded.requested, 2)
        XCTAssertEqual(decoded.mintedBeforeFailure, 0)
        XCTAssertEqual(decoded.errorData?.domain, "D")
    }

    func testCompletionDecision_appLaunch_completesAsUnknown() async {
        let data = AuthV2TenantMintWideEventData(outcome: .success, requested: 1)

        let decision = await data.completionDecision(for: .appLaunch)

        guard case .complete(.unknown(let reason)) = decision else {
            return XCTFail("Expected a pending mint to complete as unknown, got \(decision)")
        }
        XCTAssertEqual(reason, "partial_data")
    }

    // MARK: - Event mapping

    func testEventMapping_minted_startsAndCompletesSuccessFlow() throws {
        makeInstrumentation().eventMapping.fire(.minted(count: 3, duration: 2))

        XCTAssertEqual(wideEvent.started.count, 1)
        XCTAssertEqual(wideEvent.completions.count, 1)
        let (completed, status) = try XCTUnwrap(wideEvent.completions.first)
        let data = try XCTUnwrap(completed as? AuthV2TenantMintWideEventData)
        XCTAssertEqual(status, .success(reason: nil))
        XCTAssertEqual(data.globalData.id, (wideEvent.started.first as? AuthV2TenantMintWideEventData)?.globalData.id)
        XCTAssertEqual(data.pixelParameters()["feature.data.ext.outcome"], "success")
        XCTAssertEqual(data.pixelParameters()["feature.data.ext.requested"], "3")
        XCTAssertEqual(data.pixelParameters()["feature.data.ext.mint_latency_ms_bucketed"], "5000")
        XCTAssertEqual(data.pixelParameters()["feature.data.ext.process"], "main_app")
        XCTAssertNil(data.errorData)
    }

    func testEventMapping_failed_completesFailureFlowWithErrorData() throws {
        let underlying = NSError(domain: "UnderlyingDomain", code: 77)
        let error = NSError(domain: "MintDomain", code: 42, userInfo: [NSUnderlyingErrorKey: underlying])

        process = .macosVPNAgent
        makeInstrumentation().eventMapping.fire(.failed(mintedBeforeFailure: 1, requested: 3, error: error))

        XCTAssertEqual(wideEvent.started.count, 1)
        let (completed, status) = try XCTUnwrap(wideEvent.completions.first)
        let data = try XCTUnwrap(completed as? AuthV2TenantMintWideEventData)
        XCTAssertEqual(status, .failure)
        XCTAssertEqual(data.pixelParameters()["feature.data.ext.outcome"], "failure")
        XCTAssertEqual(data.pixelParameters()["feature.data.ext.requested"], "3")
        XCTAssertEqual(data.pixelParameters()["feature.data.ext.minted_before_failure"], "1")
        XCTAssertEqual(data.pixelParameters()["feature.data.ext.process"], "macos_vpn_agent")
        XCTAssertEqual(data.errorData?.domain, "MintDomain")
        XCTAssertEqual(data.errorData?.code, 42)
        XCTAssertEqual(data.errorData?.underlyingErrors.first?.domain, "UnderlyingDomain")
        XCTAssertEqual(data.errorData?.underlyingErrors.first?.code, 77)
    }

    func testEventMapping_whenFeatureDisabled_sendsNothing() {
        isFeatureEnabled = false
        let instrumentation = makeInstrumentation()

        instrumentation.eventMapping.fire(.minted(count: 1, duration: 0.1))
        instrumentation.eventMapping.fire(.failed(mintedBeforeFailure: 0, requested: 1, error: NSError(domain: "D", code: 1)))

        XCTAssertTrue(wideEvent.started.isEmpty)
        XCTAssertTrue(wideEvent.completions.isEmpty)
    }
}
