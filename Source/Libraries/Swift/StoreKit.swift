// The Swift half of StoreKit, for a computer without an App Store. Names and behavior are from
// Apple's documentation. There are no products and nobody bought anything: `Never` in a type makes
// sure that no value of it can exist, so nothing here can invent a purchase. Texts of raw values
// are those of the App Store Server API.

import _Concurrency
@_exported import Foundation

public enum StoreKitError: Error {
    case unknown
    case userCancelled
    case networkError(URLError)
    case systemError(any Error)
    case notAvailableInStorefront
    case notEntitled
    case unsupported
}

// ---- The shop ----

public enum AppStore {
    public static var canMakePayments: Bool { false }
    public static var deviceVerificationID: UUID? { nil }
    public static func sync() async throws { throw StoreKitError.unsupported }

    public struct Environment: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let production = Self(rawValue: "Production")
        public static let sandbox = Self(rawValue: "Sandbox")
        public static let xcode = Self(rawValue: "Xcode")
    }
}

@frozen public enum VerificationResult<SignedType> {
    public enum VerificationError: Error, Hashable {
        case revokedCertificate
        case invalidCertificateChain
        case invalidDeviceVerification
        case invalidEncoding
        case invalidSignature
        case missingRequiredProperties
    }
    case unverified(SignedType, VerificationError)
    case verified(SignedType)

    public var payloadValue: SignedType {
        get throws {
            switch self {
            case .verified(let value): return value
            case .unverified(_, let error): throw error
            }
        }
    }
    public var unsafePayloadValue: SignedType {
        switch self {
        case .verified(let value), .unverified(let value, _): return value
        }
    }
}
extension VerificationResult: Equatable where SignedType: Equatable {}
extension VerificationResult: Hashable where SignedType: Hashable {}
extension VerificationResult: Sendable where SignedType: Sendable {}

// ---- What a person bought ----

public struct Transaction: Identifiable, Hashable, Sendable {
    let nothing: Never

    public var id: UInt64 { switch nothing {} }
    public var originalID: UInt64 { switch nothing {} }
    public var webOrderLineItemID: String? { switch nothing {} }
    public var productID: String { switch nothing {} }
    public var productType: Product.ProductType { switch nothing {} }
    public var subscriptionGroupID: String? { switch nothing {} }
    public var appBundleID: String { switch nothing {} }
    public var appAccountToken: UUID? { switch nothing {} }
    public var environment: AppStore.Environment { switch nothing {} }
    public var purchaseDate: Date { switch nothing {} }
    public var originalPurchaseDate: Date { switch nothing {} }
    public var expirationDate: Date? { switch nothing {} }
    public var revocationDate: Date? { switch nothing {} }
    public var signedDate: Date { switch nothing {} }
    public var purchasedQuantity: Int { switch nothing {} }
    public var isUpgraded: Bool { switch nothing {} }
    public var price: Decimal? { switch nothing {} }
    public var offer: Offer? { switch nothing {} }
    public var deviceVerification: Data { switch nothing {} }
    public var deviceVerificationNonce: UUID { switch nothing {} }
    public var jsonRepresentation: Data { switch nothing {} }
    public func finish() async { switch nothing {} }

    public struct Offer: Hashable, Sendable {
        let nothing: Never
        public var id: String? { switch nothing {} }
        public var paymentMode: PaymentMode? { switch nothing {} }

        public struct PaymentMode: RawRepresentable, Hashable, Sendable {
            public let rawValue: String
            public init(rawValue: String) { self.rawValue = rawValue }
            public static let freeTrial = Self(rawValue: "FREE_TRIAL")
            public static let payAsYouGo = Self(rawValue: "PAY_AS_YOU_GO")
            public static let payUpFront = Self(rawValue: "PAY_UP_FRONT")
        }
    }

    public struct Transactions: AsyncSequence, Sendable {
        public typealias Element = VerificationResult<Transaction>
        let waits: Bool

        public struct AsyncIterator: AsyncIteratorProtocol {
            let waits: Bool
            public mutating func next() async -> VerificationResult<Transaction>? {
                // New ones could still come while the program runs, so this has no end.
                while waits && !Task.isCancelled { try? await Task.sleep(nanoseconds: .max) }
                return nil
            }
        }
        public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(waits: waits) }
    }
    public static var updates: Transactions { Transactions(waits: true) }
    public static var all: Transactions { Transactions(waits: false) }
    public static var unfinished: Transactions { Transactions(waits: false) }
    public static var currentEntitlements: Transactions { Transactions(waits: false) }
    public static func latest(for productID: String) async -> VerificationResult<Transaction>? { nil }
    public static func currentEntitlement(for productID: String) async -> VerificationResult<Transaction>? { nil }
}

public struct AppTransaction: Hashable, Sendable {
    let nothing: Never

    public var appID: UInt64? { switch nothing {} }
    public var appVersion: String { switch nothing {} }
    public var appVersionID: UInt64? { switch nothing {} }
    public var bundleID: String { switch nothing {} }
    public var environment: AppStore.Environment { switch nothing {} }
    public var originalAppVersion: String { switch nothing {} }
    public var originalPurchaseDate: Date { switch nothing {} }
    public var preorderDate: Date? { switch nothing {} }
    public var signedDate: Date { switch nothing {} }
    public var deviceVerification: Data { switch nothing {} }
    public var deviceVerificationNonce: UUID { switch nothing {} }
    public var jsonRepresentation: Data { switch nothing {} }

    // Documented to throw if there is none, or if nobody is signed in to the App Store.
    public static var shared: VerificationResult<AppTransaction> {
        get async throws { throw StoreKitError.unsupported }
    }
    public static func refresh() async throws -> VerificationResult<AppTransaction> { throw StoreKitError.unsupported }
}
extension VerificationResult where SignedType == AppTransaction {
    public var jwsRepresentation: String { switch unsafePayloadValue.nothing {} }
}
extension VerificationResult where SignedType == Transaction {
    public var jwsRepresentation: String { switch unsafePayloadValue.nothing {} }
}

// ---- What there is to buy ----

public struct Product: Identifiable, Hashable, Sendable {
    let nothing: Never

    public var id: String { switch nothing {} }
    public var type: ProductType { switch nothing {} }
    public var displayName: String { switch nothing {} }
    public var description: String { switch nothing {} }
    public var displayPrice: String { switch nothing {} }
    public var price: Decimal { switch nothing {} }
    public var isFamilyShareable: Bool { switch nothing {} }
    public var subscription: SubscriptionInfo? { switch nothing {} }
    public var jsonRepresentation: Data { switch nothing {} }

    public static func products<Identifiers>(for identifiers: Identifiers) async throws -> [Product]
    where Identifiers: Collection, Identifiers.Element == String { throw StoreKitError.unsupported }

    public struct ProductType: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let consumable = Self(rawValue: "Consumable")
        public static let nonConsumable = Self(rawValue: "Non-Consumable")
        public static let nonRenewable = Self(rawValue: "Non-Renewing Subscription")
        public static let autoRenewable = Self(rawValue: "Auto-Renewable Subscription")
    }

    public struct SubscriptionInfo: Hashable, Sendable {
        let nothing: Never
        public var subscriptionGroupID: String { switch nothing {} }
        public var subscriptionPeriod: SubscriptionPeriod { switch nothing {} }
        public var introductoryOffer: SubscriptionOffer? { switch nothing {} }
        public var promotionalOffers: [SubscriptionOffer] { switch nothing {} }
    }

    public struct SubscriptionPeriod: Hashable, Sendable {
        public enum Unit: Hashable, Sendable {
            case day, week, month, year
        }
        public let unit: Unit
        public let value: Int
    }

    public struct SubscriptionOffer: Hashable, Sendable {
        let nothing: Never
        public var id: String? { switch nothing {} }
        public var displayPrice: String { switch nothing {} }
        public var price: Decimal { switch nothing {} }
        public var paymentMode: PaymentMode { switch nothing {} }
        public var period: SubscriptionPeriod { switch nothing {} }
        public var periodCount: Int { switch nothing {} }

        public struct PaymentMode: RawRepresentable, Hashable, Sendable {
            public let rawValue: String
            public init(rawValue: String) { self.rawValue = rawValue }
            public static let freeTrial = Self(rawValue: "FREE_TRIAL")
            public static let payAsYouGo = Self(rawValue: "PAY_AS_YOU_GO")
            public static let payUpFront = Self(rawValue: "PAY_UP_FRONT")
        }
    }
}
