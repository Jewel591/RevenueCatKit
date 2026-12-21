import Foundation
import Testing
@testable import RevenueCatKit

// #461: a fresh anonymous installation can be free even though StoreKit owns a purchase.
@MainActor
struct AnonymousRecoveryTests {
    private let provider = FakeRevenueCatProvider()
    private let id = "$RCAnonymousID:\(UUID().uuidString)"

    private var paid: ProviderCustomerInfo {
        makeCustomerInfo(
            appUserID: id,
            entitlement: makeEntitlement(isActiveInCurrentEnvironment: true, expirationDate: nil)
        )
    }

    private func configured(
        policy: RevenueCatClient.IdentityPolicy = .anonymousOnly
    ) async throws -> RevenueCatClient {
        provider.appUserID = id
        provider.isAnonymous = true
        provider.ownsVerifiedPurchase = true
        let client = RevenueCatClient(provider: provider)
        client.setDesiredIdentity(.anonymous)
        try await client.configure(makeConfiguration(identityPolicy: policy))
        try await client.forceRefresh()
        return client
    }

    @Test func finishedPurchaseOnFreshAnonymousIdentity() async throws {
        let client = try await configured()
        provider.syncResponses = [.success(paid)]
        #expect(client.state.accessLevel == .free)
        #expect(provider.syncCount == 0)
        guard case .restored = try await client.recoverAnonymousPurchasesIfNeeded() else {
            Issue.record("Expected a confirmed entitlement")
            return
        }
        #expect(client.state.accessLevel == .premium)
        #expect(client.state.entitlement?.freshness == .networkConfirmed)
        try await client.recoverAnonymousPurchasesIfNeeded()
        #expect(provider.probeCount == 1)
        #expect(provider.syncCount == 1)
        #expect(provider.restoreCallCount == 0)
        #expect(provider.logInCallCount == 0)
    }

    @Test func existingGraceIsNotAnInvitationToSync() async throws {
        let client = try await configured()
        provider.customerInfoResponses = [.success(paid)]
        try await client.forceRefresh()
        try await client.forceRefresh()
        #expect(client.state.accessLevel == .premiumInGracePeriod)
        try await client.recoverAnonymousPurchasesIfNeeded()
        #expect(provider.probeCount == 0)
        #expect(provider.syncCount == 0)
    }

    @Test func skipsAccountCapableClientsEvenWhenSignedOut() async throws {
        let client = try await configured(policy: .anonymousAndIdentified)
        try await client.recoverAnonymousPurchasesIfNeeded()
        #expect(provider.probeCount == 0)
        #expect(provider.syncCount == 0)
    }

    @Test func noEvidenceDoesNotUseRetryAndLocalOwnershipNeverGrantsAccess() async throws {
        let client = try await configured()
        provider.ownsVerifiedPurchase = false
        for _ in 0..<3 { try await client.recoverAnonymousPurchasesIfNeeded() }
        #expect(provider.syncCount == 0)
        provider.ownsVerifiedPurchase = true
        guard case .noActiveEntitlement = try await client.recoverAnonymousPurchasesIfNeeded() else {
            Issue.record("An empty sync result must not grant access")
            return
        }
        #expect(client.state.accessLevel == .free)
        provider.syncResponses = [.success(paid)]
        try await client.recoverAnonymousPurchasesIfNeeded()
        #expect(provider.syncCount == 2)
        #expect(client.state.accessLevel == .premium)
    }

    @Test func failedSyncIsRetryableAndManualRestoreRemainsAvailable() async throws {
        let client = try await configured()
        provider.syncResponses = [.failure(.network(.init(category: .offline)))]
        await assertClientError(.networkUnavailable(.init(category: .offline))) {
            try await client.recoverAnonymousPurchasesIfNeeded()
        }
        for _ in 0..<3 { try await client.recoverAnonymousPurchasesIfNeeded() }
        #expect(provider.syncCount == 2)
        #expect(client.state.accessLevel == .free)
        provider.restoreResponse = .success(paid)
        _ = try await client.restorePurchases()
        #expect(provider.restoreCallCount == 1)
        #expect(client.state.accessLevel == .premium)
    }

    @Test func mismatchedCustomerCannotUnlock() async throws {
        let client = try await configured()
        provider.syncResponses = [.success(makeCustomerInfo(
            appUserID: "other", entitlement: makeEntitlement(isActiveInCurrentEnvironment: true)
        ))]
        await assertClientError(.identityChangedDuringOperation) {
            try await client.recoverAnonymousPurchasesIfNeeded()
        }
        #expect(client.state.accessLevel == .free)
    }

    @Test func concurrentSilentAndManualRestoresShareOneSuccessfulSync() async throws {
        let client = try await configured()
        provider.suspendSync = true
        let first = Task { try await client.recoverAnonymousPurchasesIfNeeded() }
        let started = await waitUntil { provider.syncCount == 1 }
        guard started else {
            Issue.record("Expected the silent restore to start")
            return
        }
        #expect(client.state.operation == .restoring)
        let second = Task { try await client.recoverAnonymousPurchasesIfNeeded() }
        Task { provider.resumeSync(with: paid) }
        _ = try await client.restorePurchases()
        _ = try await first.value
        _ = try await second.value
        #expect(client.state.operation == .idle)
        #expect(client.state.accessLevel == .premium)
        #expect(provider.syncCount == 1)
        #expect(provider.restoreCallCount == 0)
    }
}
