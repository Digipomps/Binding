import Foundation

/// F7/T7. Native wire contract at CellScaffold cb0b38f0. Prices and permissions
/// come from the server; these DTOs do not grant disclosure or payment rights.
nonisolated enum BindingButlerContract {
    static let schema = "haven.butler.invoke.v1"
    static let action = "butler.request.v1"
    static let proofHeader = "X-Haven-Butler-Proof"
    static let challengePath = "/butler/api/v1/native/challenge"
    static let maximumResponseBytes = 2 * 1024 * 1024
    static let maximumWireInteger: Int64 = 9_007_199_254_740_991
    enum Failure: Error { case denied, invalidRequest, capacity, unavailable }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        try BindingPersonEntityReadRouteContract.encode(value)
    }
    static func resource(path: String, body: Data, nonce: String, evidenceReference: String, linkID: String) -> String {
        "butler:POST:" + path + ":" + BindingPersonEntityReadRouteContract.digest(body)
            + ":" + nonce + ":" + evidenceReference + ":" + linkID
    }
    struct ProofEnvelope: Codable, Sendable {
        let nonce: String
        let proof: BindingPersonEntityReadRouteContract.Proof
    }
    struct Challenge: Decodable, Sendable { let nonce: String }
    enum Endpoint: String, Sendable, CaseIterable {
        case quote, invoke, status
        case prepare = "disclosure/prepare", approve = "disclosure/approve"
        case providerCreate = "providers/create", providerList = "providers/list", providerRead = "providers/read"
        case providerKeyInput = "providers/key-input", providerKey = "providers/key", providerRemove = "providers/remove"
        case topUp = "topups", topUpStatus = "topups/status"
        var path: String { "/butler/api/v1/" + rawValue }
        var maximumRequestBytes: Int {
            switch self {
            case .topUp: return 8 * 1024
            case .topUpStatus: return 4 * 1024
            case .providerCreate, .providerList, .providerRead, .providerKeyInput, .providerKey, .providerRemove: return 16 * 1024
            default: return 128 * 1024
            }
        }
    }
    struct Job: Codable, Equatable, Sendable {
        var prompt: String
        var grounding: [JSONValue]
        var systemInstructionVersion: String
        var providerConfigID: String
        var providerConfigVersion: Int
        var maxInputTokens: Int
        var maxOutputTokens: Int
    }
    struct Authorization: Codable, Equatable, Sendable {
        var quoteID: String; var pricingPolicyVersion: String; var disclosureGrantRef: String
        var disclosureVersion: Int; var authorizationRevision: Int
        var approvedMaxMinorUnits: Int64; var currency: String
    }
    struct InvokeRequest: Codable, Sendable {
        var schemaVersion = BindingButlerContract.schema
        var requestID: String; var job: Job; var authorization: Authorization
    }
    struct QuoteRequest: Codable, Sendable {
        var schemaVersion = BindingButlerContract.schema
        var requestID: String; var job: Job
    }
    struct PrepareRequest: Codable, Sendable { var requestID: String; var job: Job }
    struct ApproveRequest: Codable, Sendable { var intentRef: String; var decision = "approve" }
    struct QuoteEnvelope: Codable, Sendable { let schemaVersion: String; let requestID: String; let quote: Quote }
    struct Prepared: Codable, Sendable {
        let status: String; let intentRef: String; let destinationOrigin: String
        let providerConfigVersion: Int; let manifestIncludes: [String]; let expiresAt: String
    }
    struct Approved: Codable, Sendable { let status: String; let disclosureGrantRef: String; let disclosureVersion: Int }
    enum Adapter: String, Codable, Sendable { case openAIChat = "openai-chat", openAIResponses = "openai-responses", anthropicMessages = "anthropic-messages" }
    struct ProviderCreate: Codable, Sendable { let adapter: Adapter; let origin: String; let model: String }
    struct ProviderConfiguration: Codable, Sendable {
        let configID: String; let ownerIdentityUUID: String; let adapter: Adapter
        let origin: String; let model: String; let credentialRef: String; let version: Int
        let createdAt: String; let updatedAt: String; let rotatedAt: String?; let hasSecret: Bool
    }
    struct ProviderList: Codable, Sendable { let configurations: [ProviderConfiguration] }
    struct KeyInput: Codable, Sendable { let configID: String; let keyInputToken: String; let expiresAt: String }
    struct KeyWrite: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        let keyInputToken: String; let secret: String
        var description: String { "ButlerKeyWrite(redacted)" }
        var debugDescription: String { description }
    }
    struct Removed: Codable, Sendable { let removed: Bool }
    struct TopUpRequest: Codable, Sendable {
        let challengeID: String; let packageID: String; let rail: String; let checkoutRequestID: String
    }
    struct PaymentStatus: Codable, Sendable {
        let challengeID: String
        let state: String
        let version: Int
        let retryEnabled: Bool
        let resolutionSurfaceRef: String
    }
    struct Checkout: Codable, Sendable { let challengeID: String; let checkoutURL: String?; let status: PaymentStatus }
    struct ServerError: Codable, Sendable { let error: Bool; let reason: String }

    /// Closed route/payload pairing. No caller-supplied owner, arbitrary path,
    /// redirect destination or retry policy can enter the HTTP request.
    enum Request: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        case quote(QuoteRequest), invoke(InvokeRequest), status(requestID: String)
        case prepare(PrepareRequest), approve(ApproveRequest)
        case providerCreate(ProviderCreate), providerList, providerRead(configID: String)
        case providerKeyInput(configID: String), providerKey(KeyWrite), providerRemove(configID: String)
        case topUp(TopUpRequest), topUpStatus(challengeID: String)
        var endpoint: Endpoint {
            switch self {
            case .quote: return .quote
            case .invoke: return .invoke
            case .status: return .status
            case .prepare: return .prepare
            case .approve: return .approve
            case .providerCreate: return .providerCreate
            case .providerList: return .providerList
            case .providerRead: return .providerRead
            case .providerKeyInput: return .providerKeyInput
            case .providerKey: return .providerKey
            case .providerRemove: return .providerRemove
            case .topUp: return .topUp
            case .topUpStatus: return .topUpStatus
            }
        }
        var description: String { "ButlerRequest(\(endpoint.rawValue), redacted)" }
        var debugDescription: String { description }
        var requestID: String? {
            switch self {
            case .quote(let r): return r.requestID
            case .invoke(let r): return r.requestID
            case .status(let id): return id
            case .prepare(let r): return r.requestID
            default: return nil
            }
        }
        func bytes() throws -> Data {
            let data: Data
            switch self {
            case .quote(let r): data = try encode(r)
            case .invoke(let r): data = try encode(r)
            case .status(let id): data = try encode(["requestID": id])
            case .prepare(let r): data = try encode(r)
            case .approve(let r): data = try encode(r)
            case .providerCreate(let r): data = try encode(r)
            case .providerList: data = Data("{}".utf8)
            case .providerRead(let id), .providerKeyInput(let id), .providerRemove(let id): data = try encode(["configID": id])
            case .providerKey(let r): data = try encode(r)
            case .topUp(let r): data = try encode(r)
            case .topUpStatus(let id): data = try encode(["challengeID": id])
            }
            guard data.count <= endpoint.maximumRequestBytes else { throw Failure.capacity }
            if let id = requestID, UUID(uuidString: id)?.uuidString.lowercased() != id { throw Failure.invalidRequest }
            return data
        }
    }

    indirect enum JSONValue: Codable, Equatable, Sendable {
        case string(String), integer(Int64), bool(Bool), null
        case array([JSONValue]), object([String: JSONValue])

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .null }
            else if let v = try? c.decode(Bool.self) { self = .bool(v) }
            else if let v = try? c.decode(Int64.self), v.magnitude <= UInt64(maximumWireInteger) { self = .integer(v) }
            else if let v = try? c.decode(String.self) { self = .string(v) }
            else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
            else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
            else { throw Failure.invalidRequest }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .string(let v): try c.encode(v)
            case .integer(let v):
                guard v.magnitude <= UInt64(maximumWireInteger) else { throw Failure.invalidRequest }
                try c.encode(v)
            case .bool(let v): try c.encode(v)
            case .null: try c.encodeNil()
            case .array(let v): try c.encode(v)
            case .object(let v): try c.encode(v)
            }
        }

        func canonical() throws -> String {
            switch self {
            case .string(let value):
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.withoutEscapingSlashes]
                return String(decoding: try encoder.encode(value), as: UTF8.self)
            case .integer(let value):
                guard value.magnitude <= UInt64(maximumWireInteger) else { throw Failure.invalidRequest }
                return String(value)
            case .bool(let value): return value ? "true" : "false"
            case .null: return "null"
            case .array(let values): return "[" + (try values.map { try $0.canonical() }).joined(separator: ",") + "]"
            case .object(let values):
                let keys = values.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
                return "{" + (try keys.map { key in
                    try JSONValue.string(key).canonical() + ":" + values[key]!.canonical()
                }).joined(separator: ",") + "}"
            }
        }
    }

    enum ProviderSend: String, Codable, Sendable { case notStarted = "not_started", possible, confirmed }

    struct ProviderDescription: Codable, Equatable, Sendable {
        var provider: String; var model: String; var endpointOrigin: String
        var inferenceRegion: String; var inferenceGeography: String
        var providerConfigID: String; var providerConfigVersion: Int; var mode: String; var fallbackAllowed: Bool
    }

    struct Quote: Codable, Equatable, Sendable {
        var quoteID: String; var pricingPolicyVersion: String; var currency: String
        var requiredMinorUnits: Int64; var availableMinorUnits: Int64; var shortfallMinorUnits: Int64
        var approvedMaxMinorUnits: Int64; var expiresAt: String; var environment: String; var taxStatus: String
        var provider: ProviderDescription; var priceBasis: String; var estimated: Bool
        var maxInputTokens: Int; var maxOutputTokens: Int
    }

    struct DisclosureStatus: Codable, Equatable, Sendable {
        var leftDevice: Bool; var sentTo: String?; var providerSend: ProviderSend
    }

    struct Invocation: Codable, Equatable, Sendable {
        enum Status: String, Codable, Sendable {
            case completed, pending, unknown, denied, conflict
            case awaitingPayment = "awaiting_payment"
        }
        struct Answer: Codable, Equatable, Sendable { var role: String; var text: String }
        struct StatusRequest: Codable, Equatable, Sendable {
            struct Body: Codable, Equatable, Sendable { var requestID: String }
            var method: String; var path: String; var body: Body
        }
        struct Updates: Codable, Equatable, Sendable {
            var transport: String; var cellRef: String; var subscriptionScope: String; var catchUp: String; var timerPolling: Bool
        }
        var schemaVersion: String
        var requestID: String
        var status: Status
        var code: String?; var reason: String?; var answer: Answer?
        var receipt: Receipt?; var quote: Quote?
        var challengeID: String?; var paymentResolution: PaymentResolution?; var resolutionSurfaceRef: String?
        var providerSend: ProviderSend?; var disclosure: DisclosureStatus?
        var reservedMinorUnits: Int64?; var chargedMinorUnits: Int64?; var canRetrySameRequest: Bool?
        var statusRequest: StatusRequest?; var updates: Updates?
        var httpStatus: Int {
            switch status {
            case .completed: return 200
            case .pending, .unknown: return 202
            case .awaitingPayment: return 402
            case .denied: return 403
            case .conflict: return 409
            }
        }
    }

    struct Receipt: Codable, Equatable, Sendable {
        struct Usage: Codable, Equatable, Sendable {
            var inputTokens: Int64?; var cachedInputTokens: Int64?; var outputTokens: Int64?
            var source: String; var cachedUsage: String
        }
        struct Rates: Codable, Equatable, Sendable {
            var inputTicksPer1000: Int64; var cachedInputTicksPer1000: Int64; var outputTicksPer1000: Int64; var markupBasisPoints: Int64
        }
        struct Tax: Codable, Equatable, Sendable { var status: String; var basisPoints: Int64; var commercialTaxDecision: String }
        var receiptID: String; var requestID: String; var settlementID: String; var environment: String
        var provider: ProviderDescription; var pricingPolicyVersion: String; var currency: String
        var usage: Usage; var priceBasis: String; var providerInvoiceReconciled: Bool; var rates: Rates; var tax: Tax
        var minimumChargeMinorUnits: Int64; var approvedMaxMinorUnits: Int64; var amounts: Amounts?
        var disclosure: DisclosureStatus; var settledAt: String; var actionDecisionReceiptRef: String

        enum CodingKeys: String, CodingKey {
            case receiptID, requestID, settlementID, environment, provider, pricingPolicyVersion, currency, usage, priceBasis, providerInvoiceReconciled, rates, tax, minimumChargeMinorUnits, approvedMaxMinorUnits, amounts, disclosure, settledAt, actionDecisionReceiptRef
        }

        // Unknown cost is explicit JSON null, never fabricated zero amounts.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(receiptID, forKey: .receiptID)
            try c.encode(requestID, forKey: .requestID)
            try c.encode(settlementID, forKey: .settlementID)
            try c.encode(environment, forKey: .environment)
            try c.encode(provider, forKey: .provider)
            try c.encode(pricingPolicyVersion, forKey: .pricingPolicyVersion)
            try c.encode(currency, forKey: .currency)
            try c.encode(usage, forKey: .usage)
            try c.encode(priceBasis, forKey: .priceBasis)
            try c.encode(providerInvoiceReconciled, forKey: .providerInvoiceReconciled)
            try c.encode(rates, forKey: .rates)
            try c.encode(tax, forKey: .tax)
            try c.encode(minimumChargeMinorUnits, forKey: .minimumChargeMinorUnits)
            try c.encode(approvedMaxMinorUnits, forKey: .approvedMaxMinorUnits)
            try c.encode(amounts, forKey: .amounts)
            try c.encode(disclosure, forKey: .disclosure)
            try c.encode(settledAt, forKey: .settledAt)
            try c.encode(actionDecisionReceiptRef, forKey: .actionDecisionReceiptRef)
        }
    }

    struct PaymentResolution: Codable, Equatable, Sendable {
        struct Package: Codable, Equatable, Sendable { var id: String; var amountMinorUnits: Int64; var currency: String }
        var challengeID: String; var resourceRef: String; var defaultPackageMinorUnits: Int64; var minimumPackageMinorUnits: Int64
        var packages: [Package]; var checkoutPath: String; var statusPath: String; var rails: [String]
        var requiresAuthenticatedSubject: Bool; var transferable: Bool; var cashOut: Bool; var externalAcceptance: Bool
        var expiresAt: String; var confirmationAuthority: String; var retryAction: String
    }

    struct Amounts: Codable, Equatable, Sendable {
            let inputCostTicks: Int64
            let cachedInputCostTicks: Int64
            let outputCostTicks: Int64
            let requestCostTicks: Int64
            let baseCostTicks: Int64
            let markupCostTicks: Int64
            let netCostPlusTicks: Int64
            let taxOnCostPlusTicks: Int64
            let grossTariffTicks: Int64
            let minimumUpliftTicks: Int64
            let roundingTicks: Int64
            let calculatedMinorUnits: Int64
            let chargedMinorUnits: Int64
            let chargedTicks: Int64
            let capAbsorbedMinorUnits: Int64
            let allocatedTaxTicks: Int64
        }
}

/// HTTP status and body validity are independent. Callers must inspect phase,
/// httpStatus and issue before presenting any decoded result as success.
nonisolated struct BindingButlerTransportOutcome: Sendable {
    enum Phase: Sendable, Equatable { case challenge, action }
    enum Issue: Sendable, Equatable {
        case invalidBody, bodyTooLarge, unexpectedContentType, unexpectedStatus
        case redirectRefused, responseMismatch, networkFailure
    }
    enum Body: Sendable {
        case invocation(BindingButlerContract.Invocation), quote(BindingButlerContract.QuoteEnvelope)
        case prepared(BindingButlerContract.Prepared), approved(BindingButlerContract.Approved)
        case provider(BindingButlerContract.ProviderConfiguration), providers(BindingButlerContract.ProviderList)
        case keyInput(BindingButlerContract.KeyInput), removed(BindingButlerContract.Removed)
        case checkout(BindingButlerContract.Checkout), paymentStatus(BindingButlerContract.PaymentStatus)
        case serverError(BindingButlerContract.ServerError)
    }
    let phase: Phase
    let httpStatus: Int?
    let body: Body?
    let issue: Issue?
}
