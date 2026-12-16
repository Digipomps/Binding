import Foundation
import CellBase

nonisolated struct BindingButlerHTTPResponse: Sendable {
    let statusCode: Int
    let mimeType: String?
    let body: Data
    var issue: BindingButlerTransportOutcome.Issue? = nil
}
nonisolated protocol BindingButlerHTTPClient: Sendable {
    func perform(_ request: URLRequest, maximumBytes: Int) async throws -> BindingButlerHTTPResponse
}

/// A new ephemeral session per exchange: no ambient cookies, credentials,
/// cache, redirects or authentication-driven replay of the signed request.
nonisolated struct BindingButlerURLSessionClient: BindingButlerHTTPClient {
    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 60
        c.waitsForConnectivity = false
        return c
    }
    func perform(_ request: URLRequest, maximumBytes: Int) async throws -> BindingButlerHTTPResponse {
        let session = URLSession(configuration: Self.configuration(), delegate: BindingButlerNoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw BindingButlerContract.Failure.unavailable }
        func result(_ data: Data = Data(), _ issue: BindingButlerTransportOutcome.Issue? = nil) -> BindingButlerHTTPResponse {
            .init(statusCode: http.statusCode, mimeType: http.mimeType, body: data, issue: issue)
        }
        // Classify HTTP before even reading a body. The redirect delegate also
        // rejects the follow-up, so proof/body never travel to a second URL.
        guard http.url == request.url else { return result(Data(), .responseMismatch) }
        guard !(300...399).contains(http.statusCode) else { return result(Data(), .redirectRefused) }
        guard http.expectedContentLength <= Int64(maximumBytes) else { return result(Data(), .bodyTooLarge) }
        var data = Data()
        do {
            for try await byte in stream {
                guard data.count < maximumBytes else { return result(Data(), .bodyTooLarge) }
                data.append(byte)
            }
        } catch is CancellationError { throw CancellationError() }
        catch { return result(Data(), .networkFailure) } // Preserve a received HTTP status on a truncated stream.
        return result(data)
    }
}

nonisolated final class BindingButlerNoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Keep normal platform TLS validation; never answer HTTP auth with a
        // credential and cause URLSession to resend a consumed native nonce.
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
}

nonisolated struct BindingButlerSigningContext: Sendable {
    let requesterUUID: String
    let origin: String
    let evidenceReference: String
    let linkID: String
    let sign: @Sendable (String) async throws -> BindingPersonEntityReadRouteContract.Proof
}

/// F7/T7. One explicit request obtains one fresh challenge and sends at most
/// one POST. A timeout is an uncertain result; A1b must use owner-bound status,
/// never automatically repeat invoke. No default model or provider fallback.
actor BindingNativeButlerTransport {
    typealias C = BindingButlerContract
    typealias O = BindingButlerTransportOutcome
    private let requesterUUID: String
    private let client: any BindingButlerHTTPClient
    private let context: @Sendable (String) async throws -> BindingButlerSigningContext

    init(requesterUUID: String) {
        self.requesterUUID = requesterUUID
        client = BindingButlerURLSessionClient()
        context = { try await Self.personContext(requesterUUID: $0) }
    }
    /// Internal injection seam for synthetic tests; production uses the pinned
    /// person-link/vault resolver above, never a global selected persona.
    init(requesterUUID: String, client: any BindingButlerHTTPClient,
         context: @escaping @Sendable (String) async throws -> BindingButlerSigningContext) {
        self.requesterUUID = requesterUUID; self.client = client; self.context = context
    }

    func request(_ operation: C.Request) async throws -> O {
        let bytes = try operation.bytes() // Encode once, before any network or signing.
        let c = try await context(requesterUUID)
        guard c.requesterUUID == requesterUUID,
              let parts = URLComponents(string: c.origin), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.path.isEmpty, parts.query == nil, parts.fragment == nil,
              let origin = parts.url,
              let challengeURL = URL(string: C.challengePath, relativeTo: origin)?.absoluteURL,
              let actionURL = URL(string: operation.endpoint.path, relativeTo: origin)?.absoluteURL else { throw C.Failure.denied }
        try Task.checkCancellation()
        let challenge: BindingButlerHTTPResponse
        do { challenge = try await client.perform(URLRequest(url: challengeURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20), maximumBytes: 4096) }
        catch is CancellationError { throw CancellationError() }
        catch { return O(phase: .challenge, httpStatus: nil, body: nil, issue: .networkFailure) }
        if let issue = Self.bodyIssue(challenge, maximum: 4096) {
            return O(phase: .challenge, httpStatus: challenge.statusCode, body: nil, issue: issue)
        }
        guard challenge.statusCode == 200 else {
            return Self.errorResponse(challenge, phase: .challenge)
        }
        guard let nonce = try? JSONDecoder().decode(C.Challenge.self, from: challenge.body).nonce,
              !nonce.isEmpty, nonce.utf8.count <= 128 else {
            return O(phase: .challenge, httpStatus: 200, body: nil, issue: .invalidBody)
        }
        let resource = C.resource(path: operation.endpoint.path, body: bytes, nonce: nonce,
                                  evidenceReference: c.evidenceReference, linkID: c.linkID)
        let proof = try await c.sign(resource)
        guard proof.evidenceReference == c.evidenceReference, proof.linkID == c.linkID else { throw C.Failure.denied }
        let header = try C.encode(C.ProofEnvelope(nonce: nonce, proof: proof)).base64EncodedString()
        guard header.utf8.count <= 8192 else { throw C.Failure.capacity }
        var request = URLRequest(url: actionURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpBody = bytes
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(header, forHTTPHeaderField: C.proofHeader)
        try Task.checkCancellation()
        let response: BindingButlerHTTPResponse
        do { response = try await client.perform(request, maximumBytes: C.maximumResponseBytes) }
        catch is CancellationError { throw CancellationError() }
        catch { return O(phase: .action, httpStatus: nil, body: nil, issue: .networkFailure) }
        return Self.decode(response, for: operation)
    }

    private static func bodyIssue(_ r: BindingButlerHTTPResponse, maximum: Int) -> O.Issue? {
        if (300...399).contains(r.statusCode) { return .redirectRefused }
        if let issue = r.issue { return issue }
        if r.body.count > maximum { return .bodyTooLarge }
        if r.mimeType?.lowercased() != "application/json" { return .unexpectedContentType }
        return nil
    }
    private static func errorResponse(_ r: BindingButlerHTTPResponse, phase: O.Phase) -> O {
        if let error = try? JSONDecoder().decode(C.ServerError.self, from: r.body), error.error {
            return O(phase: phase, httpStatus: r.statusCode, body: .serverError(error), issue: nil)
        }
        return O(phase: phase, httpStatus: r.statusCode, body: nil, issue: .invalidBody)
    }
    private static func decode(_ r: BindingButlerHTTPResponse, for request: C.Request) -> O {
        func finish(_ body: O.Body? = nil, _ issue: O.Issue? = nil) -> O {
            O(phase: .action, httpStatus: r.statusCode, body: body, issue: issue)
        }
        if let issue = bodyIssue(r, maximum: C.maximumResponseBytes) { return finish(nil, issue) }
        // Auth, proxy and framework errors need not have the Butler schema.
        if r.statusCode >= 400, let error = try? JSONDecoder().decode(C.ServerError.self, from: r.body), error.error {
            return finish(.serverError(error))
        }
        let decoder = JSONDecoder()
        do {
            // quote/prepare can also return the shared typed contract error
            // envelope when the server can recover a requestID from the body.
            let hasContractError = request.requestID != nil && [402, 403, 409, 429].contains(r.statusCode)
            if request.endpoint == .invoke || request.endpoint == .status || hasContractError {
                guard [200, 202, 402, 403, 409, 429].contains(r.statusCode) else {
                    return errorResponse(r, phase: .action)
                }
                let value = try decoder.decode(C.Invocation.self, from: r.body)
                let expected = value.code == "provider_rate_limited" ? 429 : value.httpStatus
                guard expected == r.statusCode, value.schemaVersion == C.schema, value.requestID == request.requestID else {
                    return finish(nil, .responseMismatch)
                }
                if value.status == .completed {
                    guard value.answer != nil, let receipt = value.receipt, receipt.requestID == value.requestID else {
                        return finish(nil, .responseMismatch)
                    }
                }
                return finish(.invocation(value))
            }
            let accepted: Set<Int>
            switch request.endpoint {
            case .topUp: accepted = [200, 201]
            case .providerCreate: accepted = [201]
            default: accepted = [200]
            }
            guard accepted.contains(r.statusCode) else {
                if r.statusCode >= 400 { return errorResponse(r, phase: .action) }
                return finish(nil, .unexpectedStatus)
            }
            switch request {
            case .quote(let q):
                let value = try decoder.decode(C.QuoteEnvelope.self, from: r.body)
                guard value.schemaVersion == C.schema, value.requestID == q.requestID else { return finish(nil, .responseMismatch) }
                return finish(.quote(value))
            case .prepare:
                let value = try decoder.decode(C.Prepared.self, from: r.body)
                guard value.status == "approval_required" else { return finish(nil, .responseMismatch) }
                return finish(.prepared(value))
            case .approve:
                let value = try decoder.decode(C.Approved.self, from: r.body)
                guard value.status == "approved" else { return finish(nil, .responseMismatch) }
                return finish(.approved(value))
            case .providerCreate, .providerKey:
                return finish(.provider(try decoder.decode(C.ProviderConfiguration.self, from: r.body)))
            case .providerRead(let id):
                let value = try decoder.decode(C.ProviderConfiguration.self, from: r.body)
                guard value.configID == id else { return finish(nil, .responseMismatch) }
                return finish(.provider(value))
            case .providerList: return finish(.providers(try decoder.decode(C.ProviderList.self, from: r.body)))
            case .providerKeyInput(let id):
                let value = try decoder.decode(C.KeyInput.self, from: r.body)
                guard value.configID == id else { return finish(nil, .responseMismatch) }
                return finish(.keyInput(value))
            case .providerRemove:
                let value = try decoder.decode(C.Removed.self, from: r.body)
                guard value.removed else { return finish(nil, .responseMismatch) }
                return finish(.removed(value))
            case .topUp(let q):
                let value = try decoder.decode(C.Checkout.self, from: r.body)
                guard value.challengeID == q.challengeID, Self.validPayment(value.status, challengeID: q.challengeID) else { return finish(nil, .responseMismatch) }
                return finish(.checkout(value))
            case .topUpStatus(let id):
                let value = try decoder.decode(C.PaymentStatus.self, from: r.body)
                guard Self.validPayment(value, challengeID: id) else { return finish(nil, .responseMismatch) }
                return finish(.paymentStatus(value))
            case .invoke, .status: return finish(nil, .unexpectedStatus)
            }
        } catch { return finish(nil, .invalidBody) }
    }
    private static func validPayment(_ value: C.PaymentStatus, challengeID: String) -> Bool {
        value.challengeID == challengeID && ["waiting", "confirmed", "closed"].contains(value.state)
            && value.retryEnabled == (value.state == "confirmed") && value.version > 0
            && value.resolutionSurfaceRef == "cell:///DiMyTopUp#resolution/" + challengeID
    }

    /// Same signing primitives and admission checks as BindingNativeChatTransport.
    /// That transport's private HTTP implementation is deliberately untouched.
    private static func personContext(requesterUUID: String) async throws -> BindingButlerSigningContext {
        typealias P = BindingPersonEntityReadRouteContract
        let entries = IdentityLinkCompletionStore.entries().filter {
            $0.record.status == .active && $0.record.linkedIdentity.uuid == requesterUUID
                && $0.personEvidenceReference != nil && IdentityLinkTrust.isTrustedOrigin($0.origin)
        }
        let contexts = Set(entries.map { $0.origin + "|" + $0.record.issuerIdentityUUID })
        guard contexts.count == 1, let entry = entries.last,
              entry.record.approvedDomains.contains(P.domain), IdentityLinkScope.grantsSameEntity(entry.record.approvedScopes),
              let reference = entry.personEvidenceReference,
              let identity = await BindingStartupIdentityVault.shared.identity(forUUID: requesterUUID),
              identity.publicSecureKey?.compressedKey == entry.record.linkedIdentity.publicKey,
              let vault = identity.identityVault, await vault.identityExistInVault(identity),
              identity.homeVaultReference == (await vault.identityVaultReference()) else { throw C.Failure.denied }
        return BindingButlerSigningContext(requesterUUID: requesterUUID, origin: entry.origin,
            evidenceReference: reference, linkID: entry.record.linkID, sign: { resource in
                guard let random = await vault.randomBytes64() else { throw C.Failure.unavailable }
                let signing = try IdentitySigningChallenge.signingData(for: identity, trustedIdentity: identity,
                    domain: P.domain, resource: resource, action: C.action, audience: entry.origin, nonce: random)
                guard let signature = try await identity.sign(data: signing) else { throw C.Failure.denied }
                return P.Proof(evidenceReference: reference, linkID: entry.record.linkID, challenge: signing, signature: signature)
            })
    }
}
