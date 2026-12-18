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
class DebuggerServiceUtil {
    
    /// Utility functions for handling debugger service operations including
    /// filtering sensitive properties and extracting decision keys.
    
    /// Extracts only the required fields from a decision object.
    /// - Parameter decisionObj: The decision dictionary to extract fields from.
    /// - Returns: A dictionary containing only rolloutKey and experimentKey if they exist.
    static func extractDecisionKeys(decisionObj: [String: Any] = [:]) -> [String: Any] {
        var extractedKeys: [String: Any] = [:]
        
        if let rolloutId = decisionObj["rolloutId"] {
            extractedKeys["rId"] = rolloutId
        }
        
        if let rolloutVariationId = decisionObj["rolloutVariationId"] {
            extractedKeys["rvId"] = rolloutVariationId
        }
        
        if let experimentId = decisionObj["experimentId"] {
            extractedKeys["eId"] = experimentId
        }
        
        if let experimentVariationId = decisionObj["experimentVariationId"] {
            extractedKeys["evId"] = experimentVariationId
        }
        
        return extractedKeys
    }
    
    /// Sends a `vwo_sdkDebug` event to the server.
    ///
    /// For debug events whose `msg_t` is in `ErrorLogSamplingKeys.sampled`, the event is only
    /// subject to sampling when `alwaysApplySampling.client` is true (`sampling.debug.client` from
    /// DaCDN settings). When that flag is false or missing, sampled keys are always sent.
    /// Keys not listed in `ErrorLogSamplingKeys.sampled` are sent without sampling.
    ///
    /// - Parameters:
    ///   - eventProps: The properties for the debug event (must include `msg_t` for error keys).
    ///   - serviceContainer: Optional `ServiceContainer` for account-specific settings and context.
    ///   - accountId: Account used when `serviceContainer` is nil (settings retries).
    ///   - sdkKey: SDK key used when `serviceContainer` is nil (settings retries).
    static func sendDebugEventToWingify(
        eventProps: [String: Any] = [:],
        serviceContainer: ServiceContainer? = nil,
        accountId: Int? = nil,
        sdkKey: String? = nil
    ) {
        if blockDebugEventForPanic(serviceContainer: serviceContainer, accountId: accountId, sdkKey: sdkKey) {
            return
        }

        let errorKey = eventProps["msg_t"] as? String
        if ErrorLogSamplingKeys.isSampled(forKey: errorKey) {
            let settings = resolveSettings(serviceContainer: serviceContainer)
            guard InternalEventSamplingUtil.isSampledDebugEventQualified(settings: settings) else {
                return
            }
        }

        // Create query parameters
        let properties = NetworkUtil.getEventsBaseProperties(eventName: EventEnum.VWO_DEBUGGER_EVENT.rawValue, visitorUserAgent: nil, ipAddress: nil, serviceContainer: serviceContainer)
        
        // Create payload
        let payload = NetworkUtil.getDebuggerEventPayload(eventProps: eventProps, serviceContainer: serviceContainer)
        
        // Send event
        NetworkUtil.sendGatewayEvent(
            queryParams: properties,
            payload: payload,
            eventName: EventEnum.VWO_DEBUGGER_EVENT.rawValue,
            serviceContainer: serviceContainer,
            accountId: accountId,
            sdkKey: sdkKey
        )
        
    }

    /**
     * Drops `vwo_sdkDebug` while disable mode is on.
     *
     * Settings retries call this without a `ServiceContainer`. The account on the request is
     * used first, then the active `SettingsManager`, so a failed poll cannot emit a debug event.
     */
    private static func blockDebugEventForPanic(
        serviceContainer: ServiceContainer?,
        accountId: Int?,
        sdkKey: String?
    ) -> Bool {
        let panicManager: PanicManager
        let logger: LoggerService?

        if let serviceContainer = serviceContainer {
            panicManager = serviceContainer.panicManager
            logger = serviceContainer.getLoggerService()
        } else if let accountId = accountId, let sdkKey = sdkKey, !sdkKey.isEmpty {
            panicManager = PanicManager.getInstance(accountId: accountId, sdkKey: sdkKey)
            logger = LoggerService.getInstance(accountId: accountId, sdkKey: sdkKey)
        } else if let settingsManager = SettingsManager.instance, !settingsManager.sdkKey.isEmpty {
            panicManager = PanicManager.getInstance(
                accountId: settingsManager.accountId,
                sdkKey: settingsManager.sdkKey
            )
            logger = LoggerService.getInstance(
                accountId: settingsManager.accountId,
                sdkKey: settingsManager.sdkKey
            )
        } else {
            return false
        }

        guard panicManager.isPanicActive() else { return false }
        logger?.log(
            level: .info,
            key: "API_BLOCKED_BY_PANIC_MODE",
            details: ["apiName": "debug"]
        )
        return true
    }

    /**
     * Resolves account settings for sampling decisions.
     *
     * Prefers settings from `ServiceContainer` (multi-instance). Falls back to cached
     * settings in `SettingsManager` when the container is unavailable.
     *
     * - Parameter serviceContainer: The active service container, if any.
     * - Returns: Account settings used to read sampling rates; `nil` if unavailable.
     */
    private static func resolveSettings(serviceContainer: ServiceContainer?) -> Settings? {
        if let settings = serviceContainer?.getSettings() {
            return settings
        }
        return SettingsManager.instance?.getSettingFromUserDefaults()
    }
}
