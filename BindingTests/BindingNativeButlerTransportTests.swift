import XCTest
import Foundation
import CellBase
@testable import Binding

/// F7/T7: synthetic HTTP only; never resolves the user's vault or contacts a server.
@MainActor
final class BindingNativeButlerTransportTests: XCTestCase {
    private typealias C = BindingButlerContract
    private let id = "11111111-1111-4111-8111-111111111111"

    // Pinned synthetic bllm2 fixtures, copied inline to keep A1a to three files.
    private let completedFixture = #"{"schemaVersion":"haven.butler.invoke.v1","requestID":"11111111-1111-4111-8111-111111111111","status":"completed","answer":{"role":"assistant","text":"Start med de to viktigste oppgavene. Sett av en pause før lunsj."},"receipt":{"receiptID":"receipt_fixture_01","requestID":"11111111-1111-4111-8111-111111111111","settlementID":"settlement_fixture_01","environment":"sandbox","provider":{"provider":"mistral","model":"mistral-small-2603","endpointOrigin":"https://api.eu.mistral.ai","inferenceRegion":"EU","inferenceGeography":"EU/EFTA","providerConfigID":"managed-mistral-small4-eu","providerConfigVersion":1,"mode":"managed","fallbackAllowed":false},"pricingPolicyVersion":"butler.small4.eu.sandbox.2026-10-17.v1","currency":"NOK","usage":{"inputTokens":1500,"cachedInputTokens":0,"outputTokens":300,"source":"provider_reported","cachedUsage":"reported_zero"},"priceBasis":"published_list_tariff_with_reported_cache_discount","providerInvoiceReconciled":false,"rates":{"inputTicksPer1000":155810,"cachedInputTicksPer1000":15581,"outputTicksPer1000":623238,"markupBasisPoints":2000},"tax":{"status":"simulated_vat_25_inclusive","basisPoints":2500,"commercialTaxDecision":"unresolved"},"minimumChargeMinorUnits":1,"approvedMaxMinorUnits":1,"amounts":{"inputCostTicks":233715,"cachedInputCostTicks":0,"outputCostTicks":186972,"requestCostTicks":0,"baseCostTicks":420687,"markupCostTicks":84138,"netCostPlusTicks":504825,"taxOnCostPlusTicks":126207,"grossTariffTicks":631032,"minimumUpliftTicks":368968,"roundingTicks":0,"calculatedMinorUnits":1,"chargedMinorUnits":1,"chargedTicks":1000000,"capAbsorbedMinorUnits":0,"allocatedTaxTicks":200000},"disclosure":{"leftDevice":true,"providerSend":"confirmed"},"settledAt":"2026-10-17T13:01:00Z","actionDecisionReceiptRef":"receipt://fixture/signed-decision-01"}}"#
    private let quoteFixture = #"{"schemaVersion":"haven.butler.invoke.v1","quote":{"quoteID":"q_fixture_01","pricingPolicyVersion":"butler.small4.eu.sandbox.2026-10-17.v1","currency":"NOK","requiredMinorUnits":1,"availableMinorUnits":0,"shortfallMinorUnits":1,"approvedMaxMinorUnits":1,"expiresAt":"2026-10-17T13:05:00Z","environment":"sandbox","taxStatus":"simulated_vat_25_inclusive","provider":{"provider":"mistral","model":"mistral-small-2603","endpointOrigin":"https://api.eu.mistral.ai","inferenceRegion":"EU","inferenceGeography":"EU/EFTA","providerConfigID":"managed-mistral-small4-eu","providerConfigVersion":1,"mode":"managed","fallbackAllowed":false},"priceBasis":"published_list_tariff_with_reported_cache_discount","estimated":true,"maxInputTokens":1500,"maxOutputTokens":300}}"#
    private let signingBody = #"{"authorization":{"approvedMaxMinorUnits":1,"authorizationRevision":1,"currency":"NOK","disclosureGrantRef":"grant://fixture/mistral-eu/1","disclosureVersion":1,"pricingPolicyVersion":"butler.small4.eu.sandbox.2026-10-17.v1","quoteID":"q_fixture_01"},"job":{"grounding":[],"maxInputTokens":1500,"maxOutputTokens":300,"prompt":"Hjelp meg å planlegge morgendagen.","providerConfigID":"managed-mistral-small4-eu","providerConfigVersion":1,"systemInstructionVersion":"butler.text-only.v1"},"requestID":"11111111-1111-4111-8111-111111111111","schemaVersion":"haven.butler.invoke.v1"}"#
    private let origin = "https://butler.fixture.invalid"

    private func response(_ status: Int, _ body: String, mime: String? = "application/json") -> BindingButlerHTTPResponse {
        .init(statusCode: status, mimeType: mime, body: Data(body.utf8))
    }
    private func invokeBody(_ status: String, extra: String = "") -> String {
        "{\"schemaVersion\":\"haven.butler.invoke.v1\",\"requestID\":\"\(id)\",\"status\":\"\(status)\"\(extra)}"
    }
    private func transport(_ client: ButlerHTTPSpy, person: String = "person-A") -> BindingNativeButlerTransport {
        let origin = self.origin, id = self.id
        return BindingNativeButlerTransport(requesterUUID: person, client: client, context: { requested in
            BindingButlerSigningContext(requesterUUID: requested, origin: origin,
                evidenceReference: String(repeating: "a", count: 64), linkID: id,
                sign: { resource in
                    .init(evidenceReference: String(repeating: "a", count: 64), linkID: id,
                          challenge: Data((requested + "|" + resource).utf8), signature: Data([1, 2, 3]))
                })
        })
    }
    private func spy(_ action: BindingButlerHTTPResponse) -> ButlerHTTPSpy {
        ButlerHTTPSpy(responses: [response(200, "{\"nonce\":\"fresh-1\"}"), action])
    }

    func testHTTPStatusSurvivesInvalidBodyForEveryRequiredStatus() async throws {
        for code in [200, 202, 401, 402, 403, 409, 429, 500, 502, 503] {
            let client = spy(response(code, "<html>broken</html>"))
            let result = try await transport(client).request(.status(requestID: id))
            XCTAssertEqual(result.httpStatus, code)
            XCTAssertEqual(result.issue, .invalidBody)
            let calls = await client.requests
            XCTAssertEqual(calls.count, 2, "No resend after HTTP \(code)")
        }
    }
    func testPendingAndUnknownRemainDistinctWithoutResend() async throws {
        for state in ["pending", "unknown"] {
            let client = spy(response(202, invokeBody(state)))
            let result = try await transport(client).request(.status(requestID: id))
            guard case .invocation(let body)? = result.body else { return XCTFail("Missing outcome") }
            XCTAssertEqual(body.status.rawValue, state)
            XCTAssertEqual(result.httpStatus, 202)
            XCTAssertNil(result.issue)
            let calls = await client.requests
            XCTAssertEqual(calls.count, 2)
        }
    }
    func testPaymentDenialConflictAndRateLimitAreTyped() async throws {
        for (code, state, extra) in [(402, "awaiting_payment", ""), (403, "denied", ""),
                                    (409, "conflict", ",\"code\":\"quote_expired\""),
                                    (429, "denied", ",\"code\":\"provider_rate_limited\"")] {
            let result = try await transport(spy(response(code, invokeBody(state, extra: extra))))
                .request(.status(requestID: id))
            guard case .invocation(let body)? = result.body else { return XCTFail("Missing typed HTTP \(code)") }
            XCTAssertEqual(body.status.rawValue, state)
            XCTAssertNil(result.issue)
            if code == 402 { XCTAssertNil(body.paymentResolution); XCTAssertNil(body.resolutionSurfaceRef) }
        }
    }
    func testVaporAbortBodiesPreserveStatus() async throws {
        for code in [400, 401, 403, 404, 409, 410, 413, 429, 500, 503] {
            let result = try await transport(spy(response(code, "{\"error\":true,\"reason\":\"fixture\"}")))
                .request(.status(requestID: id))
            XCTAssertEqual(result.httpStatus, code)
            guard case .serverError(let error)? = result.body else { return XCTFail("Lost Abort body") }
            XCTAssertEqual(error.reason, "fixture")
        }
    }
    func testOversizedBodyPreservesHTTPStatus() async throws {
        for code in [200, 202, 401, 402, 403, 409, 429, 503] {
            let client = spy(response(code, String(repeating: "x", count: C.maximumResponseBytes + 1)))
            let result = try await transport(client).request(.status(requestID: id))
            XCTAssertEqual(result.httpStatus, code)
            XCTAssertEqual(result.issue, .bodyTooLarge)
            XCTAssertNil(result.body)
        }
    }
    func testWrongMIMEPreservesStatus() async throws {
        let result = try await transport(spy(response(402, "{}", mime: "text/html"))).request(.status(requestID: id))
        XCTAssertEqual(result.httpStatus, 402)
        XCTAssertEqual(result.issue, .unexpectedContentType)
    }
    func testFreshChallengeForEachExplicitCallAndIdenticalLogicalBody() async throws {
        let client = ButlerHTTPSpy(responses: [response(200, "{\"nonce\":\"one\"}"), response(202, invokeBody("pending")),
            response(200, "{\"nonce\":\"two\"}"), response(202, invokeBody("pending"))])
        let t = transport(client)
        _ = try await t.request(.status(requestID: id))
        _ = try await t.request(.status(requestID: id))
        let calls = await client.requests
        XCTAssertEqual(calls.map(\.httpMethod), ["GET", "POST", "GET", "POST"])
        XCTAssertEqual(calls[1].httpBody, calls[3].httpBody)
        let first = try XCTUnwrap(calls[1].value(forHTTPHeaderField: C.proofHeader))
        let second = try XCTUnwrap(calls[3].value(forHTTPHeaderField: C.proofHeader))
        XCTAssertNotEqual(first, second)
        let envelope = try JSONDecoder().decode(C.ProofEnvelope.self, from: XCTUnwrap(Data(base64Encoded: first)))
        XCTAssertEqual(envelope.nonce, "one")
        XCTAssertTrue(String(decoding: envelope.proof.challenge, as: UTF8.self).contains(C.resource(path: C.Endpoint.status.path,
            body: try XCTUnwrap(calls[1].httpBody), nonce: "one", evidenceReference: String(repeating: "a", count: 64), linkID: id)))
        for request in calls {
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Haven-Chat-Proof"))
        }
    }
    func testChallengeFailureNeverSendsAction() async throws {
        for code in [401, 429, 503] {
            let client = ButlerHTTPSpy(responses: [response(code, "{\"error\":true,\"reason\":\"busy\"}")])
            let result = try await transport(client).request(.status(requestID: id))
            XCTAssertEqual(result.phase, .challenge)
            XCTAssertEqual(result.httpStatus, code)
            let calls = await client.requests
            XCTAssertEqual(calls.count, 1)
        }
    }
    func testMalformedEmptyOrOversizedNonceNeverSendsAction() async throws {
        for body in ["{}", "{\"nonce\":\"\"}", "{\"nonce\":\"\(String(repeating: "x", count: 129))\"}"] {
            let client = ButlerHTTPSpy(responses: [response(200, body)])
            let result = try await transport(client).request(.status(requestID: id))
            XCTAssertEqual(result.issue, .invalidBody)
            let calls = await client.requests
            XCTAssertEqual(calls.count, 1)
        }
    }
    func testRedirectResponseIsNotDecodedOrRetried() async throws {
        for code in [301, 302, 303, 307, 308] {
            let client = spy(response(code, invokeBody("completed")))
            let result = try await transport(client).request(.status(requestID: id))
            XCTAssertEqual(result.httpStatus, code)
            XCTAssertEqual(result.issue, .redirectRefused)
            XCTAssertNil(result.body)
            let calls = await client.requests
            XCTAssertEqual(calls.count, 2)
        }
    }
    func testTransportLossAfterSendNeverResends() async throws {
        let client = ButlerHTTPSpy(responses: [response(200, "{\"nonce\":\"one\"}")])
        let result = try await transport(client).request(.status(requestID: id))
        XCTAssertNil(result.httpStatus)
        XCTAssertEqual(result.phase, .action)
        XCTAssertEqual(result.issue, .networkFailure)
        let calls = await client.requests
        XCTAssertEqual(calls.count, 2)
    }
    func testStatusBodyMismatchAndForeignRequestAreRejected() async throws {
        for (code, body) in [(200, invokeBody("pending")), (402, invokeBody("completed")),
                             (202, invokeBody("pending").replacingOccurrences(of: id, with: "22222222-2222-4222-8222-222222222222"))] {
            let result = try await transport(spy(response(code, body))).request(.status(requestID: id))
            XCTAssertEqual(result.httpStatus, code)
            XCTAssertEqual(result.issue, .responseMismatch)
            XCTAssertNil(result.body)
        }
    }
    func testContextCannotSwitchPersonOrUseUnsafeOrigin() async throws {
        for (person, address) in [("person-B", origin), ("person-A", "http://fixture.invalid"),
                                  ("person-A", origin + "/path"), ("person-A", origin + "?x=1")] {
            let client = ButlerHTTPSpy(responses: [])
            let t = BindingNativeButlerTransport(requesterUUID: "person-A", client: client, context: { _ in
                .init(requesterUUID: person, origin: address, evidenceReference: "ref", linkID: "link", sign: { _ in
                    throw C.Failure.denied
                })
            })
            do { _ = try await t.request(.status(requestID: id)); XCTFail("Unsafe context accepted") }
            catch C.Failure.denied { }
            let calls = await client.requests
            XCTAssertTrue(calls.isEmpty)
        }
    }
    func testCanonicalProofGoldenAndScopeSeparation() throws {
        let resource = C.resource(path: "/butler/api/v1/quote", body: Data(), nonce: "synthetic-nonce",
                                  evidenceReference: "reference", linkID: "link")
        XCTAssertEqual(resource, "butler:POST:/butler/api/v1/quote:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855:synthetic-nonce:reference:link")
        XCTAssertEqual(C.action, "butler.request.v1")
        XCTAssertNotEqual(resource, BindingNativeChatWire.resource(method: "POST", path: "/butler/api/v1/quote",
            body: Data(), nonce: "synthetic-nonce", evidenceReference: "reference", linkID: "link"))
        let proof = C.ProofEnvelope(nonce: "n", proof: .init(evidenceReference: "r", linkID: "l", challenge: Data([0]), signature: Data([1])))
        XCTAssertEqual(String(decoding: try C.encode(proof), as: UTF8.self),
            #"{"nonce":"n","proof":{"challenge":"AA==","evidenceReference":"r","linkID":"l","schema":"haven.person-entity-read-route-proof.v1","signature":"AQ=="}}"#)
    }
    func testCreatedAndReplayCheckoutUseActualWireShape() async throws {
        let body = #"{"challengeID":"ch_fixture_01","checkoutURL":"https://checkout.fixture.invalid/order","status":{"challengeID":"ch_fixture_01","state":"waiting","version":1,"retryEnabled":false,"resolutionSurfaceRef":"cell:///DiMyTopUp#resolution/ch_fixture_01"}}"#
        for code in [200, 201] {
            let result = try await transport(spy(response(code, body))).request(.topUp(.init(challengeID: "ch_fixture_01",
                packageID: "butler-50", rail: "sandbox", checkoutRequestID: id)))
            XCTAssertEqual(result.httpStatus, code)
            guard case .checkout(let checkout)? = result.body else { return XCTFail("Lost 201/replay") }
            XCTAssertFalse(checkout.status.retryEnabled)
        }
    }
    func testProviderCreation201AndList() async throws {
        let config = #"{"configID":"11111111-1111-4111-8111-111111111111","ownerIdentityUUID":"owner","adapter":"openai-chat","origin":"https://provider.fixture.invalid","model":"synthetic","credentialRef":"credential://owner/fixture","version":1,"createdAt":"now","updatedAt":"now","hasSecret":false}"#
        let created = try await transport(spy(response(201, config))).request(.providerCreate(.init(adapter: .openAIChat,
            origin: "https://provider.fixture.invalid", model: "synthetic")))
        guard case .provider(let value)? = created.body else { return XCTFail("201 not decoded") }
        XCTAssertFalse(value.hasSecret)
        let listed = try await transport(spy(response(200, "{\"configurations\":[\(config)]}"))).request(.providerList)
        guard case .providers(let list)? = listed.body else { return XCTFail("List not decoded") }
        XCTAssertEqual(list.configurations.count, 1)
    }
    func testRequestLimitFailsBeforeChallenge() async throws {
        let client = ButlerHTTPSpy(responses: [])
        let t = transport(client)
        let job = C.Job(prompt: String(repeating: "a", count: 128 * 1024), grounding: [], systemInstructionVersion: "v1",
            providerConfigID: "fixture", providerConfigVersion: 1, maxInputTokens: 1500, maxOutputTokens: 300)
        do { _ = try await t.request(.quote(.init(requestID: id, job: job))); XCTFail("Oversized request") }
        catch C.Failure.capacity { }
        let calls = await client.requests
        XCTAssertTrue(calls.isEmpty)
    }

    func testCompletedReceiptAndUnknownCostAreNotInvented() async throws {
        let completed = try await transport(spy(response(200, completedFixture))).request(.status(requestID: id))
        guard case .invocation(let first)? = completed.body else { return XCTFail("Completed response missing") }
        XCTAssertEqual(first.answer?.role, "assistant")
        XCTAssertEqual(first.receipt?.amounts?.chargedMinorUnits, 1)
        XCTAssertEqual(first.receipt?.provider.endpointOrigin, "https://api.eu.mistral.ai")
        var fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(completedFixture.utf8)) as? [String: Any])
        var receipt = try XCTUnwrap(fixture["receipt"] as? [String: Any])
        receipt["amounts"] = NSNull()
        receipt["usage"] = ["source": "unavailable", "cachedUsage": "unknown"]
        fixture["receipt"] = receipt
        let body = String(decoding: try JSONSerialization.data(withJSONObject: fixture), as: UTF8.self)
        let result = try await transport(spy(response(200, body))).request(.status(requestID: id))
        guard case .invocation(let value)? = result.body else { return XCTFail("Unknown cost not decoded") }
        XCTAssertNotNil(value.receipt)
        XCTAssertNil(value.receipt?.amounts)
        XCTAssertNil(value.receipt?.usage.inputTokens)
    }
    func testQuoteAndDisclosureUseServerBodies() async throws {
        let request = try JSONDecoder().decode(C.InvokeRequest.self, from: Data(signingBody.utf8))
        // The frozen planning fixture omitted requestID; VaporButler's actual
        // QuoteEnvelope includes it. Keep that distinction explicit.
        var actualQuote = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(quoteFixture.utf8)) as? [String: Any])
        actualQuote["requestID"] = id
        let quoteBody = String(decoding: try JSONSerialization.data(withJSONObject: actualQuote), as: UTF8.self)
        let quote = try await transport(spy(response(200, quoteBody)))
            .request(.quote(.init(requestID: id, job: request.job)))
        guard case .quote(let value)? = quote.body else { return XCTFail("Quote lost") }
        XCTAssertEqual(value.quote.approvedMaxMinorUnits, 1)
        let prepareClient = spy(response(200, #"{"status":"approval_required","intentRef":"intent://butler/fixture","destinationOrigin":"https://api.eu.mistral.ai","providerConfigVersion":1,"manifestIncludes":["prompt","grounding","systemInstructionVersion"],"expiresAt":"fixture"}"#))
        let prepare = try await transport(prepareClient).request(.prepare(.init(requestID: id, job: request.job)))
        guard case .prepared? = prepare.body else { return XCTFail("Prepare lost") }
        let calls = await prepareClient.requests
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(calls.last?.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["requestID", "job"])
        let approve = try await transport(spy(response(200, #"{"status":"approved","disclosureGrantRef":"grant://butler/fixture","disclosureVersion":1}"#)))
            .request(.approve(.init(intentRef: "intent://butler/fixture")))
        guard case .approved? = approve.body else { return XCTFail("Approve lost") }
    }
    func testQuoteAndPrepareRetainTypedContractErrors() async throws {
        let request = try JSONDecoder().decode(C.InvokeRequest.self, from: Data(signingBody.utf8))
        let operations: [C.Request] = [.quote(.init(requestID: id, job: request.job)),
            .prepare(.init(requestID: id, job: request.job))]
        for operation in operations {
            let result = try await transport(spy(response(409, invokeBody("conflict", extra: ",\"code\":\"request_id_conflict\""))))
                .request(operation)
            XCTAssertEqual(result.httpStatus, 409)
            guard case .invocation(let outcome)? = result.body else { return XCTFail("Typed contract error lost") }
            XCTAssertEqual(outcome.code, "request_id_conflict")
        }
    }
    func testUnsafeGroundingIntegerIsRejectedBeforeNetwork() async throws {
        var request = try JSONDecoder().decode(C.InvokeRequest.self, from: Data(signingBody.utf8))
        request.job.grounding = [.integer(C.maximumWireInteger + 1)]
        let client = ButlerHTTPSpy(responses: [])
        do { _ = try await transport(client).request(.invoke(request)); XCTFail("Unsafe JSON integer accepted") }
        catch C.Failure.invalidRequest { }
        let calls = await client.requests
        XCTAssertTrue(calls.isEmpty)
    }
    func testGoldenInvokeBytesAreExactlyTheSignedAndSentBody() async throws {
        let request = try JSONDecoder().decode(C.InvokeRequest.self, from: Data(signingBody.utf8))
        let encoded = try C.Request.invoke(request).bytes()
        XCTAssertEqual(encoded, Data(signingBody.utf8))
        XCTAssertEqual(BindingPersonEntityReadRouteContract.digest(encoded), "61b095ffc076ad8a18f97f1023dc2102757b1e711680ff3e1d4bb70a738eeb81")
        let client = spy(response(200, completedFixture))
        _ = try await transport(client).request(.invoke(request))
        let calls = await client.requests
        XCTAssertEqual(calls.last?.httpBody, encoded)
    }
    func testActualSyntheticSignatureBindsPersonAudienceAndBody() async throws {
        let vault = EphemeralIdentityVault()
        var device = Identity(UUID().uuidString, displayName: "Synthetic Butler", identityVault: vault)
        await vault.addIdentity(identity: &device, for: "bllm4-" + UUID().uuidString)
        let identity = device, reference = String(repeating: "a", count: 64), linkID = id, audience = origin
        let client = spy(response(202, invokeBody("pending")))
        let t = BindingNativeButlerTransport(requesterUUID: identity.uuid, client: client, context: { requester in
            .init(requesterUUID: requester, origin: audience, evidenceReference: reference, linkID: linkID, sign: { resource in
                let random = await vault.randomBytes64()
                let challenge = try IdentitySigningChallenge.signingData(for: identity, trustedIdentity: identity,
                    domain: "private", resource: resource, action: C.action, audience: audience, nonce: XCTUnwrap(random))
                let signature = try await identity.sign(data: challenge)
                return .init(evidenceReference: reference, linkID: linkID, challenge: challenge, signature: try XCTUnwrap(signature))
            })
        })
        _ = try await t.request(.status(requestID: id))
        let calls = await client.requests
        let header = try XCTUnwrap(calls.last?.value(forHTTPHeaderField: C.proofHeader))
        let bytes = try XCTUnwrap(Data(base64Encoded: header))
        let envelope = try JSONDecoder().decode(C.ProofEnvelope.self, from: bytes)
        XCTAssertEqual(try C.encode(envelope), bytes)
        let challenge = try IdentitySigningChallenge.validateSigningData(envelope.proof.challenge, for: identity)
        XCTAssertEqual(challenge.action, C.action)
        XCTAssertEqual(challenge.domain, "private")
        XCTAssertEqual(challenge.audience, audience)
        XCTAssertEqual(challenge.resource, C.resource(path: C.Endpoint.status.path, body: try XCTUnwrap(calls.last?.httpBody),
            nonce: envelope.nonce, evidenceReference: reference, linkID: linkID))
        XCTAssertTrue(IdentityPublicKeySignatureVerifier.verify(signature: envelope.proof.signature,
            messageData: envelope.proof.challenge, identity: identity))
        XCTAssertFalse(IdentityPublicKeySignatureVerifier.verify(signature: envelope.proof.signature,
            messageData: envelope.proof.challenge + Data([0]), identity: identity))
    }
    func testConfirmedPaymentDoesNotAutomaticallyRetryInvocation() async throws {
        let client = spy(response(200, #"{"challengeID":"ch_fixture_01","state":"confirmed","version":2,"retryEnabled":true,"resolutionSurfaceRef":"cell:///DiMyTopUp#resolution/ch_fixture_01"}"#))
        let result = try await transport(client).request(.topUpStatus(challengeID: "ch_fixture_01"))
        guard case .paymentStatus(let value)? = result.body else { return XCTFail("Payment status lost") }
        XCTAssertTrue(value.retryEnabled)
        let calls = await client.requests
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls.last?.url?.path, "/butler/api/v1/topups/status")
    }
    func testKeyAndRequestDescriptionsAreRedacted() {
        let request = C.Request.providerKey(.init(keyInputToken: "synthetic-token", secret: "synthetic-secret"))
        XCTAssertFalse(String(reflecting: request).contains("synthetic-secret"))
        XCTAssertFalse(String(describing: request).contains("synthetic-token"))
    }

    func testEphemeralConfigurationAndRedirectDelegate() async throws {
        let configuration = BindingButlerURLSessionClient.configuration()
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertNil(configuration.urlCache)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let request = URLRequest(url: try XCTUnwrap(URL(string: origin)))
        let task = session.dataTask(with: request)
        let redirect = try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 307, httpVersion: nil, headerFields: nil))
        let refused = expectation(description: "redirect refused")
        BindingButlerNoRedirects().urlSession(session, task: task, willPerformHTTPRedirection: redirect,
            newRequest: request) { redirected in
                XCTAssertNil(redirected); refused.fulfill()
            }
        await fulfillment(of: [refused], timeout: 1)
    }
}

private actor ButlerHTTPSpy: BindingButlerHTTPClient {
    private var responses: [BindingButlerHTTPResponse]
    private(set) var requests: [URLRequest] = []
    init(responses: [BindingButlerHTTPResponse]) { self.responses = responses }
    func perform(_ request: URLRequest, maximumBytes: Int) async throws -> BindingButlerHTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw URLError(.networkConnectionLost) }
        return responses.removeFirst()
    }
}
