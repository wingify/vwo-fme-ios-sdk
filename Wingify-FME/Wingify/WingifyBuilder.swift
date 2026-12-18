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

class WingifyBuilder {
    private var wingifyClient: WingifyClient?
    private var options: WingifyInitOptions?
    private var settingFileManager: SettingsManager?
    private var originalSettings: Settings? = nil
    // Timer is instance-specific - each wingifyBuilder has its own timer for multi-instance support
    private var timer: Timer?
    var isSettingsValid = false
    var settingsFetchTime : Int64 = 0

    // Instance-level services instead of static ones
    private var loggerService: LoggerService?
    internal var storage: StorageService = StorageService()
    
    // Cached ServiceContainer for this builder instance (one account per WingifyBuilder)
    private var cachedServiceContainer: ServiceContainer?
    
    // Track if polling is active for this instance
    private var isPollingActive: Bool = false

    init(options: WingifyInitOptions?) {
        self.options = options
        UsageStatsUtil.shared.setUsageStats(options: options)
        
        // Alias settings are now managed by ServiceContainer when it's created
        // No need to set them here as they'll be initialized in ServiceContainer.init()
    }

    // Set WingifyClient instance
    func setWingifyClient(_ wingifyClient: WingifyClient?) {
        self.wingifyClient = wingifyClient
    }

    /// Updates the polling baseline after a force-refresh fetch so the next poll does not
    /// re-call ``WingifyClient/updateSettings`` solely because `originalSettings` was stale.
    func syncOriginalSettings(_ settings: Settings) {
        self.originalSettings = settings
    }
    
    /**
     * Gets the LoggerService instance
     * @return LoggerService instance
     */
    func getLoggerService() -> LoggerService? {
        return loggerService
    }
    
    /**
     * Gets the SettingsManager instance
     * @return SettingsManager instance
     */
    func getSettingsManager() -> SettingsManager? {
        return settingFileManager
    }
    
    /**
     * Gets the SyncManager instance (iOS equivalent of BatchManager)
     * @return SyncManager instance
     */
    internal func getBatchManager() -> SyncManager? {
        return SyncManager.shared
    }
    
    /**
     * Creates a ServiceContainer instance with the current settings and options
     * ServiceContainer is created per API call
     * @param processedSettings Processed settings object
     * @param options VWO initialization options
     * @return ServiceContainer instance
     */
    func createServiceContainer(processedSettings: Settings?, options: WingifyInitOptions) -> ServiceContainer {
        if let existing = cachedServiceContainer {
            updateServiceContainerIfNeeded(existing, processedSettings: processedSettings)
            return existing
        }
        
        let serviceContainer = ServiceContainer(
            settingsManager: settingFileManager,
            options: options,
            settings: processedSettings,
            loggerService: loggerService
        )
        cachedServiceContainer = serviceContainer
        return serviceContainer
    }
    
    /**
     * Updates an existing ServiceContainer with newly available settings.
     */
    private func updateServiceContainerIfNeeded(_ serviceContainer: ServiceContainer, processedSettings: Settings?) {
        if let settings = processedSettings {
            serviceContainer.setSettings(settings)
        }
    }

    /**
     * Configures the shared StorageConnectorProvider instance.
     * This should be one of the first steps.
     * @return The wingifyBuilder instance.
     */
    func setStorage() -> WingifyBuilder {
        StorageConnectorProvider.configure(with: options?.storageConnector)
        return self
    }
    
    /**
     * Sets the network manager with the provided client and development mode options.
     * @return The wingifyBuilder instance.
     */
    func setNetworkManager() -> WingifyBuilder {
        if let options = self.options, let networkClientInterface = options.networkClientInterface {
            NetworkManager.attachClient(client: networkClientInterface)
        } else {
            NetworkManager.attachClient()
        }
        NetworkManager.config?.developmentMode = false
        // Use instance-specific logger to ensure correct prefix
        self.loggerService?.log(level: .debug, key: "SERVICE_INITIALIZED", details: ["service": "Network Layer"])
        return self
    }

    /**
     * Sets the segmentation evaluator with the provided segmentation options.
     * @return The instance of this builder.
     */
    func setSegmentation() -> WingifyBuilder {
        if let segmentEvaluator = options?.segmentEvaluator {
            SegmentationManager.attachEvaluator(segmentEvaluator: segmentEvaluator)
        }
        // Use instance-specific logger to ensure correct prefix
        self.loggerService?.log(level: .debug, key: "SERVICE_INITIALIZED", details: ["service": "Segmentation Evaluator"])
        return self
    }

    /**
     * Fetches settings asynchronously, ensuring no parallel fetches.
     * @param forceFetch - Force fetch ignoring cache.
     * @return The fetched settings.
     */
    private func fetchSettings(
        forceFetch: Bool,
        endpoint: String = Constants.SETTINGS_ENDPOINT,
        completion: @escaping (Settings?) -> Void
    ) {
        guard let settingMangager = settingFileManager else { return }
        
        settingMangager.getSettings(forceFetch: forceFetch, endpoint: endpoint) { settingObj in
            
            self.isSettingsValid = settingMangager.isSettingsValid
            self.settingsFetchTime = settingMangager.settingsFetchTime
            if let setting = settingObj {
                self.originalSettings = setting
            }
            completion(settingObj)
        }
    }

    /**
     * Gets the settings, fetching them if not cached or if forced.
     * @param forceFetch - Force fetch ignoring cache.
     * @param endpoint - Path to GET. Force refresh and re-enable use ``Constants/SETTINGS_PULL_ENDPOINT``.
     * @return The fetched settings.
     */
    func getSettings(
        forceFetch: Bool,
        endpoint: String = Constants.SETTINGS_ENDPOINT,
        completion: @escaping (Settings?) -> Void
    ) {
        fetchSettings(forceFetch: forceFetch, endpoint: endpoint, completion: completion)
    }

    /**
     * Registers a force-refresh handler before the first settings fetch.
     *
     * Invalid settings fail init before ``WingifyClient`` exists, but the `vwo_sdkDebug` reply can
     * still carry `forceRefresh`. This handler fetches settings for that reply. A later client
     * replaces it with the handler that also applies the snapshot.
     */
    func registerForceRefreshHandler() -> WingifyBuilder {
        guard let accountId = options?.accountId, let sdkKey = options?.sdkKey, !sdkKey.isEmpty else {
            return self
        }
        let panicManager = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey)
        panicManager.setForceRefreshHandler { [weak self] isRefreshFromPanicClear in
            let logger = self?.loggerService
                ?? SettingsManager.getInstance(accountId: accountId, sdkKey: sdkKey)?.getLoggerService()
            let applyFetched: (Settings?) -> Void = { settings in
                defer {
                    panicManager.finishRefresh(
                        isRefreshFromPanicClear: isRefreshFromPanicClear,
                        logger: logger
                    )
                }
                guard let self = self, let settings = settings, let client = self.wingifyClient else { return }
                let didApply = client.updateSettings(newSettings: settings, controlApplyMode: .postPingFetch)
                if didApply {
                    self.syncOriginalSettings(settings)
                }
            }

            if let self = self, self.settingFileManager != nil {
                self.getSettings(
                    forceFetch: true,
                    endpoint: Constants.SETTINGS_PULL_ENDPOINT,
                    completion: applyFetched
                )
            } else if let manager = SettingsManager.getInstance(accountId: accountId, sdkKey: sdkKey) {
                manager.getSettings(
                    forceFetch: true,
                    endpoint: Constants.SETTINGS_PULL_ENDPOINT,
                    completion: applyFetched
                )
            } else {
                panicManager.finishRefresh(
                    isRefreshFromPanicClear: isRefreshFromPanicClear,
                    logger: logger
                )
            }
        }
        return self
    }

    /**
     * Sets the settings manager for the VWO instance.
     * @return The instance of this builder.
     */
    func setSettingsManager() -> WingifyBuilder {
        if options == nil {
            return self
        }
        
        // Use thread-safe method to prevent race conditions
        // This will return immediately if instance exists, or create one if needed
        // Pass loggerService to SettingsManager for instance-specific logging
        settingFileManager = SettingsManager.createInstance(options: options!, logger: loggerService)
        
        return self
    }

    /**
     * Sets the logger for the VWO instance.
     * @return The instance of this builder.
     */
    func setLogger() -> WingifyBuilder {
        do {
            // Get account info from options for proper instance registration
            let accountId = options?.accountId
            let sdkKey = options?.sdkKey
            
            if self.options == nil || options?.logger.isEmpty != false {
                self.loggerService = LoggerService(config: [:], logLevel: .error, logTransport: nil, accountId: accountId, sdkKey: sdkKey)
                // Also create static instance for backward compatibility
                _ = LoggerService.createInstance(config: [:], logLevel: .error, logTransport: nil, accountId: accountId, sdkKey: sdkKey)
            } else {
                self.loggerService = LoggerService(config: options!.logger, logLevel: options!.logLevel, logTransport: options!.logTransport, accountId: accountId, sdkKey: sdkKey)
                // Also create static instance for backward compatibility
                _ = LoggerService.createInstance(config: options!.logger, logLevel: options!.logLevel, logTransport: options!.logTransport, accountId: accountId, sdkKey: sdkKey)
            }
            
            // Use instance-specific logger to ensure correct prefix (logger is now created)
            self.loggerService?.log(level: .debug, key: "SERVICE_INITIALIZED", details: ["service": "Logger"])
            
            self.validateIntegrationCallbackConfiguration()
            self.validateBatchUploadConfiguration()
        } catch {
            let message = "Error occurred while initializing Logger : \(error.localizedDescription)"
            print(message)
        }
        return self
    }

    /**
     * Logs an error when `shouldTriggerIntegrationCallbackAlways` is enabled without an `integrations` callback.
     * Initialization continues so the SDK remains usable; the callback simply will not fire.
     */
    private func validateIntegrationCallbackConfiguration() {
        guard options?.shouldTriggerIntegrationCallbackAlways == true,
              options?.integrations == nil else {
            return
        }
        if let loggerService = self.loggerService {
            loggerService.errorLog(
                key: "INTEGRATION_CALLBACK_REQUIRED",
                data: nil,
                debugData: ["an": ApiEnum.Init.rawValue],
                shouldSendToVWO: false
            )
        } else {
            LoggerService.errorLog(
                key: "INTEGRATION_CALLBACK_REQUIRED",
                data: nil,
                debugData: ["an": ApiEnum.Init.rawValue],
                shouldSendToVWO: false
            )
        }
    }

    /**
     * Logs an error when `batchUploadTimeInterval` is provided but is not greater than 60000 ms.
     * Initialization continues; online batching stays disabled for invalid intervals.
     */
    private func validateBatchUploadConfiguration() {
        guard let interval = options?.batchUploadTimeInterval else {
            return
        }
        let minimumInterval: Int64 = 60 * 1000
        guard interval <= minimumInterval else {
            return
        }
        let data: [String: Any] = [
            "key": "batchUploadTimeInterval",
            "correctType": "number",
            "value": "60000"
        ]
        if let loggerService = self.loggerService {
            loggerService.errorLog(
                key: "INIT_OPTIONS_INVALID",
                data: data,
                debugData: ["an": ApiEnum.Init.rawValue],
                shouldSendToVWO: false
            )
        } else {
            LoggerService.errorLog(
                key: "INIT_OPTIONS_INVALID",
                data: data,
                debugData: ["an": ApiEnum.Init.rawValue],
                shouldSendToVWO: false
            )
        }
    }

    /**
     * Initializes the polling with the provided poll interval.
     * @return The instance of this builder.
     */
    func initPolling() -> WingifyBuilder {
        guard let pollInterval = options?.pollInterval else {
            return self
        }

        if pollInterval < 1000 {
            LoggerService.errorLog(key: "INVALID_POLLING_CONFIGURATION",data:["key": "pollInterval", "correctType": "number", "value": "1000"],debugData: ["an":ApiEnum.Init.rawValue] )
            return self
        }

        DispatchQueue.global().async {
            self.startPolling(interval: pollInterval)
        }
        return self
    }
    
    /**
     * Checks and polls for settings updates at the provided interval.
     * Each wingifyBuilder instance maintains its own timer for multi-instance support.
     */
    private func startPolling(interval: Int64) {
        // Stop any existing polling for this instance only
        self.stopPolling()
        let intervalInMilliseconds = interval
        // Convert milliseconds to seconds
        let pollingIntervalSeconds = TimeInterval(intervalInMilliseconds) / 1000.0
        
        // Mark polling as active for this instance
        self.isPollingActive = true
        
        // Schedule timer on main run loop for this specific instance
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isPollingActive else { return }
            // Create timer with strong reference to self to keep the instance alive
            // The timer will retain self, and self is retained by WingifyClient -> VWOFme
            self.timer = Timer.scheduledTimer(timeInterval: pollingIntervalSeconds, target: self, selector: #selector(self.checkSettingUpdates), userInfo: nil, repeats: true)
            if let timer = self.timer {
                // Add to current run loop mode to ensure it runs
                RunLoop.current.add(timer, forMode: .common)
            }
        }
    }
    
    /**
     * Stops polling for this specific wingifyBuilder instance.
     * This only affects the timer for this instance, not other instances.
     */
    private func stopPolling() {
        self.isPollingActive = false
        // Invalidate timer on main thread to avoid threading issues
        if let timer = self.timer {
            DispatchQueue.main.async { [weak self] in
                timer.invalidate()
                self?.timer = nil
            }
        } else {
            self.timer = nil
        }
    }

    @objc private func checkSettingUpdates() {
        let pollingQueue = DispatchQueue(label: "com.vwo.fme.polling", qos: .background)
        pollingQueue.async { [weak self] in
            guard let self = self else { return }
            guard let settingMangager = self.settingFileManager else { return }
            settingMangager.getSettings(forceFetch: true) { settingObj in
                
                if let latestSettings = settingObj, let originalSetting = self.originalSettings {
                    // Skip older cached settings once a newer snapshot has already been accepted
                    // (for example after a force refresh), so polling does not roll settings backward.
                    if let options = self.options {
                        let panicManager = PanicManager.getInstance(
                            accountId: options.accountId ?? 0,
                            sdkKey: options.sdkKey ?? ""
                        )
                        if !panicManager.shouldApplySettingsSnapshot(settings: latestSettings) {
                            let timestamp = latestSettings.lastUpdatedOn.map { String($0) }
                                ?? latestSettings.version.map { String($0) }
                                ?? ""
                            self.loggerService?.log(
                                level: .info,
                                key: "POLLING_SETTINGS_STALE",
                                details: ["timestamp": timestamp]
                            )
                            return
                        }
                    }

                    // Content-only diff (excludes lastUpdatedOn / sdkMetaInfo). Meta and panic
                    // are handled via POLLING control flags (confirm via collector ping; no latch).
                    let isDifferent = self.findDifference(localSettings: originalSetting, apiSettings: latestSettings)
                    if isDifferent {
                        self.originalSettings = latestSettings
                        settingMangager.saveSettingInUserDefaults(settingObj: latestSettings)
                        settingMangager.saveSettingExpiryInUserDefault()
                        
                        if let wingifyClient = self.wingifyClient {
                            wingifyClient.updateSettings(
                                newSettings: self.originalSettings,
                                controlApplyMode: .polling
                            )
                        }

                        // Use instance-specific logger to ensure correct prefix
                        self.loggerService?.log(level: .info, key: "POLLING_SET_SETTINGS", details: [:])
                    } else {
                        // Use instance-specific logger to ensure correct prefix
                        self.loggerService?.log(level: .info, key: "POLLING_NO_CHANGE_IN_SETTINGS", details: [:])
                        if let wingifyClient = self.wingifyClient {
                            wingifyClient.handleSettingsControlFlagsForPolling(settings: latestSettings)
                        }
                        // Keep baseline aligned with polled lastUpdatedOn / sdkMeta without updateSettings.
                        self.originalSettings = latestSettings
                    }
                }
            }
        }
    }
    
    func findDifference(localSettings: Settings, apiSettings: Settings) -> Bool {
        var differences = [String]()
        
        let sortedLocalSettingFeatures = localSettings.features.sortedById()
        let sortedApiSettingsFeatures = apiSettings.features.sortedById()
        
        if sortedLocalSettingFeatures != sortedApiSettingsFeatures {
            differences.append("features")
        }
        if localSettings.accountId != apiSettings.accountId {
            differences.append("accountId")
        }
        if localSettings.groups != apiSettings.groups {
            differences.append("groups")
        }
        if localSettings.campaignGroups != apiSettings.campaignGroups {
            differences.append("campaignGroups")
        }
        if localSettings.isNBv2 != apiSettings.isNBv2 {
            differences.append("isNBv2")
        }
        if localSettings.campaigns != apiSettings.campaigns {
            differences.append("campaigns")
        }
        if localSettings.isNB != apiSettings.isNB {
            differences.append("isNB")
        }
        if localSettings.sdkKey != apiSettings.sdkKey {
            differences.append("sdkKey")
        }
        if localSettings.version != apiSettings.version {
            differences.append("version")
        }
        // Intentionally ignore lastUpdatedOn / sdkMetaInfo here: those drive panic / force-refresh
        // via handleSettingsControlFlagsForPolling, not a full updateSettings call.
        if localSettings.collectionPrefix != apiSettings.collectionPrefix {
            differences.append("collectionPrefix")
        }
        return !differences.isEmpty
    }
    
    /**
     * Starts network monitoring.
     * @return The instance of this builder.
     */
    @available(macOS 10.14, *)
    func setNetworkMonitoring() -> WingifyBuilder {
        NetworkMonitor.shared.startMonitoring()
        return self
    }
    
    /**
     * Initializes the SyncManager with batch processing options.
     * Note: SyncManager is now initialized in ServiceContainer, so this method is kept for backward compatibility
     * but does nothing. The initialization happens automatically when ServiceContainer is created.
     */
    func initSyncManager() {
        // SyncManager initialization is now handled in ServiceContainer.init()
        // This method is kept for backward compatibility but is a no-op
    }
}
