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

import Foundation

/**
 * How a settings snapshot was obtained — controls whether panic / refresh may latch from sdkMetaInfo.
 *
 * - ``apply``: Init / explicit fetch — latch panic and force-refresh from this snapshot.
 * - ``polling``: Never latch from settings; confirm panic via collector ping when signals change.
 * - ``postPingFetch``: Settings pull after ping / force-refresh — record snapshot id only; do not re-latch.
 */
enum SettingsControlApplyMode {
    case apply
    case polling
    case postPingFetch
}

/**
 * Applies panic-mode (disable mode) and force-refresh control signals from VWO.
 *
 * Signals arrive from two places:
 * - **Settings** — `sdkMetaInfo.panic` and `sdkMetaInfo.refresh` (Unix-style timestamps).
 * - **Collect / batch HTTP responses** — optional `panicMode` and `forceRefresh` fields in JSON.
 *
 * **Panic / disable mode**: DaCDN (`panicMode`) is the source of truth for clear/confirm. Polling never
 * latches from settings; it only requests a control ping. APPLY latches immediately on a newer panic token.
 *
 * **Force refresh**: Valid newer `refresh` / `forceRefresh` tokens trigger an extra settings fetch.
 * Same or older tokens are ignored. A refresh token present on the first init APPLY also triggers a fetch.
 *
 * Snapshot identity uses `lastUpdatedOn` when present, otherwise `version`. Stale/duplicate snapshots
 * (incoming ≤ last seen) are rejected so polling cannot overwrite a newer force-refresh fetch.
 *
 * One `PanicManager` exists per `(accountId, sdkKey)`. State updates are serialized on an internal queue.
 */
final class PanicManager {
    /// Outcome after applying control fields from settings or HTTP responses.
    struct ControlResult {
        /// Whether this snapshot advanced `lastSettingsTimestamp` (new / accepted).
        let isNewSettingsSnapshot: Bool
        /// Whether panic / disable mode is considered active after applying the signal.
        let isPanicActive: Bool
        /// Whether the caller should trigger a forced settings fetch (non-stale refresh timestamp).
        let shouldTriggerForceRefresh: Bool
        /// Whether the forced refresh was caused by disable mode clearing.
        let isRefreshFromPanicClear: Bool
        /// Caller should confirm panic on/off via `vwo_collectControlPing` (DaCDN is source of truth).
        let needsCollectPingConfirmation: Bool

        init(
            isNewSettingsSnapshot: Bool = false,
            isPanicActive: Bool,
            shouldTriggerForceRefresh: Bool,
            isRefreshFromPanicClear: Bool = false,
            needsCollectPingConfirmation: Bool = false
        ) {
            self.isNewSettingsSnapshot = isNewSettingsSnapshot
            self.isPanicActive = isPanicActive
            self.shouldTriggerForceRefresh = shouldTriggerForceRefresh
            self.isRefreshFromPanicClear = isRefreshFromPanicClear
            self.needsCollectPingConfirmation = needsCollectPingConfirmation
        }
    }

    private struct ResolvedSettingsControlTimestamps {
        let hasPanicTimestampDeclared: Bool
        let panicTimestampRaw: Any?
        let hasRefreshTimestampDeclared: Bool
        let refreshTimestampRaw: Any?
    }

    private static var instances: [String: PanicManager] = [:]
    private static let instancesQueue = DispatchQueue(label: "com.wingify.fme.panic.instances", attributes: .concurrent)

    /// Returns the shared panic manager for the given account/SDK pair (multi-instance isolation).
    static func getInstance(accountId: Int, sdkKey: String) -> PanicManager {
        let key = "\(accountId)_\(sdkKey)"
        if let existing = instancesQueue.sync(execute: { instances[key] }) {
            return existing
        }
        return instancesQueue.sync(flags: .barrier) {
            if let existing = instances[key] {
                return existing
            }
            let created = PanicManager()
            instances[key] = created
            return created
        }
    }

    /// Creates an isolated instance that is not registered in the shared map (unit tests).
    static func createIsolatedForTesting() -> PanicManager {
        return PanicManager()
    }

    private let stateQueue = DispatchQueue(label: "com.wingify.fme.panic.state")

    private var panicActive = false
    private var lastPanicTimestamp: String?
    private var lastForceRefreshTimestamp: String?
    private var lastSettingsTimestamp: String?
    private var refreshInProgress = false
    private var panicClearConfirmationInProgress = false
    private var forceRefreshHandler: ((Bool) -> Void)?
    private var onPanicActivated: (() -> Void)?

    private init() {}

    /// Registers the callback invoked when a forced settings fetch should run.
    /// - Parameter handler: Receives `true` when the refresh was triggered by disable mode clearing.
    func setForceRefreshHandler(_ handler: @escaping (Bool) -> Void) {
        stateQueue.sync {
            forceRefreshHandler = handler
        }
    }

    /// Registers a handler invoked once whenever panic mode transitions from off to on.
    /// Use this to discard queued batch events so they are not flushed after disable mode starts.
    func setOnPanicActivated(_ handler: (() -> Void)?) {
        stateQueue.sync {
            onPanicActivated = handler
        }
    }

    /**
     * Reads panic and force-refresh signals from a settings snapshot and updates local control state.
     *
     * Behavior depends on ``SettingsControlApplyMode``:
     * - ``SettingsControlApplyMode/apply``: applies panic and refresh from `sdkMetaInfo` (ignores stale tokens).
     * - ``SettingsControlApplyMode/polling``: never changes the panic latch; may request a collector ping when panic signals differ.
     * - ``SettingsControlApplyMode/postPingFetch``: records the snapshot id only; does not re-apply control from `sdkMetaInfo`.
     *
     * - Parameters:
     *   - settings: Settings document containing optional `sdkMetaInfo` and snapshot identity (`lastUpdatedOn` / `version`).
     *   - mode: How this snapshot was obtained.
     *   - logger: Optional logger for control-related messages.
     * - Returns: Current panic latch plus whether a collector ping or forced settings fetch should run.
     */
    func applySettingsControl(
        settings: Settings,
        mode: SettingsControlApplyMode = .apply,
        logger: LoggerService?
    ) -> ControlResult {
        return stateQueue.sync {
            var result = ControlResult(isPanicActive: panicActive, shouldTriggerForceRefresh: false)

            let snapshotIdentity: Any? = settings.lastUpdatedOn ?? settings.version.map { $0 as Any }
            let snapshotTimestamp = normalizeTimestamp(snapshotIdentity)

            guard let snapshotTimestamp = snapshotTimestamp else {
                result = ControlResult(isPanicActive: panicActive, shouldTriggerForceRefresh: false)
                return result
            }

            // Skip snapshots that are older than or equal to the last accepted settings timestamp.
            if isStaleSettingsSnapshot(snapshotTimestamp) {
                logger?.log(
                    level: .info,
                    key: "SETTINGS_SNAPSHOT_STALE",
                    details: [
                        "incoming": snapshotTimestamp,
                        "lastSeen": lastSettingsTimestamp ?? "",
                    ]
                )
                return ControlResult(isPanicActive: panicActive, shouldTriggerForceRefresh: false)
            }

            lastSettingsTimestamp = snapshotTimestamp
            result = ControlResult(
                isNewSettingsSnapshot: true,
                isPanicActive: panicActive,
                shouldTriggerForceRefresh: false
            )

            if mode == .polling {
                evaluatePollingControlSignals(
                    resolved: resolveSettingsControlTimestamps(settings: settings),
                    result: &result
                )
                return ControlResult(
                    isNewSettingsSnapshot: true,
                    isPanicActive: panicActive,
                    shouldTriggerForceRefresh: false,
                    needsCollectPingConfirmation: result.needsCollectPingConfirmation
                )
            }

            if mode == .postPingFetch {
                return ControlResult(
                    isNewSettingsSnapshot: true,
                    isPanicActive: panicActive,
                    shouldTriggerForceRefresh: false
                )
            }

            let resolved = resolveSettingsControlTimestamps(settings: settings)
            applyPanicModeFromSettingsSdkMeta(resolved: resolved, result: &result, logger: logger)
            applyForcedRefreshSignalFromSettingsSdkMeta(resolved: resolved, result: &result, logger: logger)

            return ControlResult(
                isNewSettingsSnapshot: true,
                isPanicActive: panicActive,
                shouldTriggerForceRefresh: result.shouldTriggerForceRefresh,
                isRefreshFromPanicClear: result.isRefreshFromPanicClear,
                needsCollectPingConfirmation: result.needsCollectPingConfirmation
            )
        }
    }

    /**
     * Parses a DaCDN response body for panic and force-refresh control fields.
     *
     * Empty or non-object bodies clear panic when it was active. Bodies that only echo batched
     * events (top-level `d` / `ev`) without explicit control keys also clear panic.
     *
     * - Parameters:
     *   - responseData: Raw UTF-8 response body.
     *   - logger: Optional logger for control-related messages.
     * - Returns: Updated panic latch and whether a forced settings fetch should run.
     */
    func applyResponseControl(responseData: String, logger: LoggerService?) -> ControlResult {
        let trimmed = responseData.trimmingCharacters(in: .whitespacesAndNewlines)
        // Empty body has no control payload; treat like an empty object.
        let dataToParse = trimmed.isEmpty ? "{}" : trimmed

        guard
            let data = dataToParse.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data, options: [])
        else {
            // Non-JSON string (e.g. "1" / "ok"): no control payload → panic OFF.
            return stateQueue.sync {
                clearPanicFromNonObjectPayload(logger: logger)
            }
        }

        guard let dict = json as? [String: Any] else {
            return stateQueue.sync {
                clearPanicFromNonObjectPayload(logger: logger)
            }
        }

        return stateQueue.sync {
            let wasPanicActive = panicActive
            var shouldTriggerRefresh = false
            var isRefreshFromPanicClear = false

            let hasPanicMode = dict.keys.contains("panicMode")
            let hasForceRefresh = dict.keys.contains("forceRefresh")

            // Collect echoes often carry only `d` / `ev`; if DaCDN omitted control keys, turn panic OFF.
            if (dict["d"] != nil || dict["ev"] != nil) && !hasPanicMode && !hasForceRefresh {
                panicActive = false
                if wasPanicActive {
                    shouldTriggerRefresh = true
                    isRefreshFromPanicClear = true
                    logger?.log(level: .info, key: "PANIC_MODE_CLEARED_VIA_RESPONSE", details: nil)
                }
                return ControlResult(
                    isPanicActive: false,
                    shouldTriggerForceRefresh: shouldTriggerRefresh,
                    isRefreshFromPanicClear: isRefreshFromPanicClear
                )
            }

            applyPanicModeFromDaCdnPayload(
                data: dict,
                hasPanicModeProperty: hasPanicMode,
                wasPanicActive: wasPanicActive,
                logger: logger
            )

            if hasForceRefresh {
                applyForcedRefreshSignalFromDaCdnPayload(
                    data: dict,
                    shouldTriggerRefresh: &shouldTriggerRefresh,
                    logger: logger
                )
            }

            if wasPanicActive && !panicActive {
                shouldTriggerRefresh = true
                isRefreshFromPanicClear = true
                logger?.log(level: .info, key: "PANIC_MODE_CLEARED_VIA_RESPONSE", details: nil)
            }

            return ControlResult(
                isPanicActive: panicActive,
                shouldTriggerForceRefresh: shouldTriggerRefresh,
                isRefreshFromPanicClear: isRefreshFromPanicClear
            )
        }
    }

    /// Snapshot of whether panic / disable mode is currently active (thread-safe).
    func isPanicActive() -> Bool {
        return stateQueue.sync { panicActive }
    }

    /**
     * Returns whether an incoming settings snapshot is newer than the last accepted one.
     *
     * Compares `lastUpdatedOn` (or `version` when `lastUpdatedOn` is missing). Call this before
     * adopting campaigns or calling `updateSettings` so older cached settings are not applied
     * after a newer snapshot was already accepted.
     *
     * - Parameter settings: Candidate settings snapshot.
     * - Returns: `true` if the snapshot should be applied; `false` if it is missing a timestamp,
     *   duplicate, or older than the last seen snapshot.
     */
    func shouldApplySettingsSnapshot(settings: Settings) -> Bool {
        return stateQueue.sync {
            let snapshotIdentity: Any? = settings.lastUpdatedOn ?? settings.version.map { $0 as Any }
            guard let snapshotTimestamp = normalizeTimestamp(snapshotIdentity) else {
                return false
            }
            return !isStaleSettingsSnapshot(snapshotTimestamp)
        }
    }

    /**
     * Returns whether a fetched snapshot may replace settings already stored on disk.
     *
     * Older or duplicate timestamps are rejected so a force refresh cannot persist a snapshot
     * that ``updateSettings`` will skip. A snapshot with no timestamp is still persisted.
     */
    func shouldPersistSettingsSnapshot(settings: Settings) -> Bool {
        return stateQueue.sync {
            let snapshotIdentity: Any? = settings.lastUpdatedOn ?? settings.version.map { $0 as Any }
            guard let snapshotTimestamp = normalizeTimestamp(snapshotIdentity) else {
                return true
            }
            return !isStaleSettingsSnapshot(snapshotTimestamp)
        }
    }

    /// Atomically reserves the “refresh in progress” slot so overlapping forced fetches do not run.
    func tryStartRefresh() -> Bool {
        return stateQueue.sync {
            if refreshInProgress {
                return false
            }
            refreshInProgress = true
            return true
        }
    }

    /// Releases the forced-refresh slot after completion.
    /// Logs `SDK_REENABLED` only when panic is still off (ping is source of truth).
    func finishRefresh(isRefreshFromPanicClear: Bool = false, logger: LoggerService? = nil) {
        stateQueue.sync {
            if refreshInProgress {
                if isRefreshFromPanicClear {
                    if !panicActive {
                        logger?.log(level: .info, key: "SDK_REENABLED", details: nil)
                    }
                } else {
                    logger?.log(level: .info, key: "FORCE_REFRESH_COMPLETED", details: nil)
                }
            }
            refreshInProgress = false
        }
    }

    /// Atomically acquires the panic-clear confirmation mutex (control ping in flight).
    func tryStartPanicClearConfirmation() -> Bool {
        return stateQueue.sync {
            if panicClearConfirmationInProgress {
                return false
            }
            panicClearConfirmationInProgress = true
            return true
        }
    }

    /// Releases the panic-clear confirmation mutex after the control ping completes or aborts.
    func finishPanicClearConfirmation() {
        stateQueue.sync {
            panicClearConfirmationInProgress = false
        }
    }

    /// Runs the registered force-refresh handler on a background queue, deduplicating concurrent triggers.
    func triggerForceRefresh(isRefreshFromPanicClear: Bool = false, logger: LoggerService?) {
        guard tryStartRefresh() else {
            logger?.log(level: .debug, key: "FORCE_REFRESH_ALREADY_IN_PROGRESS", details: nil)
            return
        }
        guard let handler = stateQueue.sync(execute: { forceRefreshHandler }) else {
            logger?.log(level: .warn, key: "FORCE_REFRESH_HANDLER_NOT_REGISTERED", details: nil)
            finishRefresh(isRefreshFromPanicClear: isRefreshFromPanicClear, logger: logger)
            return
        }

        DispatchQueue.global(qos: .background).async {
            handler(isRefreshFromPanicClear)
        }
    }

    // MARK: - Private

    private func clearPanicFromNonObjectPayload(logger: LoggerService?) -> ControlResult {
        let wasPanicActive = panicActive
        if wasPanicActive {
            panicActive = false
            logger?.log(level: .info, key: "PANIC_MODE_CLEARED_VIA_RESPONSE", details: nil)
            return ControlResult(
                isPanicActive: false,
                shouldTriggerForceRefresh: true,
                isRefreshFromPanicClear: true
            )
        }
        return ControlResult(isPanicActive: false, shouldTriggerForceRefresh: false)
    }

    private func applyPanicModeFromSettingsSdkMeta(
        resolved: ResolvedSettingsControlTimestamps,
        result: inout ControlResult,
        logger: LoggerService?
    ) {
        let wasPanicActive = panicActive

        if !resolved.hasPanicTimestampDeclared {
            if wasPanicActive {
                result = ControlResult(
                    isNewSettingsSnapshot: result.isNewSettingsSnapshot,
                    isPanicActive: panicActive,
                    shouldTriggerForceRefresh: result.shouldTriggerForceRefresh,
                    isRefreshFromPanicClear: result.isRefreshFromPanicClear,
                    needsCollectPingConfirmation: true
                )
            } else {
                panicActive = false
            }
            return
        }

        if let normalizedPanic = normalizeTimestamp(resolved.panicTimestampRaw) {
            if isStaleControlTimestamp(normalizedPanic, lastSeen: lastPanicTimestamp) {
                return
            }
            panicActive = true
            if wasPanicActive, lastPanicTimestamp != normalizedPanic {
                logger?.log(level: .info, key: "PANIC_MODE_TIMESTAMP_UPDATED", details: ["panicTs": normalizedPanic])
            }
            lastPanicTimestamp = normalizedPanic
            if !wasPanicActive {
                logger?.log(level: .info, key: "PANIC_MODE_ACTIVATED", details: ["panicTs": normalizedPanic])
            }
            notifyPanicActivated(wasPanicActive: wasPanicActive)
        } else if wasPanicActive {
            result = ControlResult(
                isNewSettingsSnapshot: result.isNewSettingsSnapshot,
                isPanicActive: panicActive,
                shouldTriggerForceRefresh: result.shouldTriggerForceRefresh,
                isRefreshFromPanicClear: result.isRefreshFromPanicClear,
                needsCollectPingConfirmation: true
            )
        } else {
            panicActive = false
        }
    }

    /**
     * Applies a force-refresh signal from settings `sdkMetaInfo.refresh`.
     *
     * A valid refresh token that is newer than the last seen value (including the first token
     * on init) sets `shouldTriggerForceRefresh`. Same or older tokens are ignored.
     */
    private func applyForcedRefreshSignalFromSettingsSdkMeta(
        resolved: ResolvedSettingsControlTimestamps,
        result: inout ControlResult,
        logger: LoggerService?
    ) {
        guard resolved.hasRefreshTimestampDeclared else { return }
        guard let normalizedRefresh = normalizeTimestamp(resolved.refreshTimestampRaw) else { return }

        if isStaleControlTimestamp(normalizedRefresh, lastSeen: lastForceRefreshTimestamp) {
            return
        }
        lastForceRefreshTimestamp = normalizedRefresh
        result = ControlResult(
            isNewSettingsSnapshot: result.isNewSettingsSnapshot,
            isPanicActive: panicActive,
            shouldTriggerForceRefresh: true,
            isRefreshFromPanicClear: result.isRefreshFromPanicClear,
            needsCollectPingConfirmation: result.needsCollectPingConfirmation
        )
        logger?.log(
            level: .info,
            key: "FORCE_REFRESH_TRIGGERED",
            details: [
                "source": "settings",
                "refreshTs": normalizedRefresh,
            ]
        )
    }

    private func applyPanicModeFromDaCdnPayload(
        data: [String: Any],
        hasPanicModeProperty: Bool,
        wasPanicActive: Bool,
        logger: LoggerService?
    ) {
        if !hasPanicModeProperty {
            panicActive = false
            return
        }

        if let normalizedPanic = normalizeTimestamp(data["panicMode"]) {
            if isStaleControlTimestamp(normalizedPanic, lastSeen: lastPanicTimestamp) {
                return
            }
            panicActive = true
            if wasPanicActive {
                logger?.log(level: .info, key: "PANIC_MODE_TIMESTAMP_UPDATED", details: ["panicTs": normalizedPanic])
            } else {
                logger?.log(level: .info, key: "PANIC_MODE_ACTIVATED", details: ["panicTs": normalizedPanic])
            }
            lastPanicTimestamp = normalizedPanic
            notifyPanicActivated(wasPanicActive: wasPanicActive)
        } else {
            panicActive = false
        }
    }

    private func applyForcedRefreshSignalFromDaCdnPayload(
        data: [String: Any],
        shouldTriggerRefresh: inout Bool,
        logger: LoggerService?
    ) {
        guard let normalizedForceRefresh = normalizeTimestamp(data["forceRefresh"]) else { return }
        if isStaleControlTimestamp(normalizedForceRefresh, lastSeen: lastForceRefreshTimestamp) {
            return
        }
        lastForceRefreshTimestamp = normalizedForceRefresh
        shouldTriggerRefresh = true
        logger?.log(
            level: .info,
            key: "FORCE_REFRESH_TRIGGERED",
            details: [
                "source": "dacdn_response",
                "refreshTs": normalizedForceRefresh,
            ]
        )
    }

    /**
     * Evaluates polling-only panic signals from settings without changing the latch.
     *
     * Sets `needsCollectPingConfirmation` when a newer panic token is present, or when panic is
     * currently on and the polled snapshot no longer declares panic. Force-refresh is ignored here.
     */
    private func evaluatePollingControlSignals(
        resolved: ResolvedSettingsControlTimestamps,
        result: inout ControlResult
    ) {
        let panicTimestamp = resolved.hasPanicTimestampDeclared
            ? normalizeTimestamp(resolved.panicTimestampRaw)
            : nil

        if let panicTimestamp = panicTimestamp {
            if !isStaleControlTimestamp(panicTimestamp, lastSeen: lastPanicTimestamp) {
                result = ControlResult(
                    isNewSettingsSnapshot: result.isNewSettingsSnapshot,
                    isPanicActive: panicActive,
                    shouldTriggerForceRefresh: false,
                    needsCollectPingConfirmation: true
                )
            }
            return
        }

        if panicActive {
            result = ControlResult(
                isNewSettingsSnapshot: result.isNewSettingsSnapshot,
                isPanicActive: panicActive,
                shouldTriggerForceRefresh: false,
                needsCollectPingConfirmation: true
            )
        }
    }

    private func resolveSettingsControlTimestamps(settings: Settings) -> ResolvedSettingsControlTimestamps {
        guard let sdkMetaInfo = settings.sdkMetaInfo else {
            return ResolvedSettingsControlTimestamps(
                hasPanicTimestampDeclared: false,
                panicTimestampRaw: nil,
                hasRefreshTimestampDeclared: false,
                refreshTimestampRaw: nil
            )
        }
        return ResolvedSettingsControlTimestamps(
            hasPanicTimestampDeclared: sdkMetaInfo.hasPanicKey,
            panicTimestampRaw: sdkMetaInfo.panic.map { $0 as Any },
            hasRefreshTimestampDeclared: sdkMetaInfo.hasRefreshKey,
            refreshTimestampRaw: sdkMetaInfo.refresh.map { $0 as Any }
        )
    }

    /// Same/older than last seen is stale. First token (`last` unset) is never stale.
    private func isStaleControlTimestamp(_ candidate: String, lastSeen: String?) -> Bool {
        guard let lastSeen = lastSeen else { return false }
        return candidate <= lastSeen
    }

    private func isStaleSettingsSnapshot(_ incomingTimestamp: String) -> Bool {
        guard let lastSettingsTimestamp = lastSettingsTimestamp else { return false }
        return incomingTimestamp <= lastSettingsTimestamp
    }

    private func notifyPanicActivated(wasPanicActive: Bool) {
        guard !wasPanicActive, panicActive else { return }
        let handler = onPanicActivated
        // Fire outside state lock to avoid deadlocks if handler touches panic/sync APIs.
        if let handler = handler {
            DispatchQueue.global(qos: .utility).async {
                handler()
            }
        }
    }

    /// Coerces panic/refresh tokens to a comparable string; rejects empty and unsupported shapes.
    private func normalizeTimestamp(_ value: Any?) -> String? {
        guard let value = value else { return nil }
        if let value = value as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let value = value as? Int64 {
            return String(value)
        }
        if let value = value as? Int {
            return String(value)
        }
        if let value = value as? Double {
            return String(Int64(value))
        }
        if let value = value as? NSNumber {
            return String(value.int64Value)
        }
        return nil
    }
}
