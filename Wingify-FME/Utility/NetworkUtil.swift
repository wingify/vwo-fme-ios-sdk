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

extension Date {
    func currentTimeMillis() -> Int64 {
        return Int64((self.timeIntervalSince1970) * 1000)
    }
    
    func currentTimeSeconds() -> Int64 {
        return Int64((self.timeIntervalSince1970))
    }
}


class NetworkUtil {
    
    // Generates a random string
    private static func generateRandom() -> String {
        return UUID().uuidString
    }
    
    // Generates a message ID for the event
    private static func generateMsgId(uuid: String) -> String {
        return uuid + "-" + "\(Date().currentTimeMillis())"
    }
    
    // Generates a session ID for the event
    private static func generateSessionId() -> Int64 {
        return FmeConfig.generateSessionId()
    }
    
    // Creates the headers for the request
    private static func createHeaders(userAgent: String?, ipAddress: String?) -> [String: String] {
        var headers: [String: String] = [:]
        if let userAgent = userAgent, !userAgent.isEmpty {
            headers[HeadersEnum.userAgent.rawValue] = userAgent
        }
        if let ipAddress = ipAddress, !ipAddress.isEmpty {
            headers[HeadersEnum.ip.rawValue] = ipAddress
        }
        return headers
    }
    
    static func removeNullValues(originalMap: [String: Any?]) -> [String: Any] {
        var cleanedMap: [String: Any] = [:]
        
        for (key, value) in originalMap {
            if let nestedDict = value as? [String: Any?] {
                cleanedMap[key] = removeNullValues(originalMap: nestedDict)
            } else if let value = value {
                cleanedMap[key] = value
            }
        }
        
        return cleanedMap
    }
    
    // Creates the query parameters for the settings API
    static func getSettingsPath(apikey: String?, accountId: Int) -> [String: String] {
        let randomUuid = UUID().uuidString
        let accountIdString = "\(accountId)"
        let settingsQueryParams = SettingsQueryParams(i: apikey!, r: randomUuid, a: accountIdString)
        return settingsQueryParams.queryParams
    }
    
    // Creates the base properties for the event arch APIs
    static func getEventsBaseProperties(eventName: String, visitorUserAgent: String?, ipAddress: String?, isUsageStatsEvent: Bool? = false, usageStatsAccountId: Int? = 0, serviceContainer: ServiceContainer? = nil) -> [String: String] {
        let accountIdString: String
        let sdkKey: String
        
        if let container = serviceContainer {
            accountIdString = "\(container.getAccountId())"
            sdkKey = container.getSdkKey()
        } else {
            // Fallback to static SettingsManager for backward compatibility
            let settingManager = SettingsManager.instance
            accountIdString = "\(settingManager?.accountId ?? 0)"
            sdkKey = settingManager?.sdkKey ?? ""
        }
        
        if let visitorUserAgent = visitorUserAgent {
            var requestQueryParams = RequestQueryParams(en: eventName, a: accountIdString, env: sdkKey, visitorUa: visitorUserAgent, visitorIp: ipAddress ?? "")
            if (isUsageStatsEvent ?? false) {
                requestQueryParams.env = nil
                requestQueryParams.a = "\(usageStatsAccountId ?? 0)"
            }
            return requestQueryParams.queryParams
        }else{
            let requestQueryParams = RequestQueryParams(en: eventName, a: accountIdString, env: sdkKey, visitorUa: "", visitorIp: ipAddress ?? "")
            if (isUsageStatsEvent ?? false) {
                requestQueryParams.env = nil
                if let usageStatsAccountId = usageStatsAccountId {
                    requestQueryParams.a = "\(usageStatsAccountId)"
                }
                
            }
            return requestQueryParams.queryParams
        }
        
    }
    
    static func getBatchEventsBaseProperties(serviceContainer: ServiceContainer? = nil) -> [String:String] {
        let accountId: String
        let sdkKey: String
        
        if let container = serviceContainer {
            accountId = "\(container.getAccountId())"
            sdkKey = container.getSdkKey()
        } else {
            // Fallback to static SettingsManager for backward compatibility
            let settingManager = SettingsManager.instance
            accountId = "\(settingManager?.accountId ?? 0)"
            sdkKey = settingManager?.sdkKey ?? ""
        }
        
        let requestQueryParam = EventBatchQueryParams(i: sdkKey, env: sdkKey, a: accountId)
        return requestQueryParam.queryParams
    }
    
    // Creates the base payload for the event arch APIs
    static func getEventBasePayload(userId: String?, eventName: String, visitorUserAgent: String?, ipAddress: String?, isUsageStatsEvent: Bool? = false, usageStatsAccountId: Int? = 0, shouldGenerateUUID : Bool? = true, sessionId : Int64? = nil, serviceContainer: ServiceContainer? = nil) -> EventArchPayload {
        
        var stringAccountId : String
        
        if (isUsageStatsEvent ?? false) {
            stringAccountId = "\(String(describing: usageStatsAccountId))"
        } else {
            // Use ServiceContainer if provided, otherwise fallback to SettingsManager
            if let container = serviceContainer {
                stringAccountId = "\(container.getAccountId())"
            } else {
                let settingManager = SettingsManager.instance
                stringAccountId = "\(settingManager?.accountId ?? 0)"
            }
        }
        
        var uuid: String
        if shouldGenerateUUID ?? true {
            uuid = UUIDUtils.getUUID(userId: userId, accountId: stringAccountId)
        } else {
            if let userId = userId {
                uuid = "\(userId)"
            }else{
                uuid = UUIDUtils.getUUID(userId: userId, accountId: stringAccountId)
            }
            
        }

        var eventArchData = EventArchData()
        
        eventArchData.msgId = NetworkUtil.generateMsgId(uuid: uuid)
        eventArchData.visId = uuid
        eventArchData.sessionId = sessionId
        
        if let visitorUserAgent = visitorUserAgent {
            eventArchData.visitorUserAgent = visitorUserAgent
        }
        if let ipAddress = ipAddress {
            eventArchData.visitorIpAddress = ipAddress
        }
        
        let event = NetworkUtil.createEvent(eventName: eventName, isUsageStatsEvent: isUsageStatsEvent, serviceContainer: serviceContainer)
        eventArchData.event = event
        
        if !(isUsageStatsEvent ?? false){
            let visitor = NetworkUtil.createVisitor(isUsageStatsEvent: isUsageStatsEvent, serviceContainer: serviceContainer)
            eventArchData.visitor = visitor
        }
    
        var eventArchPayload = EventArchPayload()
        eventArchPayload.d = eventArchData
        return eventArchPayload
    }
    
    // Creates the event model for the event arch APIs
    private static func createEvent(eventName: String, isUsageStatsEvent: Bool? = false, serviceContainer: ServiceContainer? = nil) -> Event {
        var event = Event()
        let props = createProps(isUsageStatsEvent: isUsageStatsEvent, serviceContainer: serviceContainer)
        event.props = props
        event.name = eventName
        event.time = Date().currentTimeMillis()
        return event
    }
    
    // Creates the props model for the event arch APIs
    private static func createProps(isUsageStatsEvent: Bool? = false, serviceContainer: ServiceContainer? = nil) -> Props {
        var props = Props()
        props.vwoSdkName = SDKMetaUtil.name
        props.vwoSdkVersion = SDKMetaUtil.version
        if (!(isUsageStatsEvent ?? false)) {
            // Use ServiceContainer if provided, otherwise fallback to SettingsManager
            if let container = serviceContainer {
                props.vwoEnvKey = container.getSdkKey()
            } else {
                props.vwoEnvKey = SettingsManager.instance?.sdkKey ?? nil
            }
        }
        return props
    }
    
    // Creates the visitor model for the event arch APIs
    private static func createVisitor(isUsageStatsEvent: Bool? = false, serviceContainer: ServiceContainer? = nil) -> Visitor {
        var visitorProps: [String: Any] = [:]
        if (!(isUsageStatsEvent ?? false)) {
            // Use ServiceContainer if provided, otherwise fallback to SettingsManager
            if let container = serviceContainer {
                visitorProps[Constants.VWO_FS_ENVIRONMENT] = container.getSdkKey()
            } else {
                visitorProps[Constants.VWO_FS_ENVIRONMENT] = SettingsManager.instance?.sdkKey ?? Constants.defaultString
            }
        }
        let visitor = Visitor(props: visitorProps)
        return visitor
    }
    
    /**
     Adds custom variables to visitor props based on postSegmentationVariables.
     - Parameters:
        - properties: The payload data for the event.
        - context: The user context containing customVariables and postSegmentationVariables.
     */
    private static func addCustomVariablesToVisitorProps(
        properties: inout EventArchPayload,
        context: WingifyUserContext?
    ) {
        // A temporary dictionary to hold all custom variables and device info to be added.
        var variablesToAdd = [String: Any]()

        // Check if the context has both post-segmentation keys and custom variables.
        if let postSegmentationVariables = context?.postSegmentationVariables ,let customVariables = context?.customVariables,
           !customVariables.isEmpty {
            
            // Iterate through the keys specified for post-segmentation.
            for key in postSegmentationVariables {
                // If a post-segmentation key exists in the custom variables dictionary,
                // add it to our temporary dictionary.
                if let value = customVariables[key] {
                    variablesToAdd[key] = value
                }
            }
        }

         let deviceInfo = DeviceUtil().getAllDeviceDetails()
            // Add all gathered device info to our temporary dictionary.
            for (key, value) in deviceInfo {
                variablesToAdd[key] = value
            }
        

        // Check if there are any variables to add to prevent unnecessary operations.
        if !variablesToAdd.isEmpty {
            var existingProps = properties.d?.visitor?.props ?? [String: Any]()

            // Merge the new variables (custom variables + device info) into the existing properties.
            for (key, value) in variablesToAdd {
                existingProps[key] = value
            }

            // Set the updated properties dictionary back into the event payload's visitor object.
            properties.d?.visitor?.props = existingProps
        }
    }

    
    // Returns the payload data for the track user API

    class func getTrackUserPayloadData(settings: Settings, userId: String?, eventName: String, campaignId: Int, variationId: Int, visitorUserAgent: String?, ipAddress: String?,sessionId: Int64?, context: WingifyUserContext, serviceContainer: ServiceContainer? = nil) -> [String: Any] {

        var properties = NetworkUtil.getEventBasePayload(userId: userId, eventName: eventName, visitorUserAgent: visitorUserAgent, ipAddress: ipAddress, sessionId: sessionId, serviceContainer: serviceContainer)

        
        properties.d?.event?.props?.id = campaignId
        properties.d?.event?.props?.variation = "\(variationId)"
        properties.d?.event?.props?.isFirst = 1
        
        if eventName == EventEnum.vwoVariationShown.rawValue {
            
            // for FME<>MI integration
            // isMII flag is set to true for vwoVariationShown event
            properties.d?.event?.props?.isMII = FmeConfig.checkIsMILinked()
            
            // Add custom variables to visitor props for VWO_VARIATION_SHOWN events
            NetworkUtil.addCustomVariablesToVisitorProps(properties: &properties, context: context)
        }

        // Use instance logger if available, otherwise static logger
        if let container = serviceContainer, let logger = container.getLoggerService() {
            logger.log(level: .debug, 
                      key: "IMPRESSION_FOR_TRACK_USER",
                      details: ["accountId": "\(String(describing: settings.accountId))",
                                "userId": userId ?? "",
                                "campaignId": "\(String(describing: campaignId))"])
        } else {
            LoggerService.log(level: .debug, 
                              key: "IMPRESSION_FOR_TRACK_USER",
                              details: ["accountId": "\(String(describing: settings.accountId))",
                                        "userId": userId ?? "",
                                        "campaignId": "\(String(describing: campaignId))"])
        }
        
        let payloadDict = properties.toDictionary()
        let cleanedPayload = removeNullValues(originalMap: payloadDict)
        return cleanedPayload
    }

    /**
     * Returns the POST body for a user-tracking event (`vwo_fmeMauEvaluated`).
     *
     * Used when `getFlag` evaluates a user but no `variationShown` impression is sent, so DaCDN
     * can record per-user usage. The payload includes `props.data.featureKey` and optional `fId`.
     *
     * - Parameters:
     *   - settings: SDK settings for the current account.
     *   - context: User context for the evaluation.
     *   - userId: Visitor ID used for the event.
     *   - featureKey: Feature key that was evaluated.
     *   - featureId: Feature ID from settings, if available.
     *   - serviceContainer: Service container for account and logging context.
     * - Returns: Serialized event payload ready for `POST /events/t`.
     */
    static func getUserTrackingPayloadData(
        settings: Settings,
        context: WingifyUserContext,
        userId: String?,
        featureKey: String,
        featureId: Int?,
        serviceContainer: ServiceContainer? = nil
    ) -> [String: Any] {
        var properties = NetworkUtil.getEventBasePayload(
            userId: userId,
            eventName: EventEnum.vwoFmeUserTrackingEvaluated.rawValue,
            visitorUserAgent: context.userAgent,
            ipAddress: context.ipAddress,
            sessionId: context.sessionId,
            serviceContainer: serviceContainer
        )

        properties.d?.event?.props?.setData(["featureKey": featureKey])
        if let featureId = featureId {
            properties.d?.event?.props?.fId = featureId
        }

        if let container = serviceContainer, let logger = container.getLoggerService() {
            logger.log(
                level: .debug,
                key: "IMPRESSION_FOR_USER_TRACKING",
                details: [
                    "accountId": "\(settings.accountId ?? 0)",
                    "userId": userId ?? "",
                    "featureKey": featureKey
                ]
            )
        } else {
            LoggerService.log(
                level: .debug,
                key: "IMPRESSION_FOR_USER_TRACKING",
                details: [
                    "accountId": "\(settings.accountId ?? 0)",
                    "userId": userId ?? "",
                    "featureKey": featureKey
                ]
            )
        }

        let payloadDict = properties.toDictionary()
        return removeNullValues(originalMap: payloadDict)
    }
    
    // Returns the payload data for the goal API

    static func getTrackGoalPayloadData(settings: Settings, userId: String?, eventName: String, context: WingifyUserContext, eventProperties: [String: Any], serviceContainer: ServiceContainer? = nil) -> [String: Any] {
        var properties = NetworkUtil.getEventBasePayload(userId: userId, eventName: eventName, visitorUserAgent: context.userAgent, ipAddress: context.ipAddress, sessionId: context.sessionId, serviceContainer: serviceContainer)

        properties.d?.event?.props?.setIsCustomEvent(true)
        properties.d?.event?.props?.setAdditionalProperties(eventProperties)
        
        // Use instance logger if available, otherwise static logger
        if let container = serviceContainer, let logger = container.getLoggerService() {
            logger.log(level: .debug,
                      key: "IMPRESSION_FOR_TRACK_GOAL",
                      details: ["eventName": eventName,
                                "accountId": String(describing: settings.accountId),
                                "userId": userId ?? ""])
        } else {
            LoggerService.log(level: .debug,
                              key: "IMPRESSION_FOR_TRACK_GOAL",
                              details: ["eventName": eventName,
                                        "accountId": String(describing: settings.accountId),
                                        "userId": userId ?? ""])
        }
                
        let payloadDict: [String: Any] = properties.toDictionary()
        let cleanedPayload = removeNullValues(originalMap: payloadDict)
        return cleanedPayload
    }
    
    // Returns the payload data for the attribute API

    static func getAttributePayloadData(settings: Settings, userId: String?, eventName: String,sessionId: Int64?, attributes: [String: Any], serviceContainer: ServiceContainer? = nil) -> [String: Any] {

        var properties = NetworkUtil.getEventBasePayload(userId: userId, eventName: eventName, visitorUserAgent: nil, ipAddress: nil, sessionId: sessionId, serviceContainer: serviceContainer)

        properties.d?.event?.props?.setIsCustomEvent(true)
        let visitorProp: [String: Any] = attributes
        properties.d?.visitor?.props = visitorProp
                
        // Use instance logger if available, otherwise static logger
        if let container = serviceContainer, let logger = container.getLoggerService() {
            logger.log(level: .debug,
                      key: "IMPRESSION_FOR_SYNC_VISITOR_PROP",
                      details: ["eventName": eventName,
                                "accountId": String(describing: settings.accountId),
                                "userId": userId ?? ""])
        } else {
            LoggerService.log(level: .debug,
                              key: "IMPRESSION_FOR_SYNC_VISITOR_PROP",
                              details: ["eventName": eventName,
                                        "accountId": String(describing: settings.accountId),
                                        "userId": userId ?? ""])
        }

        
        let payloadDict: [String: Any] = properties.toDictionary()
        let cleanedPayload = removeNullValues(originalMap: payloadDict)
        return cleanedPayload
    }
    
    // Returns the payload data for the messaging event
    static func getMessagingEventPayload(messageType: String, message: String, eventName: String, serviceContainer: ServiceContainer? = nil) -> [String: Any] {
        let stringAccountId: String
        let sdkKey: String
        
        if let container = serviceContainer {
            stringAccountId = "\(container.getAccountId())"
            sdkKey = container.getSdkKey()
        } else {
            // Fallback to static SettingsManager for backward compatibility
        let settingManager = SettingsManager.instance
            stringAccountId = "\(settingManager?.accountId ?? 0)"
            sdkKey = "\(settingManager?.sdkKey ?? "")"
        }
        
        let userId = stringAccountId + "_" + sdkKey
        var properties = NetworkUtil.getEventBasePayload(userId: userId, eventName: eventName, visitorUserAgent: nil, ipAddress: nil, serviceContainer: serviceContainer)
        properties.d?.event?.props?.setProduct(Constants.PRODUCT_NAME)
        
        var data = [String: Any]()
        data["type"] = messageType
        
        var messageContent = [String: Any]()
        messageContent["title"] = message
        messageContent["dateTime"] = Date().currentTimeMillis()
        data["content"] = messageContent
        properties.d?.event?.props?.setData(data)
        
        let payloadDict: [String: Any] = properties.toDictionary()
        let cleanedPayload = removeNullValues(originalMap: payloadDict)
        return cleanedPayload
    }
    

    /**
     * Builds `props.data` for the SDK init event.
     * Only includes `isSDKInitialized` (timings and `initConfig` go on usage stats).
     */
    static func getSDKInitEventData() -> [String: Any] {
        ["isSDKInitialized": true]
    }

    /**
     * Builds `props.data` for the usage-stats event: timings and `initConfig`.
     *
     * - Parameters:
     *   - settingsFetchTime: Time taken to fetch settings in milliseconds.
     *   - sdkInitTime: Time taken to initialize the SDK in milliseconds.
     *   - serviceContainer: ServiceContainer used to read init options for `initConfig`.
     * - Returns: A dictionary for `props.data` containing optional timings and `initConfig`.
     */
    static func getSDKUsageStatsEventData(
        settingsFetchTime: Int64? = nil,
        sdkInitTime: Int64? = nil,
        serviceContainer: ServiceContainer? = nil
    ) -> [String: Any] {
        var data: [String: Any] = [:]
        if let settingsFetchTime = settingsFetchTime {
            data["settingsFetchTime"] = settingsFetchTime
        }
        if let sdkInitTime = sdkInitTime {
            data["sdkInitTime"] = sdkInitTime
        }

        var initConfig = serviceContainer?.getWingifyInitOptions().toInitConfigDictionary() ?? [:]
        data["initConfig"] = initConfig

        return data
    }

    static func getSDKInitEventPayload(eventName: String, serviceContainer: ServiceContainer? = nil) -> [String: Any] {
        // Use ServiceContainer if provided, otherwise fallback to SettingsManager
        let accountId: Int
        let sdkKey: String
        
        if let container = serviceContainer {
            accountId = container.getAccountId()
            sdkKey = container.getSdkKey()
        } else if let settingsManager = SettingsManager.instance {
            accountId = settingsManager.accountId
            sdkKey = settingsManager.sdkKey
        } else {
            return [:] // Return an empty dictionary if neither ServiceContainer nor SettingsManager is available
        }
        
        let uniqueKey = "\(accountId)_\(sdkKey)"
        var properties = NetworkUtil.getEventBasePayload(userId: uniqueKey, eventName: eventName, visitorUserAgent: nil, ipAddress: nil, serviceContainer: serviceContainer)
        
        // Set the required fields as specified
        properties.d?.event?.props?.additionalProperties = [Constants.VWO_FS_ENVIRONMENT: sdkKey]
        properties.d?.event?.props?.product = Constants.PRODUCT_NAME
        
        properties.d?.event?.props?.data = getSDKInitEventData()
        
        // Convert properties to dictionary, removing null values
        let payloadDict = properties.toDictionary()
        let payload = NetworkUtil.removeNullValues(originalMap:payloadDict)
        return payload
    }

    /**
     * Applies panic-mode and force-refresh control signals from a DaCDN HTTP response body.
     *
     * Parses `panicMode` and `forceRefresh` via ``PanicManager/applyResponseControl(responseData:logger:)``,
     * then triggers a forced settings fetch when panic clears or a newer refresh timestamp is received.
     * An empty body is treated as no active control (clears panic when it was latched).
     *
     * A live ``ServiceContainer`` is used when init has already created one. Debug replies during a
     * failed init have no container, so the account id and SDK key select the same ``PanicManager``.
     *
     * - Parameters:
     *   - responseData: Raw UTF-8 response body from the HTTP client.
     *   - serviceContainer: Instance container supplying ``PanicManager`` and the logger.
     *   - accountId: Account used when `serviceContainer` is nil.
     *   - sdkKey: SDK key used when `serviceContainer` is nil.
     */
    static func applyDaCdnControlFromNetworkResponse(
        responseData: String?,
        serviceContainer: ServiceContainer?,
        accountId: Int? = nil,
        sdkKey: String? = nil
    ) {
        let panicManager: PanicManager
        let logger: LoggerService?
        if let container = serviceContainer {
            panicManager = container.panicManager
            logger = container.getLoggerService()
        } else {
            let resolvedAccountId = accountId ?? SettingsManager.instance?.accountId
            let resolvedSdkKey = sdkKey ?? SettingsManager.instance?.sdkKey
            guard let resolvedAccountId, let resolvedSdkKey, !resolvedSdkKey.isEmpty else {
                return
            }
            panicManager = PanicManager.getInstance(accountId: resolvedAccountId, sdkKey: resolvedSdkKey)
            logger = LoggerService.getInstance(accountId: resolvedAccountId, sdkKey: resolvedSdkKey)
                ?? SettingsManager.getInstance(accountId: resolvedAccountId, sdkKey: resolvedSdkKey)?.getLoggerService()
        }
        // Empty body is treated as `{}` inside PanicManager (clears panic when latched).
        let result = panicManager.applyResponseControl(
            responseData: responseData ?? "",
            logger: logger
        )
        if result.shouldTriggerForceRefresh {
            if let container = serviceContainer {
                container.triggerForceRefresh(isRefreshFromPanicClear: result.isRefreshFromPanicClear)
            } else {
                panicManager.triggerForceRefresh(
                    isRefreshFromPanicClear: result.isRefreshFromPanicClear,
                    logger: logger
                )
            }
        }
    }

    static func sendPanicHeartbeat(context: WingifyUserContext, serviceContainer: ServiceContainer?) {
        guard let serviceContainer = serviceContainer else { return }

        DispatchQueue.global(qos: .background).async {
            sendPanicCollectHeartbeatRequest(
                context: context,
                serviceContainer: serviceContainer,
                waitForCompletion: false
            )
        }
    }

    /// Sends a synchronous collector control ping and applies panic / force-refresh from the response.
    /// Used when settings indicate a panic change that must be confirmed before updating the local latch.
    static func sendPanicCollectHeartbeatSync(context: WingifyUserContext, serviceContainer: ServiceContainer?) {
        guard let serviceContainer = serviceContainer else { return }
        sendPanicCollectHeartbeatRequest(
            context: context,
            serviceContainer: serviceContainer,
            waitForCompletion: true
        )
    }

    private static func sendPanicCollectHeartbeatRequest(
        context: WingifyUserContext,
        serviceContainer: ServiceContainer,
        waitForCompletion: Bool
    ) {
        NetworkManager.attachClient()
        let eventName = EventEnum.VWO_COLLECT_CONTROL_PING.rawValue
        serviceContainer.getLoggerService()?.log(
            level: .debug,
            key: "PANIC_HEARTBEAT_SENT",
            details: ["userId": context.id ?? ""]
        )
        let properties = NetworkUtil.getEventsBaseProperties(
            eventName: eventName,
            visitorUserAgent: nil,
            ipAddress: nil,
            serviceContainer: serviceContainer
        )
        let payloadModel = NetworkUtil.getEventBasePayload(
            userId: context.id,
            eventName: eventName,
            visitorUserAgent: nil,
            ipAddress: nil,
            sessionId: context.sessionId,
            serviceContainer: serviceContainer
        )
        let payload = NetworkUtil.removeNullValues(originalMap: payloadModel.toDictionary())
        var request = RequestModel(
            url: UrlService.getBaseUrl(serviceContainer: serviceContainer),
            method: HTTPMethod.post.rawValue,
            path: UrlEnum.events.rawValue,
            query: properties,
            body: payload,
            headers: nil,
            scheme: Constants.HTTPS_PROTOCOL,
            port: serviceContainer.getSettingsManager()?.port ?? 0
        )
        request.accountId = serviceContainer.getAccountId()
        request.sdkKey = serviceContainer.getSdkKey()

        let applyResponse: (ResponseModel) -> Void = { response in
            if response.statusCode == 200 {
                serviceContainer.getLoggerService()?.log(
                    level: .debug,
                    key: "PANIC_HEARTBEAT_RESPONSE_RECEIVED",
                    details: nil
                )
                applyDaCdnControlFromNetworkResponse(
                    responseData: response.data,
                    serviceContainer: serviceContainer
                )
            } else {
                serviceContainer.getLoggerService()?.log(
                    level: .warn,
                    key: "PANIC_HEARTBEAT_FAILED",
                    details: ["statusCode": "\(response.statusCode)"]
                )
            }
        }

        if waitForCompletion {
            let semaphore = DispatchSemaphore(value: 0)
            var syncResponse: ResponseModel?
            NetworkManager.post(request) { response in
                syncResponse = response
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 30)
            if let syncResponse = syncResponse {
                applyResponse(syncResponse)
            }
        } else {
            NetworkManager.post(request, completion: applyResponse)
        }
    }

    
    // Sends a messaging event to DACDN
    static func sendMessagingEvent(properties: [String: String], payload: [String: Any], serviceContainer: ServiceContainer? = nil) {
        // Use ServiceContainer if provided, otherwise fallback to SettingsManager
        let baseUrl: String
        let port: Int
        let accountId: Int?
        let sdkKey: String?
        
        if let container = serviceContainer {
            baseUrl = UrlService.getBaseUrl(for: .post, serviceContainer: container)
            port = container.getSettingsManager()?.port ?? 0
            accountId = container.getAccountId()
            sdkKey = container.getSdkKey()
        } else {
            baseUrl = UrlService.getBaseUrl(for: .post)
            port = SettingsManager.instance?.port ?? 0
            accountId = SettingsManager.instance?.accountId
            sdkKey = SettingsManager.instance?.sdkKey
        }
        
        var request = RequestModel(url: baseUrl,
                                   method: HTTPMethod.post.rawValue,
                                   path: UrlEnum.events.rawValue,
                                   query: properties,
                                   body: payload,
                                   headers: nil,
                                   scheme: Constants.HTTPS_PROTOCOL,
                                   port: port)
        
        // Set account info in request for multi-instance support
        request.accountId = accountId
        request.sdkKey = sdkKey
        
        // Send immediately (do not enqueue in batch) so DaCDN panic/forceRefresh on the response is applied.
        NetworkManager.attachClient()
        NetworkManager.post(request) { result in
            
            if let error = result.errorMessage {
                LoggerService.log(level: .debug, key: "NETWORK_CALL_FAILED", details: ["method": "POST", "err": "\(error)"])
            } else if result.statusCode == 200 {
                // Init / usage-stats responses may carry panicMode / forceRefresh.
                applyDaCdnControlFromNetworkResponse(
                    responseData: result.data,
                    serviceContainer: serviceContainer,
                    accountId: accountId,
                    sdkKey: sdkKey
                )
            }
        }
    }
    
    
    // Sends a messaging event to DACDN
    static func sendGatewayEvent(
        queryParams: [String: String],
        payload: [String: Any],
        eventName: String,
        serviceContainer: ServiceContainer? = nil,
        accountId: Int? = nil,
        sdkKey: String? = nil
    ) {
        // Use ServiceContainer if provided, otherwise the account passed with the event,
        // then the most recently created SettingsManager.
        let settingsManager: SettingsManager?
        if let container = serviceContainer {
            settingsManager = container.getSettingsManager()
        } else if let accountId = accountId, let sdkKey = sdkKey, !sdkKey.isEmpty,
                  let manager = SettingsManager.getInstance(accountId: accountId, sdkKey: sdkKey) {
            settingsManager = manager
        } else {
            settingsManager = SettingsManager.instance
        }
        
        // Get instance-specific base URL
        let baseUrl = UrlService.getBaseUrl(for: .post, serviceContainer: serviceContainer)
        
        // Container account wins. Debug events sent before init has a container pass the account explicitly.
        let resolvedAccountId = serviceContainer?.getAccountId() ?? accountId ?? settingsManager?.accountId
        let resolvedSdkKey = serviceContainer?.getSdkKey() ?? sdkKey ?? settingsManager?.sdkKey
        
        var request = RequestModel(url: baseUrl,
                                   method: HTTPMethod.post.rawValue,
                                   path: UrlEnum.events.rawValue,
                                   query: queryParams,
                                   body: payload,
                                   headers: nil,
                                   scheme: settingsManager?.protocolType ?? "https",
                                   port: settingsManager?.port ?? 0)
        
        request.eventName = eventName
        // Set account info in request for multi-instance support
        request.accountId = resolvedAccountId
        request.sdkKey = resolvedSdkKey
        // Send immediately (do not enqueue in batch) so DaCDN panic/forceRefresh on the response is applied.
        NetworkManager.attachClient()
        NetworkManager.post(request) { result in
            
            if let error = result.errorMessage {
                LoggerService.log(level: .error, key: "NETWORK_CALL_FAILED", details: ["method": "POST", "err": "\(error)"])
            } else if result.statusCode == 200 {
                // Same as sendPostApiRequest: init / usage-stats / debug responses may carry panicMode / forceRefresh.
                applyDaCdnControlFromNetworkResponse(
                    responseData: result.data,
                    serviceContainer: serviceContainer,
                    accountId: resolvedAccountId,
                    sdkKey: resolvedSdkKey
                )
            }
        }
    }
    
    // Sends a POST request to the VWO server
    static func sendPostApiRequest(properties: [String: String], payload: [String: Any], userAgent: String?, ipAddress: String?, campaignInfo: [String: Any]? = nil, serviceContainer: ServiceContainer? = nil) {
        guard serviceContainer?.areNetworkRequestsAllowed != false else {
            return
        }

        NetworkManager.attachClient()
        
        let headers = createHeaders(userAgent: userAgent, ipAddress: ipAddress)
        
        // Use ServiceContainer if provided, otherwise fallback to SettingsManager
        let baseUrl: String
        let port: Int
        let accountId: Int?
        let sdkKey: String?
        
        if let container = serviceContainer {
            baseUrl = UrlService.getBaseUrl(for: .post, serviceContainer: container)
            port = container.getSettingsManager()?.port ?? 0
            accountId = container.getAccountId()
            sdkKey = container.getSdkKey()
        } else {
            baseUrl = UrlService.getBaseUrl(for: .post)
            port = SettingsManager.instance?.port ?? 0
            accountId = SettingsManager.instance?.accountId
            sdkKey = SettingsManager.instance?.sdkKey
        }
    
        var request = RequestModel(url: baseUrl, method: HTTPMethod.post.rawValue, path: UrlEnum.events.rawValue, query: properties, body: payload, headers: headers, scheme: Constants.HTTPS_PROTOCOL, port: port)
        
        request.campaignInfo = campaignInfo
        // Set account info in request for multi-instance support
        request.accountId = accountId
        request.sdkKey = sdkKey
        request.deferImmediateBatchUpload = serviceContainer?.deferImmediateBatchUpload ?? false
        
        NetworkManager.postAsync(request, serviceContainer: serviceContainer) { result in
            if result.errorMessage != nil || result.statusCode != 200 {
                LoggerService.log(level: .debug, key: "NETWORK_CALL_FAILED", details: ["method": "POST", "err": "\(result.errorMessage ?? "")"])
            } else {
                applyDaCdnControlFromNetworkResponse(
                    responseData: result.data,
                    serviceContainer: serviceContainer,
                    accountId: accountId,
                    sdkKey: sdkKey
                )
                UsageStatsUtil.shared.saveUsageStatsInStorage()
            }
        }
    }
    
    /// Constructs the payload for an SDK usage statistics event.
    ///
    /// This function generates a dictionary representing the data payload that will be sent
    /// to track SDK usage. It incorporates essential information such as the
    /// event type, account identifiers, and collected usage statistics.
    /// `props.data` includes timings and `initConfig` (not `isSDKInitialized`).
    ///
    /// - Parameters:
    ///   - event: The type of SDK usage event being tracked (enum `EventEnum`).
    ///   - usageStatsAccountId: The account ID specifically designated for tracking usage statistics.
    ///                          This might be different from the main VWO account ID.
    ///   - settingsFetchTime: Time taken to fetch settings in milliseconds.
    ///   - sdkInitTime: Time taken to initialize the SDK in milliseconds.
    ///   - serviceContainer: ServiceContainer for account context and init options.
    /// - Returns: A dictionary containing the non-nil key-value pairs representing the payload
    ///            for the SDK usage statistics event. This dictionary is ready to be serialized
    ///            (e.g., to JSON) and sent to the server.
    static func getSDKUsageStatsEventPayload(
        event: EventEnum,
        usageStatsAccountId: Int,
        settingsFetchTime: Int64? = nil,
        sdkInitTime: Int64? = nil,
        serviceContainer: ServiceContainer? = nil
    ) -> [String: Any] {
        let accountId: Int
        let sdkKey: String
        if let container = serviceContainer {
            accountId = container.getAccountId()
            sdkKey = container.getSdkKey()
        } else if let settingsManager = SettingsManager.instance {
            accountId = settingsManager.accountId
            sdkKey = settingsManager.sdkKey
        } else {
            return [:]
        }
       
        let userId = "\(accountId)_\(sdkKey)"
        
        var properties = NetworkUtil.getEventBasePayload(
            userId: userId,
            eventName: event.rawValue,
            visitorUserAgent: nil,
            ipAddress: nil,
            isUsageStatsEvent: true,
            usageStatsAccountId: usageStatsAccountId,
            serviceContainer: serviceContainer
        )
        
        properties.d?.event?.props?.product = Constants.PRODUCT_NAME

        let data = getSDKUsageStatsEventData(
            settingsFetchTime: settingsFetchTime,
            sdkInitTime: sdkInitTime,
            serviceContainer: serviceContainer
        )
        if !data.isEmpty {
            properties.d?.event?.props?.data = data
        }
       
        let stats = UsageStatsUtil.shared.getUsageStatsDict()
        let cleanedStats = UsageStatsUtil.shared.removeFalseValues(dict: stats)
        if !cleanedStats.isEmpty {
            properties.d?.event?.props?.vwoMeta = cleanedStats
        }
                    
        let payloadDict = properties.toDictionary()
        let payload = NetworkUtil.removeNullValues(originalMap:payloadDict)
        
        return payload
    }
    
    /// Returns the payload data for the debugger event.
    /// - Parameters:
    ///   - eventProps: The properties for the debugger event.
    ///   - serviceContainer: Optional ServiceContainer to use for account-specific context (for multi-instance support).
    /// - Returns: A dictionary containing the payload data.
    static func getDebuggerEventPayload(eventProps: [String: Any] = [:], serviceContainer: ServiceContainer? = nil) -> [String: Any] {
        // Use ServiceContainer if provided, otherwise fallback to SettingsManager.instance
        let accountId: Int
        let sdkKey: String
        
        if let container = serviceContainer {
            accountId = container.getAccountId()
            sdkKey = container.getSdkKey()
        } else if let settingsManager = SettingsManager.instance {
            accountId = settingsManager.accountId
            sdkKey = settingsManager.sdkKey
        } else {
            return [:] // Return an empty dictionary if neither ServiceContainer nor SettingsManager is available
        }
        
        var userId: String
        var shouldGenerateUUID = true

        if let uuid = eventProps["uuid"] as? String {
            userId = uuid
            shouldGenerateUUID = false
        } else {
            userId = "\(accountId)_\(sdkKey)"
        }

        // Generate base payload
        var properties = NetworkUtil.getEventBasePayload(userId: userId, eventName: EventEnum.VWO_DEBUGGER_EVENT.rawValue, visitorUserAgent: nil, ipAddress: nil, shouldGenerateUUID: shouldGenerateUUID, serviceContainer: serviceContainer)

      

        if !shouldGenerateUUID, let uuid = eventProps["uuid"] {
            properties.d?.visId = String(describing: uuid)
        }
        
        // Optional session ID
        if let sessionId = eventProps["sId"] as? Int64 {
            properties.d?.sessionId = sessionId
        }

        properties.d?.event?.props = Props()
        var vwoMeta: [String: Any] = eventProps
        vwoMeta["a"] = accountId
        vwoMeta["product"] = Constants.PRODUCT_NAME
        vwoMeta["sn"] = SDKMetaUtil.name
        vwoMeta["sv"] = SDKMetaUtil.version
        vwoMeta["eventId"] = UUIDUtils.getRandomUUID(sdkKey: sdkKey)

        properties.d?.event?.props?.vwoMeta = vwoMeta
        
        let payloadDict = properties.toDictionary()
        let payload = NetworkUtil.removeNullValues(originalMap:payloadDict)
        
        return payload
    }
    
   
   



}
