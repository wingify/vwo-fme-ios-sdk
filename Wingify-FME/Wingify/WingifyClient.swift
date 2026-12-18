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

class WingifyClient {
    var processedSettings: Settings?
    /// Serializes replacement and snapshot reads of `processedSettings`.
    /// Evaluation paths keep their existing reads.
    private let processedSettingsQueue = DispatchQueue(label: "com.wingify.fme.processedSettings")
    var options: WingifyInitOptions?
    var wingifyBuilder: WingifyBuilder?
    
    var isSettingsValid = false
    var settingsFetchTime: Int64 = 0
    
    // Initialize the WingifyClient with settings and options
    
    init(options: WingifyInitOptions?, settingObj: Settings?) {
        self.options = options
        if var settingToProcess = settingObj {
            // Create ServiceContainer with unprocessed settings to get LoggerService for instance-specific logging
            // ServiceContainer can accept unprocessed settings - we'll update it with processed settings later
            let tempServiceContainer = createServiceContainer()
            
            // Process settings with ServiceContainer for instance-specific logging
            SettingsUtil.processSettings(&settingToProcess, serviceContainer: tempServiceContainer)
            storeProcessedSettings(settingToProcess)
            // init url version with collection prefix
            UrlService.initialize(collectionPrefix: settingToProcess .collectionPrefix)
            
            // Log initialization
            tempServiceContainer?.getLoggerService()?.log(level: .info, key: "CLIENT_INITIALIZED", details: nil)
            registerForceRefreshHandler()
            handleSettingsControlFlags()
        } else {
            LoggerService.log(level: .error, message: "Exception occurred while parsing settings")
        }
    }
    
    init(options: WingifyInitOptions?, settingObj: Settings?, wingifyBuilder: WingifyBuilder?) {
        self.options = options
        self.wingifyBuilder = wingifyBuilder
        
        if var settingToProcess = settingObj {
            // Create ServiceContainer with unprocessed settings to get LoggerService for instance-specific logging
            // ServiceContainer can accept unprocessed settings - we'll update it with processed settings later
            let tempServiceContainer = createServiceContainer()
            
            // Process settings with ServiceContainer for instance-specific logging
            SettingsUtil.processSettings(&settingToProcess, serviceContainer: tempServiceContainer)
            storeProcessedSettings(settingToProcess)
            // init url version with collection prefix
            UrlService.initialize(collectionPrefix: settingToProcess .collectionPrefix)
            
            // Log initialization
            tempServiceContainer?.getLoggerService()?.log(level: .info, key: "CLIENT_INITIALIZED", details: nil)
            registerForceRefreshHandler()
            handleSettingsControlFlags()
        } else {
            LoggerService.log(level: .error, message: "Exception occurred while parsing settings")
        }
    }
    
    /**
     * Creates a ServiceContainer instance with the current settings and options
     * ServiceContainer is created per API call
     * @return ServiceContainer instance
     */
    func createServiceContainer() -> ServiceContainer? {
        guard let options = self.options,
              let wingifyBuilder = self.wingifyBuilder else {
            return nil
        }
        return wingifyBuilder.createServiceContainer(processedSettings: self.processedSettings, options: options)
    }
    
    /**
     * Replaces the client's processed settings and re-evaluates panic / force-refresh control flags.
     *
     * Older or duplicate settings snapshots (by `lastUpdatedOn` / `version`) are skipped so a
     * later poll cannot overwrite a newer snapshot already accepted after a force refresh.
     *
     * - Parameters:
     *   - newSettings: Incoming settings document to adopt.
     *   - controlApplyMode: How this snapshot was obtained (init/explicit fetch, polling, or post-ping fetch).
     */
    @discardableResult
    func updateSettings(
        newSettings: Settings?,
        controlApplyMode: SettingsControlApplyMode = .apply
    ) -> Bool {
        guard var newSettings = newSettings else { return false }
        // Get ServiceContainer if available for instance-specific logging
        let serviceContainer = createServiceContainer()

        // Skip older/duplicate snapshots before applying campaigns or control flags.
        if let container = serviceContainer,
           !container.panicManager.shouldApplySettingsSnapshot(settings: newSettings) {
            let timestamp = newSettings.lastUpdatedOn.map { String($0) }
                ?? newSettings.version.map { String($0) }
                ?? ""
            container.getLoggerService()?.log(
                level: .info,
                key: "SETTINGS_UPDATE_SKIPPED_STALE",
                details: ["timestamp": timestamp]
            )
            return false
        }

        SettingsUtil.processSettings(&newSettings, serviceContainer: serviceContainer)
        storeProcessedSettings(newSettings)
        applySettingsControlFlags(settings: newSettings, mode: controlApplyMode)
        return true
    }

    /// Consistent copy for `getSettingsJSON()`. Callers encode this value outside the queue.
    func copyProcessedSettings() -> Settings? {
        processedSettingsQueue.sync { processedSettings }
    }

    private func storeProcessedSettings(_ settings: Settings) {
        processedSettingsQueue.sync {
            processedSettings = settings
        }
    }

    private func handleSettingsControlFlags() {
        guard let settings = processedSettings else { return }
        applySettingsControlFlags(settings: settings, mode: .apply)
    }

    /**
     * Re-evaluates panic control from a polled settings snapshot.
     *
     * Uses polling mode: does not latch panic from `sdkMetaInfo`; may request a collector ping
     * when the polled panic signal differs from the current latch.
     */
    func handleSettingsControlFlagsForPolling(settings: Settings) {
        applySettingsControlFlags(settings: settings, mode: .polling)
    }

    /// Applies settings control flags for the given mode and runs any requested ping or force refresh.
    private func applySettingsControlFlags(settings: Settings, mode: SettingsControlApplyMode) {
        guard let serviceContainer = createServiceContainer() else {
            return
        }
        let controlResult = serviceContainer.panicManager.applySettingsControl(
            settings: settings,
            mode: mode,
            logger: serviceContainer.getLoggerService()
        )

        if controlResult.needsCollectPingConfirmation {
            DispatchQueue.global(qos: .background).async { [weak self] in
                self?.confirmControlViaCollectPing(serviceContainer: serviceContainer)
            }
        }

        if controlResult.shouldTriggerForceRefresh {
            serviceContainer.triggerForceRefresh(isRefreshFromPanicClear: controlResult.isRefreshFromPanicClear)
        }
    }

    /**
     * Sends a synchronous collector control ping and applies panic / force-refresh from the response.
     *
     * Used when settings signal a panic change that must be confirmed with DaCDN before the
     * local latch is updated (for example polling panic on/off while settings alone are not trusted).
     */
    private func confirmControlViaCollectPing(serviceContainer: ServiceContainer) {
        let panicManager = serviceContainer.panicManager
        guard panicManager.tryStartPanicClearConfirmation() else {
            return
        }
        defer {
            panicManager.finishPanicClearConfirmation()
        }

        let accountId = serviceContainer.getAccountId()
        let sdkKey = serviceContainer.getSdkKey()
        let context = WingifyUserContext(id: "\(accountId)_\(sdkKey)", customVariables: [:])

        NetworkUtil.sendPanicCollectHeartbeatSync(context: context, serviceContainer: serviceContainer)
    }

    private func registerForceRefreshHandler() {
        guard let options = options else { return }
        let accountId = options.accountId ?? 0
        let sdkKey = options.sdkKey ?? ""
        let panicManager = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey)
        panicManager.setForceRefreshHandler { [weak self] isRefreshFromPanicClear in
            guard let self = self else {
                panicManager.finishRefresh(isRefreshFromPanicClear: isRefreshFromPanicClear, logger: nil)
                return
            }
            self.fetchAndApplySettingsFromServer(
                isRefreshFromPanicClear: isRefreshFromPanicClear,
                panicManager: panicManager
            )
        }
    }

    /**
     * Fetches the latest settings from the server and applies them after a forced refresh.
     *
     * Uses post-ping fetch mode so this response does not re-apply panic/refresh from `sdkMetaInfo`
     * (control was already decided by the prior ping or response). Also syncs the polling baseline.
     */
    private func fetchAndApplySettingsFromServer(
        isRefreshFromPanicClear: Bool,
        panicManager: PanicManager
    ) {
        guard let wingifyBuilder = wingifyBuilder else {
            panicManager.finishRefresh(isRefreshFromPanicClear: isRefreshFromPanicClear, logger: nil)
            return
        }
        let logger = createServiceContainer()?.getLoggerService()
        wingifyBuilder.getSettings(forceFetch: true, endpoint: Constants.SETTINGS_PULL_ENDPOINT) { [weak self] settings in
            defer {
                panicManager.finishRefresh(
                    isRefreshFromPanicClear: isRefreshFromPanicClear,
                    logger: logger
                )
            }
            guard let self = self, let settings = settings else { return }
            // Ping already decided control — do not re-latch panic/refresh from this snapshot.
            let didApply = self.updateSettings(newSettings: settings, controlApplyMode: .postPingFetch)
            // A rejected snapshot must not become the polling baseline.
            if didApply {
                wingifyBuilder.syncOriginalSettings(settings)
            }
        }
    }

    /// Returns `true` when the API call was blocked by active panic mode.
    private func blockIfPanicActive(
        apiName: String,
        serviceContainer: ServiceContainer,
        context: WingifyUserContext?
    ) -> Bool {
        guard serviceContainer.panicManager.isPanicActive() else {
            return false
        }
        serviceContainer.getLoggerService()?.log(
            level: .info,
            key: "API_BLOCKED_BY_PANIC_MODE",
            details: ["apiName": apiName]
        )
        if let context = context {
            NetworkUtil.sendPanicHeartbeat(context: context, serviceContainer: serviceContainer)
        }
        return true
    }
    
    // Get the flag value for the given feature key
    func getFlag(featureKey: String?, context: WingifyUserContext, completion: @escaping (GetFlag) -> Void) {
        let apiName = "getFlag"
        let getFlag = GetFlag()
        
        
        // Create ServiceContainer for this API call
        guard let serviceContainer = createServiceContainer() else {
            getFlag.setIsEnabled(isEnabled: false)
            completion(getFlag)
            return
        }
        
        do {
            serviceContainer.getLoggerService()?.log(level: .debug, key: "API_CALLED", details: ["apiName": apiName])
            
             // Consent check must run before any evaluation or user-data network calls
            if !context.hasConsented {
                logConsentDenied(apiName: apiName, serviceContainer: createServiceContainer())
                getFlag.setIsEnabled(isEnabled: false)
                completion(getFlag)
                return
            }

            // Use effective user ID (either provided userId or generated deviceId)
            let userId = UserIdUtil().getUserId(context: context, serviceContainer: serviceContainer)
            guard let userIdValue = userId.id, !userIdValue.isEmpty else {
                getFlag.setIsEnabled(isEnabled: false)
                throw NSError(domain: Constants.userIdErrorMessage, code: 0, userInfo: nil)
            }
            
            // Create a mutable copy to update with effective user ID if generated
            var effectiveContext = userId

            // Empty/whitespace bucketingSeed is invalid: log error, clear seed, continue with userId
            if BucketingIdResolver.clearInvalidBucketingSeed(effectiveContext) {
                serviceContainer.getLoggerService()?.errorLog(
                    key: "INVALID_BUCKETING_SEED",
                    data: nil,
                    debugData: ["an": ApiEnum.getFlag.rawValue],
                    shouldSendToVWO: false
                )
            }
            
            guard let featureKey = featureKey, !featureKey.isEmpty else {
                getFlag.setIsEnabled(isEnabled: false)
                throw NSError(domain: "Feature Key is required", code: 0, userInfo: nil)
            }
            
            guard let procSettings = self.processedSettings else {
                getFlag.setIsEnabled(isEnabled: false)
                completion(getFlag)
                return
            }

            if blockIfPanicActive(apiName: apiName, serviceContainer: serviceContainer, context: effectiveContext) {
                getFlag.setIsEnabled(isEnabled: false)
                completion(getFlag)
                return
            }
            
            let hooksManager = serviceContainer.getHooksManager()
            return GetFlagAPI.getFlag(featureKey: featureKey, settings: procSettings, context: effectiveContext, hookManager: hooksManager, serviceContainer: serviceContainer, completion: completion)
        } catch {

            serviceContainer.getLoggerService()?.errorLog(key: "API_THROW_ERROR",data: ["apiName":ApiEnum.getFlag.rawValue,"err": error.localizedDescription],debugData: ["an": ApiEnum.getFlag.rawValue])

            getFlag.setIsEnabled(isEnabled: false)
            completion(getFlag)
        }
    }

    /**
     * Evaluates multiple feature flags in parallel and returns a `FlagCollection`.
     *
     * - Parameters:
     *   - flagNames: Feature keys to evaluate, or nil/empty to evaluate all flags from settings.
     *   - context: User context (resolved once; each flag gets an isolated copy for evaluation).
     *   - shouldSendTrackingCalls: When true, sends variation-shown impressions. Defaults to false.
     *   - shouldSendUserTrackCalls: When true, sends MAU / user-tracking events. Defaults to true.
     *   - completion: Called with the resulting `FlagCollection`.
     */
    func getFlags(
        flagNames: [String]?,
        context: WingifyUserContext,
        shouldSendTrackingCalls: Bool = true,
        shouldSendUserTrackCalls: Bool = true,
        apiName: String = ApiEnum.getFlags.rawValue,
        completion: @escaping (FlagCollection) -> Void
    ) {
        if !context.hasConsented {
            logConsentDenied(apiName: apiName, serviceContainer: createServiceContainer())
            completion(FlagCollection.createDisabled(flagNames: flagNames, fallbackContext: context))
            return
        }

        guard let serviceContainer = createServiceContainer() else {
            completion(FlagCollection.createDisabled(flagNames: flagNames, fallbackContext: context))
            return
        }

        do {
            serviceContainer.getLoggerService()?.log(level: .debug, key: "API_CALLED", details: ["apiName": apiName])

            let userId = UserIdUtil().getUserId(context: context, serviceContainer: serviceContainer)
            guard let userIdValue = userId.id, !userIdValue.isEmpty else {
                serviceContainer.getLoggerService()?.errorLog(
                    key: "API_CONTEXT_INVALID",
                    data: [:],
                    debugData: ["an": apiName]
                )
                throw NSError(domain: Constants.userIdErrorMessage, code: 0, userInfo: nil)
            }

            var effectiveContext = userId

            guard let procSettings = self.processedSettings, isSettingsValid else {
                serviceContainer.getLoggerService()?.errorLog(
                    key: "INVALID_SETTINGS_SCHEMA",
                    data: [:],
                    debugData: [
                        "an": apiName,
                        "uuid": effectiveContext.uuid
                    ]
                )
                completion(FlagCollection.createDisabled(flagNames: flagNames, fallbackContext: effectiveContext))
                return
            }

            if blockIfPanicActive(apiName: apiName, serviceContainer: serviceContainer, context: effectiveContext) {
                completion(FlagCollection.createDisabled(flagNames: flagNames, fallbackContext: effectiveContext))
                return
            }

            serviceContainer.configureGetFlagsTracking(
                sendTrackingCalls: shouldSendTrackingCalls,
                sendUserTrackCalls: shouldSendUserTrackCalls
            )

            let collection = GetFlagsAPI.getFlags(
                flagNames: flagNames,
                settings: procSettings,
                context: effectiveContext,
                serviceContainer: serviceContainer,
                shouldSendTrackingCalls: shouldSendTrackingCalls,
                shouldSendUserTrackCalls: shouldSendUserTrackCalls
            )
            completion(collection)
        } catch {
            serviceContainer.getLoggerService()?.errorLog(
                key: "EXECUTION_FAILED",
                data: [
                    "apiName": apiName,
                    "err": error.localizedDescription
                ],
                debugData: [
                    "an": apiName,
                    "uuid": context.uuid
                ]
            )
            completion(FlagCollection.createDisabled(flagNames: flagNames, fallbackContext: context))
        }
    }
    
    private func track(eventName: String, context: WingifyUserContext?, eventProperties: [String: Any]) {
        let apiName = "trackEvent"
        var resultMap = [String: Bool]()
        
        // Create ServiceContainer for this API call
        guard let serviceContainer = createServiceContainer() else {
            resultMap[eventName] = false
            return
        }
        
        // Log the call before the consent gate so denied calls are still visible in logs
        serviceContainer.getLoggerService()?.log(level: .debug, key: "API_CALLED", details: ["apiName": apiName])
        
        // Consent check must run before any user-data network calls
        if let context = context, !context.hasConsented {
            logConsentDenied(apiName: apiName, serviceContainer: serviceContainer)
            resultMap[eventName] = false
            return
        }
        
        do {
            guard DataTypeUtil.isString(eventName) else {
                serviceContainer.getLoggerService()?.errorLog(key: "INVALID_PARAM",data: ["apiName": apiName,
                                                                       "key": "eventName",
                                                                       "type": DataTypeUtil.getType(eventName),
                                                                       "correctType": "String"],debugData: ["an": ApiEnum.track.rawValue])
                
                throw NSError(domain: Constants.CLIENT_ERROR_DOMAIN, code: 400, userInfo: [NSLocalizedDescriptionKey: "TypeError: Event-name should be a string"])
            }
            
            guard let context = context else {
                throw NSError(domain: Constants.VWOContextErrorMessage, code: 0, userInfo: nil)
            }
            
            // Use effective user ID (either provided userId or generated deviceId)
            let userId = UserIdUtil().getUserId(context: context, serviceContainer: serviceContainer)
            guard let userIdValue = userId.id, !userIdValue.isEmpty else {
                throw NSError(domain: Constants.CLIENT_ERROR_DOMAIN, code: 400, userInfo: [NSLocalizedDescriptionKey: Constants.userIdErrorMessage])
            }
            
            // Create a mutable copy to update with effective user ID if generated
            var effectiveContext = userId
            
            guard let pSettings = self.processedSettings else {
                resultMap[eventName] = false
                return
            }

            if blockIfPanicActive(apiName: apiName, serviceContainer: serviceContainer, context: effectiveContext) {
                resultMap[eventName] = false
                return
            }
            
            let hooksManager = serviceContainer.getHooksManager()
            TrackEventAPI.track(settings: pSettings, eventName: eventName, context: effectiveContext, eventProperties: eventProperties, hooksManager: hooksManager, serviceContainer: serviceContainer)
        } catch {
            serviceContainer.getLoggerService()?.errorLog(key: "API_THROW_ERROR",data: ["apiName":ApiEnum.track.rawValue,"err": error.localizedDescription],debugData: ["an": ApiEnum.track.rawValue])
            resultMap[eventName] = false
        }
    }
    
    func trackEvent(eventName: String, context: WingifyUserContext?, eventProperties: [String: Any]) {
        track(eventName: eventName, context: context, eventProperties: eventProperties)
    }
    
    func trackEvent(eventName: String, context: WingifyUserContext?) {
        track(eventName: eventName, context: context, eventProperties: [:])
    }
    
    // Set attributes for a user in the context provided
    func setAttribute(attributes: [String: Any], context: WingifyUserContext?) {
        let apiName = "setAttribute"
        
        // Create ServiceContainer for this API call
        guard let serviceContainer = createServiceContainer() else {
            return
        }
        
        // Log the call before the consent gate so denied calls are still visible in logs
        serviceContainer.getLoggerService()?.log(level: .debug, key: "API_CALLED", details: ["apiName": apiName])
        
        // Consent check must run before any user-data network calls
        if let context = context, !context.hasConsented {
            logConsentDenied(apiName: apiName, serviceContainer: serviceContainer)
            return
        }
        
        do {
            if attributes.isEmpty {
                serviceContainer.getLoggerService()?.errorLog(key: "ATTRIBUTES_NOT_FOUND",data: ["apiName": apiName,
                                                                          "key": "attributes",
                                                                          "expectedFormat": "a dictionary with expected keys and value types"],debugData: ["an": ApiEnum.setAttribute.rawValue])

                return
            }
            
            for (attributeKey, attributeValue) in attributes {
                
                let isValidType = DataTypeUtil.isString(attributeValue) || DataTypeUtil.isNumber(attributeValue) || DataTypeUtil.isBoolean(attributeValue)
                let isBlankKey = DataTypeUtil.isblank(attributeKey)
                
                guard !isBlankKey else{
                    serviceContainer.getLoggerService()?.errorLog(key: "INVALID_PARAM",data: ["key": "AttributeValue for attributeKey: \(attributeKey)",
                                                                           "apiName": apiName,
                                                                           "type": "Empty Key",
                                                                           "correctType": "String, Number, Boolean"],debugData: ["an": ApiEnum.setAttribute.rawValue])

                    throw NSError(domain: "TypeError: AttributeValue should be a String, Number or Boolean", code: 0, userInfo: nil)
                }
                
                guard isValidType  else {
                    serviceContainer.getLoggerService()?.errorLog(key: "INVALID_PARAM",data: ["key": "AttributeValue for attributeKey: \(attributeKey)",
                                                                           "apiName": apiName,
                                                                           "type": DataTypeUtil.getType(attributeValue),
                                                                           "correctType": "String, Number, Boolean"],debugData: ["an": ApiEnum.setAttribute.rawValue])

                    throw NSError(domain: "TypeError: AttributeValue should be a String, Number or Boolean", code: 0, userInfo: nil)
                }
            }
            
            guard let context = context else {
                throw NSError(domain: Constants.VWOContextErrorMessage, code: 0, userInfo: nil)
            }
            
            // Use effective user ID (either provided userId or generated deviceId)
            let userId = UserIdUtil().getUserId(context: context, serviceContainer: serviceContainer)
            guard let userIdValue = userId.id, !userIdValue.isEmpty else {
                throw NSError(domain: Constants.userIdErrorMessage, code: 0, userInfo: nil)
            }
            
            // Create a mutable copy to update with effective user ID if generated
            var effectiveContext = userId
            
            guard let processedSettings = self.processedSettings else {
                return
            }

            if blockIfPanicActive(apiName: apiName, serviceContainer: serviceContainer, context: effectiveContext) {
                return
            }
            
            SetAttributeAPI.setAttributes(settings: processedSettings, attributes: attributes, context: effectiveContext, serviceContainer: serviceContainer)
        } catch {

            serviceContainer.getLoggerService()?.errorLog(key: "API_THROW_ERROR",data: ["apiName":ApiEnum.setAttribute.rawValue,"err": error.localizedDescription],debugData: ["an": ApiEnum.setAttribute.rawValue])

        }
    }
    
    private func removeUnsupportedAttributeValues(attributes: [String: Any], apiName: String, serviceContainer: ServiceContainer) throws -> [String: Any] {
        var validAttributes: [String: Any] = [:]
        for (attributeKey, attributeValue) in attributes {
            if DataTypeUtil.isString(attributeValue) || DataTypeUtil.isNumber(attributeValue) || DataTypeUtil.isBoolean(attributeValue) {
                validAttributes[attributeKey] = attributeValue
            } else {
                serviceContainer.getLoggerService()?.errorLog(key: "INVALID_PARAM",data: ["key": "attributeValue for attributeKey: \(attributeKey)",
                                                                                          "type": DataTypeUtil.getType(attributeValue),
                                                                                          "correctType": "String, Number, Boolean"],debugData: ["an": ApiEnum.setAttribute.rawValue])
                
            }
        }
        return validAttributes
    }
    
    /// Logs that a user-facing API was skipped because the user has not consented.
    /// Internal events (init, usageStats, debug) are not gated by consent.
    private func logConsentDenied(apiName: String, serviceContainer: ServiceContainer?) {
        if let logger = serviceContainer?.getLoggerService() {
            logger.log(level: .info, key: "USER_CONSENT_DENIED", details: ["apiName": apiName])
        } else {
            LoggerService.log(level: .info, key: "USER_CONSENT_DENIED", details: ["apiName": apiName])
        }
    }
}
