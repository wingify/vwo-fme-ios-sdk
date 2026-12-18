/**
 * Copyright 2024-2026 Wingify Software Pvt. Ltd.
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 * http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import XCTest
#if canImport(Wingify_FME)
@testable import Wingify_FME
#elseif canImport(VWO_FME)
@testable import VWO_FME
#endif

/// Covers `fetchFlags` (evaluate without variation-shown) and `exposeResult` (send that impression later).
final class FetchFlagsAndExposeResultTests: XCTestCase {

    private var storageService: StorageService!

    override func setUp() {
        super.setUp()
        storageService = StorageService()
        storageService.emptyLocalStorageSuite()
    }

    override func tearDown() {
        storageService.emptyLocalStorageSuite()
        storageService = nil
        WingifyFme.clearAllInstances()
        super.tearDown()
    }

    func testFetchFlagsReturnsTheDecisionWithoutMarkingVariationShownSent() {
        let (fme, client) = makeClient()
        let context = WingifyUserContext(id: "user_id", customVariables: [:])

        let collection = fetchFlags(fme, names: ["feature1"], context: context)
        let flag = collection.get("feature1")

        XCTAssertEqual(collection.size(), 1)
        XCTAssertTrue(collection.keys().contains("feature1"))
        XCTAssertTrue(flag.isEnabled())
        XCTAssertEqual(flag.getVariable(key: "int", defaultValue: 0) as? Int, 10)
        XCTAssertEqual(variationShownSent(featureKey: "feature1", context: context, client: client), false)
        XCTAssertFalse(flag.isImpressionAlreadySent())
    }

    func testExposeResultOnFetchedFlagSendsTheDeferredImpressionOnce() {
        let (fme, client) = makeClient()
        let context = WingifyUserContext(id: "user_id", customVariables: [:])
        let flag = fetchFlags(fme, names: ["feature1"], context: context).get("feature1")

        XCTAssertTrue(flag.exposeResult())
        XCTAssertTrue(flag.isImpressionAlreadySent())
        XCTAssertEqual(variationShownSent(featureKey: "feature1", context: context, client: client), true)

        XCTAssertFalse(flag.exposeResult())
        XCTAssertFalse(fme.exposeResult(featureKey: "feature1", context: context))
    }

    func testInstanceExposeResultRebuildsTheImpressionFromStorage() {
        let (fme, client) = makeClient()
        let context = WingifyUserContext(id: "user_id", customVariables: [:])
        let flag = fetchFlags(fme, names: ["feature1"], context: context).get("feature1")

        XCTAssertEqual(variationShownSent(featureKey: "feature1", context: context, client: client), false)
        XCTAssertTrue(fme.exposeResult(featureKey: "feature1", context: context))
        XCTAssertEqual(variationShownSent(featureKey: "feature1", context: context, client: client), true)

        XCTAssertFalse(fme.exposeResult(featureKey: "feature1", context: context))
        XCTAssertFalse(flag.exposeResult())
    }

    func testGetFlagsThatAlreadySentImpressionsMakesExposeResultANoOp() {
        let (fme, client) = makeClient()
        let context = WingifyUserContext(id: "user_id", customVariables: [:])
        let collection = getFlags(
            fme,
            names: ["feature1"],
            context: context,
            shouldSendTrackingCalls: true,
            shouldSendUserTrackCalls: false
        )
        let flag = collection.get("feature1")

        XCTAssertTrue(flag.isEnabled())
        XCTAssertEqual(variationShownSent(featureKey: "feature1", context: context, client: client), true)
        XCTAssertFalse(flag.exposeResult())
        XCTAssertFalse(fme.exposeResult(featureKey: "feature1", context: context))
    }

    func testFetchFlagsWithNilNamesEvaluatesEveryFeature() {
        let (fme, client) = makeClient(settingsFile: .SettingsWithSameSalt)
        let context = WingifyUserContext(id: "user_id", customVariables: [:])
        let expectedKeys = Set((client.processedSettings?.features ?? []).compactMap { $0.key }.filter { !$0.isEmpty })

        let collection = fetchFlags(fme, names: nil, context: context)

        XCTAssertEqual(collection.keys(), expectedKeys)
        XCTAssertEqual(collection.size(), expectedKeys.count)
        XCTAssertGreaterThan(collection.size(), 1)
    }

    func testFetchFlagsDeduplicatesRequestedNames() {
        let (fme, _) = makeClient()
        let context = WingifyUserContext(id: "user_id", customVariables: [:])

        let collection = fetchFlags(fme, names: ["feature1", "feature1"], context: context)

        XCTAssertEqual(collection.size(), 1)
        XCTAssertTrue(collection.get("feature1").isEnabled())
    }

    func testFetchFlagsUnknownKeyIsDisabledAndExposeResultDoesNothing() {
        let (fme, client) = makeClient()
        let context = WingifyUserContext(id: "user_id", customVariables: [:])

        let flag = fetchFlags(fme, names: ["missing_feature"], context: context).get("missing_feature")

        XCTAssertFalse(flag.isEnabled())
        XCTAssertFalse(flag.exposeResult())
        XCTAssertFalse(fme.exposeResult(featureKey: "missing_feature", context: context))
        XCTAssertNil(variationShownSent(featureKey: "missing_feature", context: context, client: client))
    }

    func testExposeResultWithoutAPriorDecisionReturnsFalse() {
        let (fme, _) = makeClient()
        let context = WingifyUserContext(id: "user_id", customVariables: [:])

        XCTAssertFalse(fme.exposeResult(featureKey: "feature1", context: context))
        XCTAssertFalse(GetFlag().exposeResult())
    }

    func testExposeResultWithEmptyUserIdReturnsFalse() {
        let (fme, _) = makeClient()
        let context = WingifyUserContext(id: "", customVariables: [:])

        XCTAssertFalse(fme.exposeResult(featureKey: "feature1", context: context))
    }

    func testFetchFlagsWithEmptyUserIdReturnsDisabledFlags() {
        let (fme, _) = makeClient()
        let context = WingifyUserContext(id: "", customVariables: [:])

        let collection = fetchFlags(fme, names: ["feature1"], context: context)

        XCTAssertFalse(collection.get("feature1").isEnabled())
        XCTAssertFalse(collection.get("feature1").exposeResult())
    }

    func testGetFlagsAndFetchFlagsAreBlockedWhilePanicModeIsActive() {
        let logTransport = MockLogTransport()
        let integrations = MockIntegrationCallback()
        let network = RecordingNetworkClient(sdkKey: "panic-getflags-test")
        let previousConfig = NetworkManager.config
        var testConfig = previousConfig ?? GlobalRequestModel()
        if testConfig.baseUrl?.isEmpty != false {
            testConfig.baseUrl = "https://example.test"
        }
        NetworkManager.config = testConfig
        NetworkManager.replaceClientForTesting(network)
        defer {
            NetworkManager.config = previousConfig
            NetworkManager.replaceClientForTesting(NetworkClient())
        }

        let (fme, client) = makeClient(
            accountId: 990_016,
            sdkKey: "panic-getflags-test",
            integrations: integrations,
            logLevel: .debug,
            logTransport: logTransport,
            shouldTriggerIntegrationCallbackAlways: true
        )
        waitUntilLogManagerUses(logTransport)

        let sameUser = WingifyUserContext(id: "user_id", customVariables: [:])
        let enabled = getFlags(
            fme,
            names: ["feature1"],
            context: sameUser,
            shouldSendTrackingCalls: false,
            shouldSendUserTrackCalls: false
        ).get("feature1")
        XCTAssertTrue(enabled.isEnabled())
        XCTAssertEqual(enabled.getVariable(key: "int", defaultValue: 0) as? Int, 10)
        XCTAssertTrue(integrations.executeCalled)

        let panicTs = Int64(Date().timeIntervalSince1970 * 1000)
        let panicResult = client.createServiceContainer()?.panicManager.applyResponseControl(
            responseData: "{\"panicMode\":\(panicTs)}",
            logger: nil
        )
        XCTAssertEqual(panicResult?.isPanicActive, true)
        integrations.executeCalled = false
        network.reset()

        let pingExpectation = expectation(description: "control pings")
        pingExpectation.expectedFulfillmentCount = 4
        network.onControlPing = { pingExpectation.fulfill() }

        let sameUserGetFlags = getFlags(
            fme,
            names: ["feature1"],
            context: sameUser,
            shouldSendTrackingCalls: true,
            shouldSendUserTrackCalls: true
        ).get("feature1")
        let sameUserFetch = fetchFlags(fme, names: ["feature1"], context: sameUser).get("feature1")

        let newUser = WingifyUserContext(id: "new_user", customVariables: [:])
        let newUserGetFlags = getFlags(
            fme,
            names: ["feature1"],
            context: newUser,
            shouldSendTrackingCalls: true,
            shouldSendUserTrackCalls: true
        ).get("feature1")
        let newUserFetch = fetchFlags(fme, names: ["feature1"], context: newUser).get("feature1")

        for flag in [sameUserGetFlags, sameUserFetch, newUserGetFlags, newUserFetch] {
            XCTAssertFalse(flag.isEnabled())
            XCTAssertEqual(flag.getVariable(key: "int", defaultValue: 0) as? Int, 0)
            XCTAssertTrue(flag.getVariables().isEmpty)
            XCTAssertFalse(flag.exposeResult())
        }
        XCTAssertFalse(integrations.executeCalled)
        XCTAssertNil(variationShownSent(featureKey: "feature1", context: newUser, client: client))

        wait(for: [pingExpectation], timeout: 8)

        let messages = logTransport.loggedMessages.map(\.message)
        XCTAssertTrue(messages.contains { $0.contains("API getFlags is blocked because SDK is in disable mode.") })
        XCTAssertTrue(messages.contains { $0.contains("API fetchFlags is blocked because SDK is in disable mode.") })
        XCTAssertTrue(messages.contains { $0.contains("vwo_collectControlPing") })
        XCTAssertFalse(network.eventNames().contains(EventEnum.vwoVariationShown.rawValue))
        XCTAssertEqual(
            network.eventNames().filter { $0 == EventEnum.VWO_COLLECT_CONTROL_PING.rawValue }.count,
            4
        )

        _ = client.createServiceContainer()?.panicManager.applyResponseControl(responseData: "{}", logger: nil)
    }

    // MARK: - Helpers

    private func makeClient(
        settingsFile: SettingsTestJson = .OnlyRolloutSettings,
        accountId: Int = 123456,
        sdkKey: String = "sdk-key",
        integrations: IntegrationCallback? = nil,
        logLevel: LogLevelEnum = .error,
        logTransport: LogTransport? = nil,
        shouldTriggerIntegrationCallbackAlways: Bool = false
    ) -> (WingifyFme, WingifyClient) {
        let settings = FlagTestDataLoader.loadTestData(jsonFileName: settingsFile.jsonFileName)
        XCTAssertNotNil(settings)
        let options = WingifyInitOptions(
            sdkKey: sdkKey,
            accountId: accountId,
            logLevel: logLevel,
            integrations: integrations,
            logTransport: logTransport,
            isUsageStatsDisabled: true,
            shouldTriggerIntegrationCallbackAlways: shouldTriggerIntegrationCallbackAlways
        )
        let builder = WingifyBuilder(options: options)
        _ = builder.setLogger().setSettingsManager()
        let client = WingifyClient(options: options, settingObj: settings, wingifyBuilder: builder)
        client.isSettingsValid = true
        return (WingifyFme(wingifyClient: client), client)
    }

    /// `LogManager` publishes its singleton asynchronously. Wait until this transport is the one in use.
    private func waitUntilLogManagerUses(_ transport: MockLogTransport) {
        let manager = LogManager(config: ["prefix": ""], logLevel: .debug, logTransport: transport)
        let ready = expectation(description: "log manager")
        func poll() {
            if LogManager.instance === manager {
                ready.fulfill()
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01, execute: poll)
            }
        }
        poll()
        wait(for: [ready], timeout: 2)
    }

    private func fetchFlags(
        _ fme: WingifyFme,
        names: [String]?,
        context: WingifyUserContext
    ) -> FlagCollection {
        getFlags(
            fme,
            names: names,
            context: context,
            shouldSendTrackingCalls: false,
            shouldSendUserTrackCalls: true,
            useFetchFlags: true
        )
    }

    private func getFlags(
        _ fme: WingifyFme,
        names: [String]?,
        context: WingifyUserContext,
        shouldSendTrackingCalls: Bool,
        shouldSendUserTrackCalls: Bool,
        useFetchFlags: Bool = false
    ) -> FlagCollection {
        let expectation = expectation(description: useFetchFlags ? "fetchFlags" : "getFlags")
        var collection: FlagCollection?
        if useFetchFlags {
            fme.fetchFlags(flagNames: names, context: context) { result in
                collection = result
                expectation.fulfill()
            }
        } else {
            fme.getFlags(
                flagNames: names,
                context: context,
                shouldSendTrackingCalls: shouldSendTrackingCalls,
                shouldSendUserTrackCalls: shouldSendUserTrackCalls
            ) { result in
                collection = result
                expectation.fulfill()
            }
        }
        wait(for: [expectation], timeout: 5)
        return collection ?? FlagCollection.create(flags: [:], fallbackContext: context)
    }

    private func variationShownSent(
        featureKey: String,
        context: WingifyUserContext,
        client: WingifyClient
    ) -> Bool? {
        let stored = client.createServiceContainer()?.storage?.getFeatureFromStorage(
            featureKey: featureKey,
            context: context
        )
        if let sent = stored?[Constants.KEY_VARIATION_SHOWN_SENT] as? Bool {
            return sent
        }
        if let number = stored?[Constants.KEY_VARIATION_SHOWN_SENT] as? NSNumber {
            return number.boolValue
        }
        return nil
    }
}

/// Records event names from POST bodies so panic tests can see control pings without a live network.
///
/// `NetworkManager` is process-wide. A `vwo_variationShown` queued by an earlier test on
/// `DispatchQueue.global(qos: .background)` can land here during the heartbeat wait.
/// On the iOS 26.2 runner that background work is late enough to fail the assertion; on
/// iOS 18.5 it has already finished. Only events for this SDK key are recorded.
private final class RecordingNetworkClient: NetworkClientInterface {
    private let lock = NSLock()
    private var names: [String] = []
    private let sdkKey: String
    var onControlPing: (() -> Void)?

    init(sdkKey: String) {
        self.sdkKey = sdkKey
    }

    func GET(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        completion(ResponseModel())
    }

    func POST(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        let name = belongsToThisClient(request) ? Self.eventName(in: request.body) : nil
        lock.lock()
        if let name = name {
            names.append(name)
        }
        lock.unlock()
        if name == EventEnum.VWO_COLLECT_CONTROL_PING.rawValue {
            onControlPing?()
        }
        completion(ResponseModel())
    }

    private func belongsToThisClient(_ request: RequestModel) -> Bool {
        let eventSdkKey = request.query?["env"] ?? request.sdkKey
        return eventSdkKey == sdkKey
    }

    func eventNames() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return names
    }

    func reset() {
        lock.lock()
        names.removeAll()
        lock.unlock()
    }

    private static func eventName(in body: [String: Any]?) -> String? {
        guard let data = body?["d"] as? [String: Any],
              let event = data["event"] as? [String: Any] else {
            return nil
        }
        return event["name"] as? String
    }
}
