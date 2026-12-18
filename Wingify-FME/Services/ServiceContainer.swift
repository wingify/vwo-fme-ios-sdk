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
 * ServiceContainer manages all services required for Wingify SDK operations.
 * This ensures each Wingify instance has its own isolated set of services,
 * preventing conflicts when multiple accounts are used.
 */
class ServiceContainer {
    private var settingsManager: SettingsManager?
    private let options: WingifyInitOptions
    private var settings: Settings?
    private var loggerService: LoggerService?
    
    private let hooksManager: HooksManager
    
    // Instance-based SegmentationManager for isolation
    private let segmentationManager: SegmentationManager
    private let syncManager: SyncManager
    private let aliasIdentifierManager: AliasIdentifierManager
    
    // Usage stats utility (singleton in iOS)
    let usageStats = UsageStatsUtil.shared
    
    // Optional storage service exposure if needed by callers
    // Initialize with account info for multi-instance support
    internal var storage: StorageService? = StorageService()
    let panicManager: PanicManager

    /**
     * Controls outbound network for this API call.
     * For `getFlags`, impressions and MAU can be configured independently.
     * Defaults keep single `getFlag` behavior unchanged (everything allowed).
     */
    private(set) var areNetworkRequestsAllowed = true
    private(set) var areImpressionRequestsAllowed = true
    private(set) var areUserTrackRequestsAllowed = true

    /**
     * Configures which tracking network calls `getFlags` may send.
     *
     * - Parameters:
     *   - sendTrackingCalls: When true, `vwo_variationShown` impressions are allowed.
     *   - sendUserTrackCalls: When true, MAU / user-tracking events are allowed.
     *
     * Combinations:
     * - both false → no tracking/network calls (offline evaluation)
     * - tracking false, MAU true → MAU only
     * - tracking true → impressions (+ MAU if `sendUserTrackCalls` is true)
     */
    func configureGetFlagsTracking(sendTrackingCalls: Bool, sendUserTrackCalls: Bool) {
        areImpressionRequestsAllowed = sendTrackingCalls
        areUserTrackRequestsAllowed = sendUserTrackCalls
        // Gateway + event pipeline stay available when either tracking channel is enabled.
        areNetworkRequestsAllowed = sendTrackingCalls || sendUserTrackCalls

        // Without impressions (`shouldSendTrackingCalls: false`), sticky decisions are still
        // written to persistent storage with `variationShownSent = false` for later exposeResult.
        // Do not use an ephemeral decision cache.
        if sendTrackingCalls {
            storage?.endDecisionCache()
        }
    }

    /** Ends any leftover write-to-cache-only mode from older getFlags paths. */
    func clearGetFlagsDecisionCache() {
        storage?.endDecisionCache()
    }

    /// Temporarily overrides whether variationShown network calls are allowed (used by exposeResult).
    func setImpressionRequestsAllowed(_ allowed: Bool) {
        areImpressionRequestsAllowed = allowed
        if allowed {
            areNetworkRequestsAllowed = true
        }
    }

    /// Legacy helper — enables or disables all outbound network for this container.
    func setNetworkRequestsAllowed(_ allowed: Bool) {
        areNetworkRequestsAllowed = allowed
        areImpressionRequestsAllowed = allowed
        areUserTrackRequestsAllowed = allowed
    }

    /**
     * Nested defer count for immediate batch uploads.
     * Concurrent getFlags evaluations that share this container must not clear
     * deferral while another evaluation is still running.
     */
    private let deferImmediateBatchUploadLock = NSLock()
    private var deferImmediateBatchUploadCount = 0

    /// Thread-local segmentation manager for parallel getFlags evaluation workers.
    private static let evalSegmentationThreadKey = "com.wingify.fme.eval.segmentationManager"

    /** True while at least one getFlags evaluation is deferring immediate uploads. */
    var deferImmediateBatchUpload: Bool {
        deferImmediateBatchUploadLock.lock()
        defer { deferImmediateBatchUploadLock.unlock() }
        return deferImmediateBatchUploadCount > 0
    }

    /** Begins a nested defer scope. Must be paired with `endDeferImmediateBatchUpload`. */
    func beginDeferImmediateBatchUpload() {
        deferImmediateBatchUploadLock.lock()
        deferImmediateBatchUploadCount += 1
        deferImmediateBatchUploadLock.unlock()
    }

    /**
     * Ends a nested defer scope.
     * - Returns: `true` when this was the outermost scope (count reached zero).
     */
    @discardableResult
    func endDeferImmediateBatchUpload() -> Bool {
        deferImmediateBatchUploadLock.lock()
        defer { deferImmediateBatchUploadLock.unlock() }
        guard deferImmediateBatchUploadCount > 0 else { return false }
        deferImmediateBatchUploadCount -= 1
        return deferImmediateBatchUploadCount == 0
    }
    
    init(settingsManager: SettingsManager?, options: WingifyInitOptions, settings: Settings?, loggerService: LoggerService?) {
        self.settingsManager = settingsManager
        self.options = options
        self.settings = settings
        self.loggerService = loggerService
        self.hooksManager = HooksManager(
            callback: options.integrations,
            triggerEveryTime: options.shouldTriggerIntegrationCallbackAlways
        )
        self.segmentationManager = SegmentationManager()
        
        // Initialize syncManager with a temporary instance first (all stored properties must be initialized before using self)
        // We'll set the serviceContainer reference after initialization
        self.syncManager = SyncManager()
        self.aliasIdentifierManager = AliasIdentifierManager()
        self.panicManager = PanicManager.getInstance(
            accountId: settingsManager?.accountId ?? options.accountId ?? 0,
            sdkKey: settingsManager?.sdkKey ?? options.sdkKey ?? ""
        )
        
        // Now that all properties are initialized, we can use self
        // Set the serviceContainer reference and register it
        self.syncManager.setServiceContainer(self)
        self.aliasIdentifierManager.setServiceContainer(self, options: options)

        // When panic/disable mode turns on, drop any events already waiting in the batch queue.
        self.panicManager.setOnPanicActivated { [weak self] in
            guard let self = self else { return }
            let discardedCount = self.syncManager.discardQueuedEvents()
            if discardedCount > 0 {
                self.getLoggerService()?.log(
                    level: .info,
                    key: "EVENTS_DISCARDED_DUE_TO_PANIC_MODE",
                    details: ["count": "\(discardedCount)"]
                )
            }
        }
        
        // Set account info in StorageService for multi-instance support
        self.storage?.setAccountInfo(accountId: getAccountId(), sdkKey: getSdkKey())
        
        // Initialize SyncManager with batch settings from options.
        // Gateway mode sends events through the gateway immediately; online batching is not enabled when gateway is configured.
        let batchSize = options.batchMinSize
        let batchTime = options.batchUploadTimeInterval
        let gatewayConfigured = options.isGatewayServiceConfigured
        let userRequestedOnlineBatching = syncManager.checkOnlineBatchingAllowed(batchSize: batchSize, batchUploadInterval: batchTime)
        if gatewayConfigured {
            let note = (batchSize != nil || batchTime != nil)
                ? " batchMinSize and batchUploadTimeInterval are ignored."
                : ""
            loggerService?.log(level: .debug, key: "BATCHING_DISABLED_DUE_TO_GATEWAY", details: ["note": note])
        }
        let isAllowed = userRequestedOnlineBatching && !gatewayConfigured
        if isAllowed {
            syncManager.initialize(minBatchSize: batchSize, timeInterval: batchTime)
        }
        // Use instance-specific logger to ensure correct prefix
        loggerService?.log(level: .info, key: "ONLINE_BATCH_PROCESSING_STATUS", details: ["status": isAllowed ? "enabled" : "disabled"])
        
        // Attach segment evaluator if provided
        if let segmentEvaluator = options.segmentEvaluator {
            self.segmentationManager.attachEvaluator(segmentEvaluator: segmentEvaluator)
        }
        
        // Set ServiceContainer reference in LoggerService for error event sending
        loggerService?.setServiceContainer(self)
        
        // Register LoggerService instance with account key for static log prefix lookup
        if let logger = loggerService {
            let accountKey = "\(getAccountId())_\(getSdkKey())"
            LoggerService.registerInstance(accountKey: accountKey, instance: logger)
        }
        
        // Register ServiceContainer in EventDataManager for instance-specific operations
        EventDataManager.registerServiceContainer(self)
    }
    
    // MARK: - LoggerService
    func getLoggerService() -> LoggerService? {
        return loggerService
    }
    
    func setLoggerService(_ loggerService: LoggerService) {
        self.loggerService = loggerService
    }
    
    // MARK: - SettingsManager
    func getSettingsManager() -> SettingsManager? {
        return settingsManager
    }
    
    func setSettingsManager(_ settingsManager: SettingsManager) {
        self.settingsManager = settingsManager
    }
    
    // MARK: - HooksManager
    func getHooksManager() -> HooksManager {
        return hooksManager
    }
    
    // MARK: - Options
    func getWingifyInitOptions() -> WingifyInitOptions {
        return options
    }
    
    // MARK: - Sync (batch) manager (iOS equivalent)
    func getSyncManager() -> SyncManager {
        return syncManager
    }
    
    // MARK: - Segmentation
    func getSegmentationManager() -> SegmentationManager {
        if let evalManager = Thread.current.threadDictionary[Self.evalSegmentationThreadKey] as? SegmentationManager {
            return evalManager
        }
        return segmentationManager
    }

    /**
     * Binds a thread-local `SegmentationManager` for the current getFlags evaluation worker.
     */
    func setEvalSegmentationManager(_ manager: SegmentationManager) {
        Thread.current.threadDictionary[Self.evalSegmentationThreadKey] = manager
    }

    /**
     * Clears the thread-local `SegmentationManager` after a getFlags evaluation worker finishes.
     */
    func clearEvalSegmentationManager() {
        Thread.current.threadDictionary.removeObject(forKey: Self.evalSegmentationThreadKey)
    }
    
    // MARK: - AliasIdentifierManager
    func getAliasIdentifierManager() -> AliasIdentifierManager {
        return aliasIdentifierManager
    }
    
    // MARK: - Settings
    func getSettings() -> Settings? {
        return settings
    }
    
    func setSettings(_ settings: Settings) {
        self.settings = settings
    }
    
    // MARK: - Base URL
    func getBaseUrl(for method: HTTPMethod, ignoreGateway: Bool = false) -> String {
        let gatewayBaseUrl = self.settingsManager?.hostname ?? ""

        // If gateway service is provided, return base URL as-is.
        if !ignoreGateway && !self.options.gatewayService.isEmpty {
            return gatewayBaseUrl
        }

        let baseUrl = method == .get ? Constants.SERVING_URL : Constants.COLLECTION_URL

        // Collection prefixes apply only to collection/post requests.
        if method == .post,
           let collectionPrefix = self.settings?.collectionPrefix,
           !collectionPrefix.isEmpty {
            return baseUrl.isEmpty ? collectionPrefix : "\(baseUrl)/\(collectionPrefix)"
        }

        return baseUrl
    }

    func getBaseUrl() -> String {
        return getBaseUrl(for: .post)
    }
    
    // MARK: - Identifiers
    func getAccountId() -> Int {
        return settingsManager?.accountId ?? options.accountId ?? 0
    }
    
    func getSdkKey() -> String {
        return settingsManager?.sdkKey ?? options.sdkKey ?? ""
    }

    /// Triggers a forced settings fetch when panic clears or the server bumps the refresh timestamp.
    ///
    /// Delegates to ``PanicManager`` so overlapping refresh requests are deduplicated and lifecycle
    /// events are logged via this container's ``LoggerService``.
    /// - Parameter isRefreshFromPanicClear: whether this refresh was triggered by disable mode clearing.
    func triggerForceRefresh(isRefreshFromPanicClear: Bool = false) {
        panicManager.triggerForceRefresh(
            isRefreshFromPanicClear: isRefreshFromPanicClear,
            logger: getLoggerService()
        )
    }
}


