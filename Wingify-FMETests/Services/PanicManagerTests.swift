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
@testable import Wingify_FME

/**
 * Unit tests for panic mode + force refresh control.
 *
 * Covers dual enable/disable prevention, polling ping confirmation, batch discard on panic latch,
 * stale forceRefresh/settings rejection, DaCDN panic from API/debug responses, and init refresh.
 */
final class PanicManagerTests: XCTestCase {

    private var sut: PanicManager!

    override func setUp() {
        super.setUp()
        // Fresh isolated manager per test (not shared via getInstance).
        sut = PanicManager.createIsolatedForTesting()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Builds a minimal `Settings` document from JSON (needed because Settings only has `init(from:)`).
    private func makeSettings(
        lastUpdatedOn: Int64? = nil,
        version: Int? = nil,
        sdkMetaInfo: [String: Any]? = nil
    ) -> Settings {
        var json: [String: Any] = [
            "features": [],
            "campaigns": [],
        ]
        if let lastUpdatedOn = lastUpdatedOn {
            json["lastUpdatedOn"] = lastUpdatedOn
        }
        if let version = version {
            json["version"] = version
        }
        if let sdkMetaInfo = sdkMetaInfo {
            json["sdkMetaInfo"] = sdkMetaInfo
        }
        let data = try! JSONSerialization.data(withJSONObject: json, options: [])
        return try! JSONDecoder().decode(Settings.self, from: data)
    }

    /// Serializes a DaCDN-style response body for `applyResponseControl`.
    private func dacdnJSON(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [])
        return String(data: data, encoding: .utf8)!
    }

    // MARK: - No dual enable/disable after ping clear + post-ping settings

    /**
     * Scenario: Panic was cleared by collector ping, then force-refresh fetches settings
     * that still declare `sdkMetaInfo.panic`.
     *
     * Expected: `POST_PING_FETCH` must NOT re-latch panic from settings (ping already decided).
     * This prevents SDK Enabled + SDK Disabled logs printing at the same time.
     */
    func testBug1_postPingFetchDoesNotReLatchPanicFromSettings() {
        // 1) Latch panic ON from init/APPLY settings.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["panic": 1_705_924_217]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())

        // 2) Collector ping clears panic (DaCDN is source of truth).
        let clearResult = sut.applyResponseControl(responseData: "{}", logger: nil)
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertTrue(clearResult.shouldTriggerForceRefresh)
        XCTAssertTrue(clearResult.isRefreshFromPanicClear)

        // 3) Post-ping settings fetch still has panic in sdkMetaInfo — must stay OFF.
        let fetched = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["panic": 1_705_929_999]),
            mode: .postPingFetch,
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertFalse(fetched.shouldTriggerForceRefresh)
        XCTAssertFalse(fetched.needsCollectPingConfirmation)
    }

    /**
     * Scenario: Force refresh finishes while panic is still latched ON
     * (e.g. ping/settings race left disable mode active).
     *
     * Expected: `finishRefresh(isRefreshFromPanicClear:)` must not claim the SDK is re-enabled
     * when panic is still on; the refresh mutex must still be released.
     */
    func testBug1_finishRefreshDoesNotClaimReenabledWhenPanicStillOn() {
        // Panic still ON when a panic-clear refresh finishes.
        _ = sut.applyResponseControl(
            responseData: dacdnJSON(["panicMode": 9]),
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())

        XCTAssertTrue(sut.tryStartRefresh())
        // finishRefresh must leave panic on and release the mutex.
        sut.finishRefresh(isRefreshFromPanicClear: true, logger: nil)
        XCTAssertTrue(sut.isPanicActive())
        XCTAssertTrue(sut.tryStartRefresh(), "refresh mutex should be released even when panic stayed on")
        sut.finishRefresh(logger: nil)
    }

    // MARK: - Polling confirms via ping (never latches from settings)

    /**
     * Case 1: Settings poll says Panic ON, current latch is OFF.
     *
     * Expected: Do NOT turn panic on from settings; request `vwo_collectControlPing` instead.
     * Panic stays OFF until DaCDN ping confirms.
     */
    func testBug2_pollingPanicOnWhileOff_requestsPingDoesNotLatch() {
        // Start with panic OFF.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: [:]),
            mode: .apply,
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive())

        // Poll returns panic ON — confirm via ping only.
        let polled = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["panic": 1_776_169_618]),
            mode: .polling,
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive(), "polling must not latch panic from settings")
        XCTAssertTrue(polled.needsCollectPingConfirmation)
        XCTAssertFalse(polled.shouldTriggerForceRefresh)
    }

    /**
     * Case 2: Settings poll says Panic OFF, current latch is ON.
     *
     * Expected: Keep latch ON (do not clear from settings alone); request collector ping
     * so DaCDN can confirm whether panic really cleared.
     */
    func testBug2_pollingPanicOffWhileOn_requestsPingKeepsLatch() {
        // Start with panic ON.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["panic": 1, "refresh": 1]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())

        // Poll returns panic OFF — keep ON until ping confirms.
        let polled = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: [:]),
            mode: .polling,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive(), "keep latch until DaCDN ping confirms")
        XCTAssertTrue(polled.needsCollectPingConfirmation)
        XCTAssertFalse(polled.shouldTriggerForceRefresh)
    }

    /**
     * Case 3: Settings poll says Panic OFF, current latch is OFF.
     *
     * Expected: No state change and no collector ping (nothing to confirm).
     */
    func testBug2_pollingOffOff_doesNotRequestPing() {
        // Both settings and latch are OFF.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: [:]),
            mode: .apply,
            logger: nil
        )
        let polled = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: [:]),
            mode: .polling,
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertFalse(polled.needsCollectPingConfirmation)
    }

    /**
     * Case 4: Settings poll says Panic ON (newer token), latch already ON.
     *
     * Expected: Latch stays ON (settings never change it on polling); still request
     * collector ping to confirm/update via DaCDN.
     */
    func testBug2_pollingOnOn_withNewerPanicToken_requestsPing() {
        // Latch already ON with older panic token.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["panic": 1000]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())

        // Poll returns a newer panic token — ping to confirm, do not re-apply from settings.
        let polled = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["panic": 2000]),
            mode: .polling,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive(), "settings still do not change latch on polling")
        XCTAssertTrue(polled.needsCollectPingConfirmation)
    }

    /**
     * Edge: Poll returns an older (stale) panic timestamp than last seen.
     *
     * Expected: Ignore it — no ping and no latch change.
     */
    func testBug2_pollingStalePanicToken_doesNotPingOrChangeLatch() {
        // Last seen panic token is 2000.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["panic": 2000, "refresh": 2000]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())

        // Stale panic 1000 must be rejected.
        let polled = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["panic": 1000, "refresh": 2000]),
            mode: .polling,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())
        XCTAssertFalse(polled.needsCollectPingConfirmation)
        XCTAssertFalse(polled.shouldTriggerForceRefresh)
    }

    /**
     * Edge: Poll returns a newer `sdkMetaInfo.refresh` only.
     *
     * Expected: Polling must ignore force-refresh (no ping, no extra settings fetch).
     * Force-refresh is handled on APPLY / DaCDN paths, not polling.
     */
    func testBug2_pollingIgnoresForceRefresh() {
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["refresh": 1000]),
            mode: .apply,
            logger: nil
        )
        let polled = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["refresh": 2000]),
            mode: .polling,
            logger: nil
        )
        XCTAssertFalse(polled.shouldTriggerForceRefresh)
        XCTAssertFalse(polled.needsCollectPingConfirmation)
    }

    /**
     * End-to-end confirm ON: Poll signals panic → collector ping returns `panicMode`.
     *
     * Expected: After ping, panic latches ON (DaCDN is source of truth).
     */
    func testBug2_pingConfirmsOn_latchesPanic() {
        // Poll signals panic ON but does not latch yet.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: [:]),
            mode: .apply,
            logger: nil
        )
        let polled = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["panic": 1776669404]),
            mode: .polling,
            logger: nil
        )
        XCTAssertTrue(polled.needsCollectPingConfirmation)
        XCTAssertFalse(sut.isPanicActive())

        // Collector ping confirms ON.
        let ping = sut.applyResponseControl(
            responseData: dacdnJSON(["panicMode": 1776669404]),
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())
        XCTAssertTrue(ping.isPanicActive)
    }

    /**
     * End-to-end confirm OFF: Poll signals panic OFF while latched → ping clears.
     *
     * Expected: After empty/clear ping body, panic turns OFF and a panic-clear refresh is requested.
     */
    func testBug2_pingConfirmsOff_clearsPanic() {
        // Latch ON, then poll says OFF → need ping.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["panic": 1000]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())

        let polled = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: [:]),
            mode: .polling,
            logger: nil
        )
        XCTAssertTrue(polled.needsCollectPingConfirmation)

        // Collector ping confirms OFF.
        let ping = sut.applyResponseControl(responseData: "{}", logger: nil)
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertTrue(ping.isRefreshFromPanicClear)
    }

    // MARK: - Discard queue hook on panic latch

    /**
     * Scenario: Panic latches off→on via DaCDN, then panic timestamp is bumped again.
     *
     * Expected: `onPanicActivated` fires once on the first off→on transition only
     * (so batch queue can be discarded immediately). Later timestamp updates must not re-fire.
     */
    func testBug3_onPanicActivatedFiresOnceOnOffToOnViaDaCDN() {
        let expectation = expectation(description: "onPanicActivated")
        expectation.expectedFulfillmentCount = 1
        sut.setOnPanicActivated {
            expectation.fulfill()
        }

        // First payload: off → on (hook fires). Second: already on (hook must not fire again).
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 1000]), logger: nil)
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 2000]), logger: nil)

        wait(for: [expectation], timeout: 1.0)
        XCTAssertTrue(sut.isPanicActive())
    }

    /**
     * Scenario: Panic ON → cleared → ON again.
     *
     * Expected: `onPanicActivated` fires on each off→on transition (twice total),
     * so queued events are discarded every time panic re-enables.
     */
    func testBug3_onPanicActivatedFiresAgainAfterClearAndReEnable() {
        let expectation = expectation(description: "onPanicActivated twice")
        expectation.expectedFulfillmentCount = 2
        sut.setOnPanicActivated {
            expectation.fulfill()
        }

        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 1000]), logger: nil)
        _ = sut.applyResponseControl(responseData: "{}", logger: nil)
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 2000]), logger: nil)

        wait(for: [expectation], timeout: 1.0)
    }

    /**
     * Scenario: Panic latches from init/APPLY settings (`sdkMetaInfo.panic`).
     *
     * Expected: `onPanicActivated` still fires so batch events queued before panic are discarded.
     */
    func testBug3_onPanicActivatedFiresWhenApplyLatchesFromSettings() {
        let expectation = expectation(description: "onPanicActivated from APPLY")
        sut.setOnPanicActivated {
            expectation.fulfill()
        }

        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["panic": 1_705_924_217]),
            mode: .apply,
            logger: nil
        )
        wait(for: [expectation], timeout: 1.0)
        XCTAssertTrue(sut.isPanicActive())
    }

    /**
     * Scenario: After panic was cleared, DaCDN sends an older (stale) panicMode token.
     *
     * Expected: Panic stays OFF and `onPanicActivated` does not fire again.
     */
    func testBug3_staleDaCDNPanicWhileOffDoesNotFireHook() {
        var fireCount = 0
        sut.setOnPanicActivated {
            fireCount += 1
        }

        // Enable then clear — hook fires once.
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 2000]), logger: nil)
        _ = sut.applyResponseControl(responseData: "{}", logger: nil)

        // Allow async notify to flush.
        let firstWave = expectation(description: "first wave")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { firstWave.fulfill() }
        wait(for: [firstWave], timeout: 1.0)
        XCTAssertEqual(fireCount, 1)

        // Stale panicMode 1000 while already OFF — must not re-latch or re-fire hook.
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 1000]), logger: nil)
        let secondWave = expectation(description: "second wave")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { secondWave.fulfill() }
        wait(for: [secondWave], timeout: 1.0)

        XCTAssertFalse(sut.isPanicActive())
        XCTAssertEqual(fireCount, 1)
    }

    // MARK: - Older forceRefresh must not refresh

    /**
     * Scenario: Settings later return an older `sdkMetaInfo.refresh` than last seen.
     *
     * Expected: Do not trigger force refresh for older/equal tokens.
     */
    func testBug4_settingsOlderRefreshTokenIgnored() {
        // First newer refresh token triggers force refresh.
        let first = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["refresh": 1_776_169_999]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(first.shouldTriggerForceRefresh)

        // Older refresh token must be ignored.
        let next = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["refresh": 1_776_162_641]),
            mode: .apply,
            logger: nil
        )
        XCTAssertFalse(next.shouldTriggerForceRefresh)
    }

    /**
     * Scenario: DaCDN response later returns an older `forceRefresh` than last seen.
     *
     * Expected: Do not trigger force refresh for older tokens.
     */
    func testBug4_dacdnOlderForceRefreshTokenIgnored() {
        let first = sut.applyResponseControl(
            responseData: dacdnJSON(["forceRefresh": 1_776_668_404]),
            logger: nil
        )
        XCTAssertTrue(first.shouldTriggerForceRefresh)

        let next = sut.applyResponseControl(
            responseData: dacdnJSON(["forceRefresh": 1_776_660_001]),
            logger: nil
        )
        XCTAssertFalse(next.shouldTriggerForceRefresh)
    }

    /**
     * Scenario: Same `forceRefresh` token is received twice.
     *
     * Expected: First time triggers refresh; duplicate token must not re-trigger.
     */
    func testBug4_sameForceRefreshTokenDoesNotRetrigger() {
        let body = dacdnJSON([
            "forceRefresh": 1_776_668_404,
            "panicMode": 1_776_669_404,
        ])
        XCTAssertTrue(sut.applyResponseControl(responseData: body, logger: nil).shouldTriggerForceRefresh)
        XCTAssertFalse(sut.applyResponseControl(responseData: body, logger: nil).shouldTriggerForceRefresh)
    }

    // MARK: - Reject older settings after force refresh

    /**
     * Scenario: After accepting settings with timestamp 2000, older/equal snapshots arrive.
     *
     * Expected: `shouldApplySettingsSnapshot` rejects older and equal; accepts only newer.
     */
    func testBug5_shouldApplyRejectsOlderAndEqualSnapshots() {
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2000),
            mode: .apply,
            logger: nil
        )

        XCTAssertFalse(sut.shouldApplySettingsSnapshot(settings: makeSettings(lastUpdatedOn: 1500)))
        XCTAssertFalse(sut.shouldApplySettingsSnapshot(settings: makeSettings(lastUpdatedOn: 2000)))
        XCTAssertTrue(sut.shouldApplySettingsSnapshot(settings: makeSettings(lastUpdatedOn: 3000)))
    }

    /**
     * Scenario: Stale polling snapshot also carries panic/refresh control keys.
     *
     * Expected: Reject the whole snapshot — do not apply campaigns or control signals from it.
     */
    func testBug5_applySettingsControlRejectsStaleSnapshotWithoutApplyingControl() {
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2000, sdkMetaInfo: ["refresh": 2000]),
            mode: .apply,
            logger: nil
        )

        // Older snapshot with scary control keys must still be ignored.
        let stale = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1500, sdkMetaInfo: ["panic": 9999, "refresh": 9999]),
            mode: .polling,
            logger: nil
        )
        XCTAssertFalse(stale.isNewSettingsSnapshot)
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertFalse(stale.needsCollectPingConfirmation)
        XCTAssertFalse(stale.shouldTriggerForceRefresh)
    }

    /**
     * Scenario: Settings use `version` when `lastUpdatedOn` is missing.
     *
     * Expected: Stale/newer comparison still works using `version` as snapshot identity.
     */
    func testBug5_usesVersionWhenLastUpdatedOnMissing() {
        _ = sut.applySettingsControl(
            settings: makeSettings(version: 1_705_924_217),
            mode: .apply,
            logger: nil
        )
        XCTAssertFalse(sut.shouldApplySettingsSnapshot(settings: makeSettings(version: 1_705_924_000)))
        XCTAssertTrue(sut.shouldApplySettingsSnapshot(settings: makeSettings(version: 1_705_925_000)))
    }

    /**
     * Scenario: Force refresh fetched newer settings (2000); polling later returns cached older (1500).
     *
     * Expected: Older polling result is rejected so decisions keep using the newer settings.
     */
    func testBug5_afterForceRefreshPollingOlderCachedSettingsRejected() {
        // Force refresh advances settings timestamp to 2000.
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2000, sdkMetaInfo: ["refresh": 2000]),
            mode: .apply,
            logger: nil
        )

        XCTAssertFalse(
            sut.shouldApplySettingsSnapshot(settings: makeSettings(lastUpdatedOn: 1500)),
            "polling must not apply older cached settings after force refresh"
        )
        XCTAssertTrue(sut.shouldApplySettingsSnapshot(settings: makeSettings(lastUpdatedOn: 3000)))
    }

    // MARK: - DaCDN panicMode from API / debug-shaped responses

    /**
     * Scenario: Init settings had no panic, but the first server call
     * (`vwo_fmeSdkInit` / collect) response includes `panicMode`.
     *
     * Expected: SDK enables panic from the DaCDN response even though init settings had none.
     */
    func testBug6_dacdnPanicModeEnablesPanicWhenInitSettingsHadNone() {
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: [:]),
            mode: .apply,
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive())

        // Simulates vwo_fmeSdkInit / first collect response carrying panicMode.
        let result = sut.applyResponseControl(
            responseData: dacdnJSON([
                "timestamp": "1777026135",
                "panicMode": 1_776_669_404,
            ]),
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())
        XCTAssertTrue(result.isPanicActive)
    }

    /**
     * Scenario: `vwo_sdkDebug` (or any collect-style) response carries `panicMode` enabled.
     *
     * Expected: SDK turns panic ON from that response (and may also trigger force refresh).
     */
    func testBug7_debugOrCollectEchoWithPanicModeEnablesPanic() {
        XCTAssertFalse(sut.isPanicActive())

        // Simulates vwo_sdkDebug / collect response with panic enabled.
        let result = sut.applyResponseControl(
            responseData: dacdnJSON(["panicMode": 1_776_669_404, "forceRefresh": 1_776_668_404]),
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())
        XCTAssertTrue(result.shouldTriggerForceRefresh)
    }

    /**
     * Collect echo `{ d: ... }` without `panicMode` / `forceRefresh`.
     *
     * Expected: Treat as panic OFF (echo clear) and request settings refresh from panic clear.
     */
    func testBug6_7_collectEchoWithoutControlKeysClearsPanic() {
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 111]), logger: nil)
        XCTAssertTrue(sut.isPanicActive())

        let cleared = sut.applyResponseControl(
            responseData: dacdnJSON(["d": ["msgId": "x"]]),
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertTrue(cleared.isRefreshFromPanicClear)
    }

    /**
     * Batch echo `{ ev: ... }` without control keys.
     *
     * Expected: Same as collect echo — clear panic when DaCDN omits control fields.
     */
    func testBug6_7_batchEchoWithoutControlKeysClearsPanic() {
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 1]), logger: nil)
        XCTAssertTrue(sut.isPanicActive())

        let cleared = sut.applyResponseControl(
            responseData: dacdnJSON(["ev": []]),
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertTrue(cleared.isRefreshFromPanicClear)
    }

    /**
     * `panicMode` is present but not a valid timestamp (e.g. empty string).
     *
     * Expected: Treat as panic OFF.
     */
    func testBug6_7_invalidPanicModeClearsPanic() {
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 1]), logger: nil)
        XCTAssertTrue(sut.isPanicActive())

        let cleared = sut.applyResponseControl(
            responseData: dacdnJSON(["panicMode": ""]),
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertTrue(cleared.isRefreshFromPanicClear)
    }

    /**
     * Successful response body is empty.
     *
     * Expected: Empty body is treated like `{}` → panic OFF when previously latched.
     */
    func testBug6_7_emptyResponseClearsPanicWhenLatched() {
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 5]), logger: nil)
        XCTAssertTrue(sut.isPanicActive())

        let cleared = sut.applyResponseControl(responseData: "", logger: nil)
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertTrue(cleared.shouldTriggerForceRefresh)
        XCTAssertTrue(cleared.isRefreshFromPanicClear)
    }

    /**
     * Successful response is a non-JSON string (e.g. `"ok"`).
     *
     * Expected: Non-object payload means no active control → panic OFF when previously latched.
     */
    func testBug6_7_nonJSONResponseClearsPanicWhenLatched() {
        _ = sut.applyResponseControl(responseData: dacdnJSON(["panicMode": 5]), logger: nil)
        XCTAssertTrue(sut.isPanicActive())

        let cleared = sut.applyResponseControl(responseData: "ok", logger: nil)
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertTrue(cleared.isRefreshFromPanicClear)
    }

    // MARK: - forceRefresh on fresh Init APPLY

    /**
     * Scenario: Fresh `init()` settings already include `sdkMetaInfo.refresh`.
     *
     * Expected: APPLY must trigger an extra `updateSettings` / force refresh (not only seed the token).
     */
    func testBug8_initApplyWithRefreshTriggersForceRefresh() {
        let result = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["refresh": 1_776_162_641]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(result.shouldTriggerForceRefresh)
    }

    /**
     * Scenario: Fresh init settings omit `sdkMetaInfo.refresh`.
     *
     * Expected: No force refresh on init.
     */
    func testBug8_initApplyWithoutRefreshDoesNotTriggerForceRefresh() {
        let result = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: [:]),
            mode: .apply,
            logger: nil
        )
        XCTAssertFalse(result.shouldTriggerForceRefresh)
    }

    /**
     * Scenario: A later APPLY snapshot has a newer refresh token than init.
     *
     * Expected: Newer refresh token triggers force refresh again.
     */
    func testBug8_newerRefreshAcrossSnapshotsTriggersAgain() {
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["refresh": 1_776_162_641]),
            mode: .apply,
            logger: nil
        )
        let next = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["refresh": 1_776_169_999]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(next.shouldTriggerForceRefresh)
    }

    // MARK: - APPLY panic clear deferral

    /**
     * APPLY path: Newer settings omit `sdkMetaInfo.panic` while panic is already latched.
     *
     * Expected: Do not clear immediately — request collector ping confirmation and keep latch ON.
     */
    func testApply_defersPanicClearWhenPanicKeyMissingWhileLatched() {
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["panic": 1_776_169_618]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(sut.isPanicActive())

        let next = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: [:]),
            mode: .apply,
            logger: nil
        )
        XCTAssertTrue(next.needsCollectPingConfirmation)
        XCTAssertTrue(sut.isPanicActive())
    }

    /**
     * APPLY path: After panic was cleared, settings return an older panic token.
     *
     * Expected: Stale panic token is ignored — stay OFF, no ping.
     */
    func testApply_ignoresStalePanicToken() {
        _ = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 1, sdkMetaInfo: ["panic": 2000]),
            mode: .apply,
            logger: nil
        )
        _ = sut.applyResponseControl(responseData: "{}", logger: nil)
        XCTAssertFalse(sut.isPanicActive())

        let next = sut.applySettingsControl(
            settings: makeSettings(lastUpdatedOn: 2, sdkMetaInfo: ["panic": 1000]),
            mode: .apply,
            logger: nil
        )
        XCTAssertFalse(sut.isPanicActive())
        XCTAssertFalse(next.needsCollectPingConfirmation)
    }

    /**
     * APPLY path: Same settings snapshot (`lastUpdatedOn`) is applied twice.
     *
     * Expected: Second apply is a duplicate — not a new snapshot; control is not re-processed.
     */
    func testApply_ignoresDuplicateSnapshot() {
        let payload = makeSettings(lastUpdatedOn: 1_777_026_135, sdkMetaInfo: ["panic": 10])
        let first = sut.applySettingsControl(settings: payload, mode: .apply, logger: nil)
        XCTAssertTrue(first.isNewSettingsSnapshot)
        XCTAssertTrue(sut.isPanicActive())

        let second = sut.applySettingsControl(settings: payload, mode: .apply, logger: nil)
        XCTAssertFalse(second.isNewSettingsSnapshot)
        XCTAssertFalse(second.shouldTriggerForceRefresh)
        XCTAssertTrue(sut.isPanicActive())
    }

    // MARK: - Mutex helpers

    /**
     * Force-refresh mutex: only one forced settings fetch may run at a time.
     *
     * Expected: Second `tryStartRefresh` fails until `finishRefresh` releases the lock.
     */
    func testTryStartRefreshAllowsOnlyOneInFlight() {
        XCTAssertTrue(sut.tryStartRefresh())
        XCTAssertFalse(sut.tryStartRefresh())
        sut.finishRefresh(logger: nil)
        XCTAssertTrue(sut.tryStartRefresh())
        sut.finishRefresh(logger: nil)
    }

    /**
     * Collector-ping mutex: only one panic confirmation ping may run at a time.
     *
     * Expected: Second `tryStartPanicClearConfirmation` fails until finish is called.
     */
    func testTryStartPanicClearConfirmationAllowsOnlyOneInFlight() {
        XCTAssertTrue(sut.tryStartPanicClearConfirmation())
        XCTAssertFalse(sut.tryStartPanicClearConfirmation())
        sut.finishPanicClearConfirmation()
        XCTAssertTrue(sut.tryStartPanicClearConfirmation())
        sut.finishPanicClearConfirmation()
    }
}

/// Settings-retry `vwo_sdkDebug` must not leave the device while disable mode is on.
final class DebugEventPanicTests: XCTestCase {

    private let accountId = 880_221
    private let sdkKey = "panic-settings-debug"

    func testSettingsRetryDebugEventIsBlockedWhilePanicIsActive() {
        let options = WingifyInitOptions(sdkKey: sdkKey, accountId: accountId, isUsageStatsDisabled: true)
        let manager = SettingsManager.createInstance(options: options)
        let recorder = DebugEventRecorder()
        let previousConfig = NetworkManager.config
        var testConfig = previousConfig ?? GlobalRequestModel()
        if testConfig.baseUrl?.isEmpty != false {
            testConfig.baseUrl = "https://example.test"
        }
        NetworkManager.config = testConfig
        NetworkManager.replaceClientForTesting(recorder)
        defer {
            NetworkManager.config = previousConfig
            NetworkManager.replaceClientForTesting(NetworkClient())
            _ = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey)
                .applyResponseControl(responseData: "{}", logger: nil)
        }

        let fetched = expectation(description: "settings fetch")
        manager.getSettings(forceFetch: true) { _ in
            fetched.fulfill()
        }
        wait(for: [fetched], timeout: 5)
        XCTAssertEqual(recorder.settingsRequest?.accountId, accountId)
        XCTAssertEqual(recorder.settingsRequest?.sdkKey, sdkKey)

        let panicTs = Int64(Date().timeIntervalSince1970 * 1000)
        let latched = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey).applyResponseControl(
            responseData: "{\"panicMode\":\(panicTs)}",
            logger: nil
        )
        XCTAssertTrue(latched.isPanicActive)
        recorder.resetPosts()

        DebuggerServiceUtil.sendDebugEventToWingify(
            eventProps: ["msg_t": Constants.NETWORK_CALL_SUCCESS_WITH_RETRIES],
            accountId: accountId,
            sdkKey: sdkKey
        )
        XCTAssertFalse(recorder.postedEventNames.contains(EventEnum.VWO_DEBUGGER_EVENT.rawValue))

        waitUntilSettingsManagerIs(manager)
        DebuggerServiceUtil.sendDebugEventToWingify(
            eventProps: ["msg_t": Constants.NETWORK_CALL_SUCCESS_WITH_RETRIES]
        )
        XCTAssertFalse(recorder.postedEventNames.contains(EventEnum.VWO_DEBUGGER_EVENT.rawValue))

        _ = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey)
            .applyResponseControl(responseData: "{}", logger: nil)

        let sent = expectation(description: "debug event after disable mode clears")
        recorder.onPost = { name in
            if name == EventEnum.VWO_DEBUGGER_EVENT.rawValue {
                sent.fulfill()
            }
        }
        DebuggerServiceUtil.sendDebugEventToWingify(
            eventProps: ["msg_t": Constants.NETWORK_CALL_SUCCESS_WITH_RETRIES],
            accountId: accountId,
            sdkKey: sdkKey
        )
        wait(for: [sent], timeout: 5)
    }

    private func waitUntilSettingsManagerIs(_ manager: SettingsManager) {
        let ready = expectation(description: "settings manager")
        func poll() {
            if SettingsManager.instance === manager {
                ready.fulfill()
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01, execute: poll)
            }
        }
        poll()
        wait(for: [ready], timeout: 2)
    }
}

private final class DebugEventRecorder: NetworkClientInterface {
    private let lock = NSLock()
    private var getRequest: RequestModel?
    private var posts: [String] = []
    var onPost: ((String) -> Void)?

    var settingsRequest: RequestModel? {
        lock.lock()
        defer { lock.unlock() }
        return getRequest
    }

    var postedEventNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return posts
    }

    func GET(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        lock.lock()
        getRequest = request
        lock.unlock()
        completion(ResponseModel())
    }

    func POST(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        let name = request.eventName.isEmpty ? (request.query?["en"] ?? "") : request.eventName
        lock.lock()
        posts.append(name)
        lock.unlock()
        onPost?(name)
        completion(ResponseModel())
    }

    func resetPosts() {
        lock.lock()
        posts.removeAll()
        lock.unlock()
    }
}

/// The disable-mode init log is only for a start that would have sent `vwo_fmeSdkInit`.
final class SdkInitEventPanicLogTests: XCTestCase {

    func testDisableModeLogsInitSkipOnlyWhenTheEventWouldBeSent() {
        let accountId = 880_321
        let sdkKey = "panic-init-log"
        let logTransport = MockLogTransport()
        let options = WingifyInitOptions(
            sdkKey: sdkKey,
            accountId: accountId,
            logLevel: .info,
            logTransport: logTransport,
            isUsageStatsDisabled: true
        )
        let builder = WingifyBuilder(options: options)
        _ = builder.setLogger().setSettingsManager()
        let logManager = LogManager(config: ["prefix": ""], logLevel: .info, logTransport: logTransport)
        let logReady = expectation(description: "log manager")
        func pollLogManager() {
            if LogManager.instance === logManager {
                logReady.fulfill()
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01, execute: pollLogManager)
            }
        }
        pollLogManager()
        wait(for: [logReady], timeout: 2)

        let recorder = DebugEventRecorder()
        let previousConfig = NetworkManager.config
        var testConfig = previousConfig ?? GlobalRequestModel()
        if testConfig.baseUrl?.isEmpty != false {
            testConfig.baseUrl = "https://example.test"
        }
        NetworkManager.config = testConfig
        NetworkManager.replaceClientForTesting(recorder)
        defer {
            NetworkManager.config = previousConfig
            NetworkManager.replaceClientForTesting(NetworkClient())
            _ = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey)
                .applyResponseControl(responseData: "{}", logger: nil)
        }

        let loaded = FlagTestDataLoader.loadTestData(jsonFileName: SettingsTestJson.OnlyRolloutSettings.jsonFileName)
        let settings = try? XCTUnwrap(loaded)
        XCTAssertNotNil(settings)
        guard let settings = settings else { return }

        let repeatStart = makeClient(
            settings: settings,
            wasInitializedEarlier: true,
            options: options,
            builder: builder
        )
        let firstStart = makeClient(
            settings: settings,
            wasInitializedEarlier: false,
            options: options,
            builder: builder
        )

        let panicTs = Int64(Date().timeIntervalSince1970 * 1000)
        let latched = repeatStart.createServiceContainer()?.panicManager.applyResponseControl(
            responseData: "{\"panicMode\":\(panicTs)}",
            logger: nil
        )
        XCTAssertEqual(latched?.isPanicActive, true)

        logTransport.reset()
        recorder.resetPosts()
        WingifyFme(wingifyClient: repeatStart).sendSdkInitEvent(sdkInitTime: 1)
        XCTAssertFalse(loggedInitSkip(logTransport))
        XCTAssertFalse(recorder.postedEventNames.contains(EventEnum.VWO_INIT_CALLED.rawValue))

        logTransport.reset()
        recorder.resetPosts()
        WingifyFme(wingifyClient: firstStart).sendSdkInitEvent(sdkInitTime: 1)
        XCTAssertTrue(loggedInitSkip(logTransport))
        XCTAssertFalse(recorder.postedEventNames.contains(EventEnum.VWO_INIT_CALLED.rawValue))
    }

    private func makeClient(
        settings: Settings,
        wasInitializedEarlier: Bool,
        options: WingifyInitOptions,
        builder: WingifyBuilder
    ) -> WingifyClient {
        let client = WingifyClient(options: options, settingObj: settings, wingifyBuilder: builder)
        client.isSettingsValid = true
        if var processed = client.processedSettings {
            var meta = processed.sdkMetaInfo ?? SdkMetaInfo()
            meta.wasInitializedEarlier = wasInitializedEarlier
            processed.sdkMetaInfo = meta
            client.processedSettings = processed
        }
        return client
    }

    private func loggedInitSkip(_ transport: MockLogTransport) -> Bool {
        transport.loggedMessages.contains {
            $0.message.contains("SDK init event vwo_fmeSdkInit was not sent because SDK is in disable mode.")
        }
    }
}

/// A force-refresh response older than the accepted snapshot must not replace stored settings.
final class StaleSettingsStorageTests: XCTestCase {

    func testStaleForceRefreshDoesNotReplaceStoredSettings() throws {
        let accountId = 880_421
        let sdkKey = "stale-settings-storage"
        let options = WingifyInitOptions(sdkKey: sdkKey, accountId: accountId, isUsageStatsDisabled: true)
        let manager = SettingsManager.createInstance(options: options)
        let loaded = try XCTUnwrap(
            FlagTestDataLoader.loadTestData(jsonFileName: SettingsTestJson.OnlyRolloutSettings.jsonFileName)
        )

        var current = loaded
        current.lastUpdatedOn = 1_798_100_000
        manager.saveSettingInUserDefaults(settingObj: current)
        _ = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey).applySettingsControl(
            settings: current,
            mode: .apply,
            logger: nil
        )

        let client = SettingsResponseClient()
        var older = current
        older.lastUpdatedOn = 1_797_270_000
        client.payload = try JSONEncoder().encode(older)

        let previousConfig = NetworkManager.config
        var testConfig = previousConfig ?? GlobalRequestModel()
        if testConfig.baseUrl?.isEmpty != false {
            testConfig.baseUrl = "https://example.test"
        }
        NetworkManager.config = testConfig
        NetworkManager.replaceClientForTesting(client)
        defer {
            NetworkManager.config = previousConfig
            NetworkManager.replaceClientForTesting(NetworkClient())
        }

        let staleFetch = expectation(description: "stale settings fetch")
        var fetchedTimestamp: Int64?
        manager.getSettings(forceFetch: true) { settings in
            fetchedTimestamp = settings?.lastUpdatedOn
            staleFetch.fulfill()
        }
        wait(for: [staleFetch], timeout: 5)

        XCTAssertEqual(fetchedTimestamp, 1_797_270_000)
        XCTAssertEqual(manager.getSettingFromUserDefaults()?.lastUpdatedOn, 1_798_100_000)

        var newer = current
        newer.lastUpdatedOn = 1_798_200_000
        client.payload = try JSONEncoder().encode(newer)
        let newerFetch = expectation(description: "newer settings fetch")
        manager.getSettings(forceFetch: true) { _ in
            newerFetch.fulfill()
        }
        wait(for: [newerFetch], timeout: 5)

        XCTAssertEqual(manager.getSettingFromUserDefaults()?.lastUpdatedOn, 1_798_200_000)
    }
}

/// Invalid settings fail init and send `vwo_sdkDebug` before a client exists.
/// `panicMode` on that reply must latch disable mode, and `forceRefresh` must fetch settings.
final class InvalidSettingsControlResponseTests: XCTestCase {

    func testDebugReplyLatchesPanicAndRunsForceRefresh() {
        let accountId = 880_521
        let sdkKey = "invalid-settings-control"
        let panicTimestamp = 1_797_308_201
        let refreshTimestamp = 1_798_100_000
        let logTransport = MockLogTransport()
        let options = WingifyInitOptions(
            sdkKey: sdkKey,
            accountId: accountId,
            logLevel: .info,
            logTransport: logTransport,
            isUsageStatsDisabled: true
        )
        let builder = WingifyBuilder(options: options)
        _ = builder.setLogger().setSettingsManager().registerForceRefreshHandler()

        let logManager = LogManager(config: ["prefix": ""], logLevel: .info, logTransport: logTransport)
        LogManager.instance = logManager
        let logReady = expectation(description: "log manager")
        func pollLogManager() {
            if LogManager.instance === logManager {
                logReady.fulfill()
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01, execute: pollLogManager)
            }
        }
        pollLogManager()
        wait(for: [logReady], timeout: 2)

        let client = InvalidSettingsControlClient(
            controlBody: "{\"panicMode\":\(panicTimestamp),\"forceRefresh\":\(refreshTimestamp)}"
        )
        let previousConfig = NetworkManager.config
        var testConfig = previousConfig ?? GlobalRequestModel()
        if testConfig.baseUrl?.isEmpty != false {
            testConfig.baseUrl = "https://example.test"
        }
        NetworkManager.config = testConfig
        NetworkManager.replaceClientForTesting(client)
        defer {
            let panicManager = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey)
            panicManager.setForceRefreshHandler { isRefreshFromPanicClear in
                panicManager.finishRefresh(isRefreshFromPanicClear: isRefreshFromPanicClear, logger: nil)
            }
            _ = panicManager.applyResponseControl(responseData: "{}", logger: nil)
            NetworkManager.config = previousConfig
            NetworkManager.replaceClientForTesting(NetworkClient())
        }

        let refreshed = expectation(description: "force refresh fetch")
        client.onForceRefreshFetch = {
            refreshed.fulfill()
        }

        let fetched = expectation(description: "invalid settings fetch")
        builder.getSettings(forceFetch: true) { settings in
            XCTAssertNil(settings)
            fetched.fulfill()
        }
        wait(for: [fetched, refreshed], timeout: 8)

        let panicManager = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey)
        XCTAssertTrue(panicManager.isPanicActive())
        XCTAssertTrue(logTransport.loggedMessages.contains {
            $0.message.contains("SDK is in disable mode (disable timestamp: \(panicTimestamp))")
        })
        XCTAssertTrue(logTransport.loggedMessages.contains {
            $0.message.contains("Force settings refresh triggered by dacdn_response (refresh timestamp: \(refreshTimestamp))")
        })
        XCTAssertEqual(client.requestedPaths.first, Constants.SETTINGS_ENDPOINT)
        XCTAssertTrue(client.requestedPaths.contains(Constants.SETTINGS_PULL_ENDPOINT))
    }

    func testForcedPullUsesV2PullAndPollingFetchKeepsV2Settings() {
        let accountId = 880_621
        let sdkKey = "settings-pull-endpoint"
        let options = WingifyInitOptions(sdkKey: sdkKey, accountId: accountId, isUsageStatsDisabled: true)
        let manager = SettingsManager.createInstance(options: options)
        let client = PathRecordingSettingsClient()
        let previousConfig = NetworkManager.config
        var testConfig = previousConfig ?? GlobalRequestModel()
        if testConfig.baseUrl?.isEmpty != false {
            testConfig.baseUrl = "https://example.test"
        }
        NetworkManager.config = testConfig
        NetworkManager.replaceClientForTesting(client)
        defer {
            NetworkManager.config = previousConfig
            NetworkManager.replaceClientForTesting(NetworkClient())
        }

        let pull = expectation(description: "v2-pull fetch")
        manager.getSettings(forceFetch: true, endpoint: Constants.SETTINGS_PULL_ENDPOINT) { _ in
            pull.fulfill()
        }
        wait(for: [pull], timeout: 5)

        let poll = expectation(description: "v2-settings fetch")
        manager.getSettings(forceFetch: true) { _ in
            poll.fulfill()
        }
        wait(for: [poll], timeout: 5)

        XCTAssertEqual(client.requestedPaths, [Constants.SETTINGS_PULL_ENDPOINT, Constants.SETTINGS_ENDPOINT])
    }
}

private final class SettingsResponseClient: NetworkClientInterface {
    var payload = Data()

    func GET(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        var response = ResponseModel()
        response.statusCode = 200
        response.data2 = payload
        completion(response)
    }

    func POST(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        completion(ResponseModel())
    }
}

private final class InvalidSettingsControlClient: NetworkClientInterface {
    private let lock = NSLock()
    private var getCount = 0
    private var paths: [String] = []
    private let controlBody: String
    var onForceRefreshFetch: (() -> Void)?

    var requestedPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }

    init(controlBody: String) {
        self.controlBody = controlBody
    }

    func GET(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        lock.lock()
        getCount += 1
        paths.append(request.path ?? "")
        let count = getCount
        let notify = onForceRefreshFetch
        lock.unlock()
        var response = ResponseModel()
        response.statusCode = 200
        response.data2 = #"{"version":1}"#.data(using: .utf8)
        if count >= 2 {
            notify?()
        }
        completion(response)
    }

    func POST(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        var response = ResponseModel()
        response.statusCode = 200
        response.data = controlBody
        completion(response)
    }
}

private final class PathRecordingSettingsClient: NetworkClientInterface {
    private let lock = NSLock()
    private var paths: [String] = []

    var requestedPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }

    func GET(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        lock.lock()
        paths.append(request.path ?? "")
        lock.unlock()
        completion(ResponseModel())
    }

    func POST(request: RequestModel, completion: @escaping (ResponseModel) -> Void) {
        completion(ResponseModel())
    }
}
