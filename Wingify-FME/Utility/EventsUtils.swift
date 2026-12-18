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
    * Sends an init event to Wingify.
    * This event is triggered when the init function is called.
    * @param serviceContainer ServiceContainer instance for service access.
    */
class EventsUtils {
    
    func sendSdkInitEvent(serviceContainer: ServiceContainer? = nil) {
        if let serviceContainer = serviceContainer, serviceContainer.panicManager.isPanicActive() {
            serviceContainer.getLoggerService()?.log(
                level: .info,
                key: "SDK_INIT_EVENT_BLOCKED",
                details: ["eventName": EventEnum.VWO_INIT_CALLED.rawValue]
            )
            return
        }
        // Create the query parameters
        let queryParams = NetworkUtil.getEventsBaseProperties(
            eventName: EventEnum.VWO_INIT_CALLED.rawValue,
            visitorUserAgent: nil,
            ipAddress: nil,
            serviceContainer: serviceContainer
        )

        // Create the payload with required fields (`props.data` is only isSDKInitialized)
        let payload = NetworkUtil.getSDKInitEventPayload(
            eventName: EventEnum.VWO_INIT_CALLED.rawValue,
            serviceContainer: serviceContainer
        )

        // Send the constructed payload via POST request
        NetworkUtil.sendGatewayEvent(queryParams: queryParams, payload: payload, eventName: EventEnum.VWO_INIT_CALLED.rawValue, serviceContainer: serviceContainer)
    }

    /// Sends a usage stats event to VWO.
    /// This event is triggered when the SDK is initialized.
    ///
    /// - Parameter usageStatsAccountId: The account ID specifically designated for tracking usage statistics.
    ///                                  This might be different from the main VWO account ID.
    /// - Parameter settingsFetchTime: Time taken to fetch settings in milliseconds.
    /// - Parameter sdkInitTime: Time taken to initialize the SDK in milliseconds.
    /// - Parameter serviceContainer: ServiceContainer instance for service access.
    func sendSDKUsageStatsEvent(
        usageStatsAccountId: Int,
        settingsFetchTime: Int64? = nil,
        sdkInitTime: Int64? = nil,
        serviceContainer: ServiceContainer? = nil
    ) {
        if let serviceContainer = serviceContainer, serviceContainer.panicManager.isPanicActive() {
            serviceContainer.getLoggerService()?.log(
                level: .info,
                key: "API_BLOCKED_BY_PANIC_MODE",
                details: ["apiName": "usageStats"]
            )
            return
        }
        // Create the query parameters
        let queryParams = NetworkUtil.getEventsBaseProperties(
            eventName: EventEnum.VWO_USAGE_STATS.rawValue,
            visitorUserAgent: nil,
            ipAddress: nil,
            isUsageStatsEvent: true,
            usageStatsAccountId: usageStatsAccountId,
            serviceContainer: serviceContainer
        )
        
        // Create the payload (props.data holds timings + initConfig)
        let payload = NetworkUtil.getSDKUsageStatsEventPayload(
            event: EventEnum.VWO_USAGE_STATS,
            usageStatsAccountId: usageStatsAccountId,
            settingsFetchTime: settingsFetchTime,
            sdkInitTime: sdkInitTime,
            serviceContainer: serviceContainer
        )
        
        // Send the payload as a POST request
        NetworkUtil.sendMessagingEvent(properties: queryParams, payload: payload, serviceContainer: serviceContainer)
    }

}
