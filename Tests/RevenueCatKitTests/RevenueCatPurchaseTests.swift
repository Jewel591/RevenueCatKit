import XCTest
@testable import RevenueCatKit

@MainActor
final class RevenueCatPurchaseTests: XCTestCase {
    override func setUp() {
        super.setUp()
        resetStandardRevocationGraceState()
    }
    func testPurchaseUsesEntitlementBeforeCancellationFlag() async throws {
        let (client, provider, optionID) = try await makeClientWithOption()
        provider.purchaseResponse = .success(
            .init(
                customerInfo: makeCustomerInfo(
                    appUserID: "user-a",
                    entitlement: makeEntitlement(isActiveInCurrentEnvironment: true)
                ),
                userCancelled: true
            )
        )

        let outcome = try await client.purchase(optionID)

        guard case .purchased(let snapshot) = outcome else {
            return XCTFail("Active entitlement must win over the cancellation flag")
        }
        XCTAssertEqual(snapshot.accessLevel, .premium)
        XCTAssertEqual(client.state.accessLevel, .premium)
    }

    func testPurchaseDistinguishesCancelledPendingAndNotEntitled() async throws {
        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .success(
                .init(
                    customerInfo: makeCustomerInfo(appUserID: "user-a"),
                    userCancelled: true
                )
            )
            let outcome = try await client.purchase(optionID)
            XCTAssertEqual(outcome, .cancelled)
        }

        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(.purchaseCancelled)
            let outcome = try await client.purchase(optionID)
            XCTAssertEqual(outcome, .cancelled)
        }

        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(.paymentPending)
            let outcome = try await client.purchase(optionID)
            XCTAssertEqual(outcome, .pending)
        }

        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .success(
                .init(
                    customerInfo: makeCustomerInfo(appUserID: "user-a"),
                    userCancelled: false
                )
            )
            let outcome = try await client.purchase(optionID)
            XCTAssertEqual(outcome, .notEntitled)
        }
    }

    func testProductAlreadyPurchasedRefetchesAndRequiresActiveEntitlement() async throws {
        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(.productAlreadyPurchased)
            provider.customerInfoResponses = [
                .success(
                    makeCustomerInfo(
                        appUserID: "user-a",
                        requestDate: Date(timeIntervalSince1970: 2_000),
                        entitlement: makeEntitlement(isActiveInCurrentEnvironment: true)
                    )
                ),
            ]
            guard case .purchased = try await client.purchase(optionID) else {
                return XCTFail("Expected refetched active entitlement")
            }
            XCTAssertEqual(provider.customerInfoPolicies.last, .fetchCurrent)
        }

        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(.productAlreadyPurchased)
            provider.customerInfoResponses = [
                .success(makeCustomerInfo(appUserID: "user-a", requestDate: Date(timeIntervalSince1970: 2_000))),
            ]
            await assertClientError(.invalidPurchase) {
                _ = try await client.purchase(optionID)
            }
        }

        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(.productAlreadyPurchased)
            provider.customerInfoResponses = [.failure(.network(.init(category: .network)))]
            await assertClientError(.networkUnavailable(.init(category: .network))) {
                _ = try await client.purchase(optionID)
            }
        }
    }

    func testAmbiguousStoreProblemRefetchesBeforeChoosingOutcome() async throws {
        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(.storeProblem)
            provider.customerInfoResponses = [
                .success(
                    makeCustomerInfo(
                        appUserID: "user-a",
                        requestDate: Date(timeIntervalSince1970: 2_000),
                        entitlement: makeEntitlement(isActiveInCurrentEnvironment: true)
                    )
                ),
            ]
            guard case .purchased = try await client.purchase(optionID) else {
                return XCTFail("Expected active entitlement after store problem")
            }
        }

        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(.storeProblem)
            provider.customerInfoResponses = [
                .success(makeCustomerInfo(appUserID: "user-a", requestDate: Date(timeIntervalSince1970: 2_000))),
            ]
            await assertClientError(.purchaseStatusUnknown) {
                _ = try await client.purchase(optionID)
            }
        }

        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(.storeProblem)
            provider.customerInfoResponses = [.failure(.network(.init(category: .network)))]
            await assertClientError(.networkUnavailable(.init(category: .network))) {
                _ = try await client.purchase(optionID)
            }
        }
    }

    /// Jewel591/MONO#851: the App Store had charged the customer, but the receipt upload lost its
    /// connection and the purchase was reported as failed.
    func testNetworkFailureAfterPaymentReturnsPurchasedWhenEntitlementIsActive() async throws {
        let (client, provider, optionID) = try await makeClientWithOption()
        provider.purchaseResponse = .failure(.network(connectionLost))
        provider.customerInfoResponses = [.success(activeCustomerInfo)]

        guard case .purchased(let snapshot) = try await client.purchase(optionID) else {
            return XCTFail("An active entitlement must win over the lost connection")
        }

        XCTAssertEqual(snapshot.accessLevel, .premium)
        XCTAssertEqual(provider.customerInfoPolicies.last, .fetchCurrent)
        XCTAssertEqual(provider.purchaseCallCount, 1)
        XCTAssertEqual(client.state.operation, .idle)
    }

    /// Jewel591/MONO#851: an answered check without the entitlement is still a network failure.
    func testNetworkFailureStaysNetworkUnavailableWhenCheckFindsNoEntitlement() async throws {
        let (client, provider, optionID) = try await makeClientWithOption(
            timing: .init(foregroundWait: .seconds(30), retryDelays: [.zero, .zero])
        )
        let checksBeforePurchase = provider.customerInfoPolicies.count
        provider.purchaseResponse = .failure(.network(connectionLost))
        provider.customerInfoResponses = [
            .success(makeCustomerInfo(appUserID: "user-a", requestDate: Date(timeIntervalSince1970: 2_000))),
        ]

        await assertClientError(.networkUnavailable(connectionLost)) {
            _ = try await client.purchase(optionID)
        }

        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(provider.customerInfoPolicies.count, checksBeforePurchase + 1)
        XCTAssertEqual(client.state.accessLevel, .free)
    }

    /// Jewel591/MONO#851: when the check also fails the result is unknown, not failed, and the Kit
    /// keeps checking until the entitlement arrives.
    func testNetworkFailureIsPendingConfirmationWhenCheckFailsAndKeepsChecking() async throws {
        let (client, provider, optionID) = try await makeClientWithOption(
            timing: .init(foregroundWait: .seconds(30), retryDelays: [.zero, .zero, .zero])
        )
        let checksBeforePurchase = provider.customerInfoPolicies.count
        provider.purchaseResponse = .failure(.network(connectionLost))
        provider.customerInfoResponses = [
            .failure(.network(.init(category: .offline))),
            .success(makeCustomerInfo(appUserID: "user-a", requestDate: Date(timeIntervalSince1970: 2_000))),
            .success(activeCustomerInfo),
        ]

        let outcome = try await client.purchase(optionID)

        XCTAssertEqual(outcome, .confirmationPending(connectionLost))
        XCTAssertEqual(client.state.operation, .idle)
        let didConfirm = await waitUntil { client.state.accessLevel == .premium }
        XCTAssertTrue(didConfirm)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(provider.customerInfoPolicies.count, checksBeforePurchase + 3)
        XCTAssertEqual(provider.purchaseCallCount, 1)
    }

    /// Jewel591/MONO#851: one observed upload hung for 51 seconds, so the paywall must not wait for
    /// the check to finish.
    func testNetworkFailureIsPendingConfirmationWhenCheckOutlastsForegroundWait() async throws {
        let (client, provider, optionID) = try await makeClientWithOption(
            timing: .init(foregroundWait: .milliseconds(20), retryDelays: [])
        )
        provider.purchaseResponse = .failure(.network(connectionLost))
        provider.suspendCustomerInfo = true
        // Releases the check if the client waits for it, so a regression fails instead of hanging.
        let safetyRelease = Task { @MainActor in
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            provider.resumeCustomerInfo(with: .failure(.network(.init(category: .network))))
        }
        defer { safetyRelease.cancel() }

        let outcome = try await client.purchase(optionID)

        XCTAssertEqual(outcome, .confirmationPending(connectionLost))
        XCTAssertTrue(provider.suspendCustomerInfo, "The check must still be running")
        XCTAssertEqual(client.state.operation, .idle)
        XCTAssertEqual(client.state.accessLevel, .free)

        provider.resumeCustomerInfo(with: .success(activeCustomerInfo))
        let didConfirm = await waitUntil { client.state.accessLevel == .premium }
        XCTAssertTrue(didConfirm)
    }

    /// Jewel591/MONO#851: StoreKit can lose the network before charging. A member who was buying a
    /// different plan still has the old entitlement, which says nothing about this purchase.
    func testNetworkFailureIsNotPurchasedWhenOnlyTheExistingMembershipIsActive() async throws {
        let (client, provider, optionID) = try await makeClientWithOption(
            initialCustomerInfo: memberCustomerInfo(requestedAt: 1_000)
        )
        XCTAssertEqual(client.state.accessLevel, .premium)
        provider.purchaseResponse = .failure(.network(connectionLost))
        provider.customerInfoResponses = [.success(memberCustomerInfo(requestedAt: 2_000))]

        await assertClientError(.networkUnavailable(connectionLost)) {
            _ = try await client.purchase(optionID)
        }

        XCTAssertEqual(client.state.accessLevel, .premium)
    }

    /// Jewel591/MONO#851: an existing membership must not end the background checks early either.
    func testPendingConfirmationKeepsCheckingForMemberUntilNewProductIsRecorded() async throws {
        let (client, provider, optionID) = try await makeClientWithOption(
            timing: .init(foregroundWait: .seconds(30), retryDelays: [.zero, .zero, .zero]),
            initialCustomerInfo: memberCustomerInfo(requestedAt: 1_000)
        )
        let checksBeforePurchase = provider.customerInfoPolicies.count
        provider.purchaseResponse = .failure(.network(connectionLost))
        provider.customerInfoResponses = [
            .failure(.network(.init(category: .offline))),
            .success(memberCustomerInfo(requestedAt: 2_000)),
            .success(activeCustomerInfo),
        ]

        let outcome = try await client.purchase(optionID)

        XCTAssertEqual(outcome, .confirmationPending(connectionLost))
        let didRecordPurchase = await waitUntil {
            client.state.entitlement?.diagnostics.allPurchasedProductIDs.contains("premium.monthly") == true
        }
        XCTAssertTrue(didRecordPurchase)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(provider.customerInfoPolicies.count, checksBeforePurchase + 3)
    }

    /// Jewel591/MONO#851: a late confirmation belongs to the buyer, never to the next account.
    func testLatePurchaseConfirmationCannotGrantNewIdentity() async throws {
        let (client, provider, optionID) = try await makeClientWithOption(
            timing: .init(foregroundWait: .milliseconds(20), retryDelays: [.zero])
        )
        provider.purchaseResponse = .failure(.network(connectionLost))
        provider.suspendCustomerInfo = true
        let safetyRelease = Task { @MainActor in
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            provider.resumeCustomerInfo(with: .failure(.network(.init(category: .network))))
        }
        defer { safetyRelease.cancel() }
        let outcome = try await client.purchase(optionID)
        XCTAssertEqual(outcome, .confirmationPending(connectionLost))

        client.setDesiredIdentity(.account("user-b"))
        let didSwitch = await waitUntil {
            client.state.currentAppUserID == "user-b" && client.state.identityAlignment == .matching
        }
        XCTAssertTrue(didSwitch)
        let checksAfterSwitch = provider.customerInfoPolicies.count
        provider.resumeCustomerInfo(with: .success(activeCustomerInfo))

        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(client.state.accessLevel, .free)
        XCTAssertEqual(provider.customerInfoPolicies.count, checksAfterSwitch)
    }

    func testPurchaseErrorNormalization() async throws {
        let mappings: [(ProviderError, RevenueCatClientError)] = [
            (.network(.init(category: .network)), .networkUnavailable(.init(category: .network))),
            (.purchaseNotAllowed, .storeUnavailable),
            (.productNotAvailable, .storeUnavailable),
            (.purchaseInvalid, .invalidPurchase),
            (.invalidReceipt, .invalidPurchase),
            (.invalidAppUserID, .invalidPurchase),
            (.operationInProgress, .operationInProgress),
            (.unknown(nil), .unknown(nil)),
        ]

        for (providerError, clientError) in mappings {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .failure(providerError)
            await assertClientError(clientError) {
                _ = try await client.purchase(optionID)
            }
        }
    }

    func testCallerCancellationDoesNotReleaseGateBeforeProviderCompletes() async throws {
        let (client, provider, optionID) = try await makeClientWithOption()
        provider.suspendPurchase = true
        let purchase = Task { @MainActor in
            try await client.purchase(optionID)
        }
        let didStartPurchase = await waitUntil { provider.purchaseCallCount == 1 }
        XCTAssertTrue(didStartPurchase)

        purchase.cancel()
        await assertClientError(.operationInProgress) {
            _ = try await client.purchase(optionID)
        }
        await assertClientError(.operationInProgress) {
            _ = try await client.restorePurchases()
        }
        XCTAssertEqual(provider.purchaseCallCount, 1)
        XCTAssertEqual(provider.restoreCallCount, 0)
        XCTAssertEqual(client.state.operation, .purchasing(optionID))

        provider.resumePurchase(
            with: .success(
                .init(
                    customerInfo: makeCustomerInfo(
                        appUserID: "user-a",
                        entitlement: makeEntitlement(isActiveInCurrentEnvironment: true)
                    ),
                    userCancelled: false
                )
            )
        )
        do {
            _ = try await purchase.value
            XCTFail("Cancelled caller should receive CancellationError")
        } catch is CancellationError {
            // Expected. The provider task still reconciled state first.
        }
        XCTAssertEqual(client.state.operation, .idle)
        XCTAssertEqual(client.state.accessLevel, .premium)
    }

    func testStalePurchaseCompletionCannotGrantNewIdentity() async throws {
        let (client, provider, optionID) = try await makeClientWithOption()
        provider.suspendPurchase = true
        let purchase = Task { @MainActor in
            try await client.purchase(optionID)
        }
        let didStartPurchase = await waitUntil { provider.purchaseCallCount == 1 }
        XCTAssertTrue(didStartPurchase)

        provider.appUserID = "user-b"
        provider.isAnonymous = false
        provider.resumePurchase(
            with: .success(
                .init(
                    customerInfo: makeCustomerInfo(
                        appUserID: "user-a",
                        entitlement: makeEntitlement(isActiveInCurrentEnvironment: true)
                    ),
                    userCancelled: false
                )
            )
        )

        do {
            _ = try await purchase.value
            XCTFail("Expected stale purchase to fail")
        } catch let error as RevenueCatClientError {
            XCTAssertEqual(error, .identityChangedDuringOperation)
        }
        XCTAssertEqual(client.state.accessLevel, .free)
        XCTAssertEqual(client.state.operation, .idle)
    }

    func testRestoreUsesCurrentEnvironmentEntitlement() async throws {
        do {
            let provider = FakeRevenueCatProvider()
            let client = try await makeConfiguredClient(provider: provider)
            provider.restoreResponse = .success(
                makeCustomerInfo(
                    appUserID: "user-a",
                    requestDate: Date(timeIntervalSince1970: 2_000),
                    entitlement: makeEntitlement(isActiveInCurrentEnvironment: true)
                )
            )
            guard case .restored(let snapshot) = try await client.restorePurchases() else {
                return XCTFail("Expected restored entitlement")
            }
            XCTAssertEqual(snapshot.accessLevel, .premium)
        }

        do {
            let provider = FakeRevenueCatProvider()
            let client = try await makeConfiguredClient(provider: provider)
            provider.restoreResponse = .success(
                makeCustomerInfo(
                    appUserID: "user-a",
                    requestDate: Date(timeIntervalSince1970: 2_000),
                    entitlement: makeEntitlement(
                        isActiveInCurrentEnvironment: false,
                        isActiveInAnyEnvironment: true
                    )
                )
            )
            let outcome = try await client.restorePurchases()
            XCTAssertEqual(outcome, .noActiveEntitlement)
        }
    }

    func testBillingGracePeriodStillGrantsPurchaseAndRestoreOutcomes() async throws {
        let marker = Date(timeIntervalSince1970: 1_500)

        do {
            let (client, provider, optionID) = try await makeClientWithOption()
            provider.purchaseResponse = .success(
                .init(
                    customerInfo: makeCustomerInfo(
                        appUserID: "user-a",
                        entitlement: makeEntitlement(
                            isActiveInCurrentEnvironment: true,
                            billingIssueDetectedAt: marker
                        )
                    ),
                    userCancelled: false
                )
            )

            guard case .purchased(let snapshot) = try await client.purchase(optionID) else {
                return XCTFail("An active entitlement in grace period must still grant access")
            }
            XCTAssertEqual(snapshot.accessLevel, .premiumInGracePeriod)
        }

        do {
            let provider = FakeRevenueCatProvider()
            let client = try await makeConfiguredClient(provider: provider)
            provider.restoreResponse = .success(
                makeCustomerInfo(
                    appUserID: "user-a",
                    entitlement: makeEntitlement(
                        isActiveInCurrentEnvironment: true,
                        billingIssueDetectedAt: marker
                    )
                )
            )

            guard case .restored(let snapshot) = try await client.restorePurchases() else {
                return XCTFail("An active entitlement in grace period must be restorable")
            }
            XCTAssertEqual(snapshot.accessLevel, .premiumInGracePeriod)
        }
    }

    func testDesiredAnonymousProviderErrorIsNormalizedIntoAlignmentState() async throws {
        let provider = FakeRevenueCatProvider()
        let client = try await makeConfiguredClient(provider: provider)
        provider.logOutResponse = .failure(.logOutAnonymousUser)

        client.setDesiredIdentity(.anonymous)

        let didPublishFailure = await waitUntil {
            client.state.identityAlignment == .failed(.identityOperationNotAllowed)
        }
        XCTAssertTrue(didPublishFailure)
    }

    private let connectionLost = NetworkFailureDiagnostics(
        category: .network,
        transportCode: .connectionLost
    )

    private var activeCustomerInfo: ProviderCustomerInfo {
        makeCustomerInfo(
            appUserID: "user-a",
            requestDate: Date(timeIntervalSince1970: 3_000),
            entitlement: makeEntitlement(isActiveInCurrentEnvironment: true),
            allPurchasedProductIDs: ["premium.monthly"]
        )
    }

    /// Premium through a product other than the one these tests buy.
    private func memberCustomerInfo(requestedAt seconds: TimeInterval) -> ProviderCustomerInfo {
        makeCustomerInfo(
            appUserID: "user-a",
            requestDate: Date(timeIntervalSince1970: seconds),
            entitlement: makeEntitlement(
                isActiveInCurrentEnvironment: true,
                productID: "premium.yearly"
            ),
            allPurchasedProductIDs: ["premium.yearly"]
        )
    }

    private func makeClientWithOption(
        timing: PurchaseConfirmationTiming = .companyDefault,
        initialCustomerInfo: ProviderCustomerInfo? = nil
    ) async throws -> (
        client: RevenueCatClient,
        provider: FakeRevenueCatProvider,
        optionID: PurchaseOptionID
    ) {
        let provider = FakeRevenueCatProvider()
        let client = try await makeConfiguredClient(
            provider: provider,
            initialCustomerInfo: initialCustomerInfo,
            purchaseConfirmationTiming: timing
        )
        provider.offeringValue = makeProviderOffering()
        guard case .available(let offering) = try await client.loadOffering() else {
            throw RevenueCatClientError.optionUnavailable
        }
        return (client, provider, offering.purchaseOptions[0].id)
    }
}
