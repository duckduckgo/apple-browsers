//
//  TokenVerificationTests.swift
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
import Testing
import AuthJWT
@_spi(Testing) @testable import Networking

/// Signs real ES256 tokens and verifies them through `DefaultOAuthService` and `DefaultTokenRefresher`,
/// against a JWKS shaped like the production one: one key with `alg`, one without.
struct TokenVerificationTests {

    private let keyWithAlg = ES256PrivateKey()
    private let keyWithoutAlg = ES256PrivateKey()
    private let unpublishedKey = ES256PrivateKey()
    private let keyWithAlgID = "key-with-alg"
    private let keyWithoutAlgID = "key-without-alg"
    private let unpublishedKeyID = "unpublished-key"

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func tokensSignedWithAKeyThatDeclaresItsAlgorithmVerify() async throws {
        let accessToken = try await sign(OAuthTokensFactory.makeAccessToken(scope: "privacypro"), with: keyWithAlg, kid: keyWithAlgID)
        let refreshToken = try await sign(OAuthTokensFactory.makeRefreshToken(scope: "refresh"), with: keyWithAlg, kid: keyWithAlgID)

        let container = try await makeRefresher().decode(accessToken: accessToken, refreshToken: refreshToken)

        #expect(container.accessToken == accessToken)
        #expect(container.refreshToken == refreshToken)
        #expect(container.decodedAccessToken.externalID == "test-subject")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func tokensSignedWithAKeyWithoutAlgorithmVerify() async throws {
        let accessToken = try await sign(OAuthTokensFactory.makeAccessToken(scope: "privacypro"), with: keyWithoutAlg, kid: keyWithoutAlgID)
        let refreshToken = try await sign(OAuthTokensFactory.makeRefreshToken(scope: "refresh"), with: keyWithoutAlg, kid: keyWithoutAlgID)

        let container = try await makeRefresher().decode(accessToken: accessToken, refreshToken: refreshToken)

        #expect(container.accessToken == accessToken)
        #expect(container.refreshToken == refreshToken)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func tokenSignedWithAnUnpublishedKeyIsRejected() async throws {
        let accessToken = try await sign(OAuthTokensFactory.makeAccessToken(scope: "privacypro"), with: unpublishedKey, kid: keyWithAlgID)
        let refreshToken = try await sign(OAuthTokensFactory.makeRefreshToken(scope: "refresh"), with: keyWithAlg, kid: keyWithAlgID)

        let error = await #expect(throws: JWTError.self) {
            _ = try await makeRefresher().decode(accessToken: accessToken, refreshToken: refreshToken)
        }
        #expect(error?.errorCode == 4)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func tokenWithAnUnknownKeyIDIsRejectedByTheDefaultKey() async throws {
        let accessToken = try await sign(OAuthTokensFactory.makeAccessToken(scope: "privacypro"), with: unpublishedKey, kid: unpublishedKeyID)
        let refreshToken = try await sign(OAuthTokensFactory.makeRefreshToken(scope: "refresh"), with: keyWithAlg, kid: keyWithAlgID)

        let error = await #expect(throws: JWTError.self) {
            _ = try await makeRefresher().decode(accessToken: accessToken, refreshToken: refreshToken)
        }
        #expect(error?.errorCode == 4)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func expiredAccessTokenIsRejected() async throws {
        let accessToken = try await sign(OAuthTokensFactory.makeExpiredAccessToken(), with: keyWithAlg, kid: keyWithAlgID)
        let refreshToken = try await sign(OAuthTokensFactory.makeRefreshToken(scope: "refresh"), with: keyWithAlg, kid: keyWithAlgID)

        let error = await #expect(throws: JWTError.self) {
            _ = try await makeRefresher().decode(accessToken: accessToken, refreshToken: refreshToken)
        }
        #expect(error?.errorCode == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func accessTokenWithWrongScopeIsRejected() async throws {
        let accessToken = try await sign(OAuthTokensFactory.makeAccessToken(scope: "refresh"), with: keyWithAlg, kid: keyWithAlgID)
        let refreshToken = try await sign(OAuthTokensFactory.makeRefreshToken(scope: "refresh"), with: keyWithAlg, kid: keyWithAlgID)

        await #expect(throws: TokenPayloadError.invalidTokenScope) {
            _ = try await makeRefresher().decode(accessToken: accessToken, refreshToken: refreshToken)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func malformedTokenIsRejected() async throws {
        let refreshToken = try await sign(OAuthTokensFactory.makeRefreshToken(scope: "refresh"), with: keyWithAlg, kid: keyWithAlgID)

        let error = await #expect(throws: JWTError.self) {
            _ = try await makeRefresher().decode(accessToken: "not-a-jwt", refreshToken: refreshToken)
        }
        #expect(error?.errorCode == 3)
    }

    // MARK: - Helpers

    private func sign(_ payload: some JWTPayload, with key: ES256PrivateKey, kid: String) async throws -> String {
        let keys = JWTKeyCollection()
        await keys.add(ecdsa: key, kid: JWKIdentifier(string: kid))
        return try await keys.sign(payload, kid: JWKIdentifier(string: kid))
    }

    private func makeRefresher() throws -> DefaultTokenRefresher {
        let apiService = MockAPIService()
        let request = try #require(OAuthRequest.jwks(baseURL: OAuthEnvironment.staging.url))
        let url = try #require(request.apiRequest.urlRequest.url)
        let httpResponse = try #require(HTTPURLResponse(url: url,
                                                        statusCode: request.successCode.rawValue,
                                                        httpVersion: nil,
                                                        headerFields: [:]))
        apiService.set(response: APIResponseV2(data: Data(try makeJWKS().utf8), httpResponse: httpResponse),
                       forRequest: request.apiRequest)
        let authService = DefaultOAuthService(baseURL: OAuthEnvironment.staging.url, apiService: apiService)
        return DefaultTokenRefresher(authService: authService, clientID: "client", refreshEventMapping: nil)
    }

    private func makeJWKS() throws -> String {
        let withAlg = try #require(keyWithAlg.parameters)
        let withoutAlg = try #require(keyWithoutAlg.parameters)
        return """
        {"keys":[\
        {"alg":"ES256","crv":"P-256","kid":"\(keyWithAlgID)","kty":"EC","ts":1727109704,"x":"\(withAlg.x)","y":"\(withAlg.y)"},\
        {"crv":"P-256","kid":"\(keyWithoutAlgID)","kty":"EC","ts":1722282670,"x":"\(withoutAlg.x)","y":"\(withoutAlg.y)"}\
        ]}
        """
    }
}
