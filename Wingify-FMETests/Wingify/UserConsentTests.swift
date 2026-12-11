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

final class UserConsentTests: XCTestCase {

    private var storageService: StorageService!
    private var logTransport: MockLogTransport!

    override func setUp() {
        super.setUp()
        storageService = StorageService()
        storageService.emptyLocalStorageSuite()
        logTransport = MockLogTransport()
        // LogManager keeps the first transport for the process. Replace it so this test sees its own logs.
        _ = LogManager(config: ["prefix": ""], logLevel: .debug, logTransport: logTransport)
        _ = LogManager.instance
    }

    override func tearDown() {
        storageService.emptyLocalStorageSuite()
        storageService = nil
        logTransport = nil
        super.tearDown()
    }

    private func makeClient() -> WingifyClient {
        let settings = FlagTestDataLoader.loadTestData(jsonFileName: SettingsTestJson.RolloutAndTestingSettings.jsonFileName)
        let options = WingifyInitOptions(
            sdkKey: "sdk-key",
            accountId: 123456,
            logLevel: .debug,
            logTransport: logTransport
        )
        let builder = WingifyBuilder(options: options)
        _ = builder.setLogger().setSettingsManager()
        return WingifyClient(options: options, settingObj: settings, wingifyBuilder: builder)
    }

    func testHasConsentedDefaultsToTrue() {
        let context = WingifyUserContext(id: "user-1", customVariables: [:])
        XCTAssertTrue(context.hasConsented)
    }

    func testGetFlagReturnsDisabledWhenConsentDenied() {
        let client = makeClient()
        let context = WingifyUserContext(id: "user-1", customVariables: [:], hasConsented: false)
        let expectation = XCTestExpectation(description: "getFlag with consent denied")

        client.getFlag(featureKey: "feature1", context: context) { flag in
            XCTAssertFalse(flag.isEnabled())
            XCTAssertTrue(flag.getVariables().isEmpty)
            XCTAssertEqual(flag.getVariable(key: "string", defaultValue: "fallback") as? String, "fallback")
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 2.0)
    }

    func testGetFlagEvaluatesWhenConsentGranted() {
        let client = makeClient()
        let context = WingifyUserContext(id: "user-1", customVariables: [:], hasConsented: true)
        let expectation = XCTestExpectation(description: "getFlag with consent granted")

        client.getFlag(featureKey: "feature1", context: context) { flag in
            // With valid settings and consent, evaluation proceeds (enabled or not depends on traffic)
            XCTAssertNotNil(flag)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 2.0)
    }

    func testTrackEventNoOpsWhenConsentDenied() {
        let client = makeClient()
        let context = WingifyUserContext(id: "123", customVariables: [:], hasConsented: false)
        // Should return without throwing or sending events
        client.trackEvent(eventName: "custom1", context: context, eventProperties: ["key": "value"])

        let messages = logTransport.loggedMessages.map { $0.message }
        XCTAssertTrue(messages.contains { $0.contains("Skipping trackEvent") })
        XCTAssertTrue(messages.contains { $0.contains("API called: trackEvent") })
    }

    func testSetAttributeNoOpsWhenConsentDenied() {
        let client = makeClient()
        let context = WingifyUserContext(id: "123", customVariables: [:], hasConsented: false)
        client.setAttribute(attributes: ["plan": "premium"], context: context)

        let messages = logTransport.loggedMessages.map { $0.message }
        XCTAssertTrue(messages.contains { $0.contains("Skipping setAttribute") })
        XCTAssertTrue(messages.contains { $0.contains("API called: setAttribute") })
    }

    func testVWOUserContextForwardsHasConsented() {
        let context = VWOUserContext(id: "user-1", customVariables: [:], hasConsented: false)
        XCTAssertFalse(context.hasConsented)

        // VWO consumers can also update consent after construction
        context.hasConsented = true
        XCTAssertTrue(context.hasConsented)
    }

    func testVWOUserContextDefaultsHasConsentedToTrue() {
        let context = VWOUserContext(id: "user-1", customVariables: [:])
        XCTAssertTrue(context.hasConsented)
    }
}
