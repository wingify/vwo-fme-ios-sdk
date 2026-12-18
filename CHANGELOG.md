# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.80.0] - 2026-12-11

### Added

- Panic mode: VWO can turn on an emergency safeguard from the server. While it is on, feature flags are treated as off so apps avoid exposing rollouts until VWO clears the condition. The SDK keeps checking until normal flag behavior can resume.
- Force refresh: VWO can ask the SDK to reload the latest settings immediately instead of only on the next poll or cache expiry, so feature and rollout configuration can update sooner when needed.

## [1.75.0] - 2026-12-11

### Added

- Added `hasConsented` on `WingifyUserContext` / `VWOUserContext` (default `true` for backward compatibility). When `false`, the SDK is no-op for that user only: no flag decision, feature flag disabled, variables return defaults, and no user events are sent to the backend. Internal events (init, usageStats, debug) are unaffected.
```swift
let userContext = WingifyUserContext(
    id: "user_123",
    customVariables: [:],
    hasConsented: false
)
```

## [1.72.0] - 2026-12-09

### Added

- Added `getSettingsJSON()`, which returns a read-only JSON copy of the settings the SDK is currently using. It is available after initialize and is refreshed on every poll, so apps can inspect flag rules (for example, to tell whether a flag is on for everyone). The SDK key, bucketing salts, sampling configuration, usage-stats account id, and SDK metadata are left out of the copy.

## [1.71.1] - 2026-12-04

### Fixed

- App-version targeting now uses the host app version.

## [1.71.0] - 2026-11-06

### Added

- Added a wrapper for the AB Tasty SDK. After initialize, `getFeatureKeys()` returns the feature keys from the current settings, and `getEventKeys()` returns the trackable event identifiers from feature and holdout metrics.

## [1.70.0] - 2026-10-28

### Added

- You can now get several feature flag results at once without reporting that the user saw them. This is useful when you want to check the flags first and decide later whether to show them.
- You can later report that the user saw a flag, after you have already fetched its result. Calling this more than once is safe — it is only reported the first time.
- You can now get results for several feature flags in a single request, instead of checking them one by one.
- Returns a simple collection of flag results that you can look up by feature name.


```swift
let userContext = VWOUserContext(id: "user_123", customVariables: ["key": "value"])

// Evaluate specific flags. Pass nil or [] for flagNames to evaluate every flag from settings.
VWOFme.getFlags(
    flagNames: ["feature_flag_1", "feature_flag_2"],
    context: userContext,
) { flagCollection in
    let flag = flagCollection.get("feature_flag_1")
    let isEnabled = flag.isEnabled()
    let variable = flag.getVariable(key: "feature_flag_variable", defaultValue: "default-value")

    flagCollection.forEach { featureKey, featureFlag in
        print(featureKey, featureFlag.isEnabled())
    }
}

```

## [1.68.0] - 2026-10-27

### Fixed

- Request user-agent strings now use a standard product/version form, for example `VWO_FME iOS/1.67.2 (iPhone; 18.2)`. The product name and SDK version are separated so they can be parsed, and the device model and OS version stay in the comment, separated by a semicolon.

## [1.67.1] - 2026-10-14

### Fixed

- Event payloads keep string values as strings when the app also uses Apple's DeclaredAgeRange API on iOS 26.2. Those strings were previously uploaded as error objects (`domain`, `code`, `localizedDescription`), so the server stored the wrong event data. Existing payload shapes are unchanged.

## [1.66.0] - 2026-10-12

### Added

- Local pre-segmentation for operating system and device type (mobile, tablet, tv, desktop, watch). `os` and `device_type` are evaluated on-device and no longer flag a gateway fetch; leftover `browser_string`/`device` OR criteria still use the gateway user-agent parser.

## [1.65.1] - 2026-09-04

### Fixed

- The SDK now reads settings more safely: valid campaigns and features continue to work even if one item in the settings has unexpected data (for example, a missing/empty JSON value).

## [1.65.0] - 2026-08-24

### Added

- Added support for sending initConfig to app dashboard via the usageStats event.

## [1.62.0] - 2026-08-10

### Added

- The SDK now sends Sampled internal usage and debug events to Wingify servers to reduce unnecessary network traffic.

## [1.57.0] - 2026-08-07
### Fixed

- Integration callback is now invoked on every API evaluation call, including when variation/decision is served from local storage.

### Improved

- Optimized event batching so `batchMinSize` and `batchUploadTimeInterval` are applied reliably during SDK initialization, including in multi-instance setups.

### Added

-  Added support for custom bucketing to ensure the same decision is returned consistently for the same user context across evaluations.
```swift
let customVariables: [String : Any] = ["key_1": 2, "key_2": 0]
let userContext = VWOUserContext(
    id: "user_123",
    customVariables: customVariables,
    bucketingSeed: "stable-seed-123"
)
```

## Changed

Updated gateway user details request context handling to include ipAddress only when gateway configuration is present in WingifyInitOptions.

## [1.56.0] - 2026-07-15

### Improved

- Improved SDK stability so that low device storage no longer causes the app to crash on startup. The SDK now continues to work safely in such cases.

## [1.55.0] - 2026-06-26

### Added

- **User tracking for `getFlag`** — the SDK now tracks users when a feature flag is evaluated, even if the user is not added to a campaign.
- Works for both fresh evaluations and cached (stored) flag decisions.

## [1.50.0] - 2026-05-29

This release introduces **Wingify** as the primary SDK branding and package namespace, while keeping existing **VWO** integrations fully supported.

### Added

- **Wingify public API** - use `WingifyFme`, `WingifyInitOptions`, and `WingifyUserContext` from `Wingify_FME` as the recommended entry point for new integrations.

```swift
import Wingify_FME

let options = WingifyInitOptions(
    sdkKey: "32-alpha-numeric-sdk-key",
    accountId: 123456
)

WingifyFme.initialize(options: options) { result in
    switch result {
    case .success:
        let context = WingifyUserContext(id: "user-123")
        let flag = WingifyFme.getFlag(featureKey: "feature-key", context: context)
        _ = flag?.isEnabled()
    case .failure(let error):
        print(error.localizedDescription)
    }
}
```

### Changed

- The SDK now provides Wingify-branded APIs and package import (`Wingify_FME`) for new integrations.
- Log messages and documentation have been updated to reflect Wingify branding.
- **No breaking changes for existing integrations** - server event names, payload keys, and runtime behavior remain compatible with the VWO platform.

### Deprecated

The following **VWO** symbols are deprecated but **continue to work without modification**:

| Deprecated (still supported) | Use instead |
|---|---|
| `VWOFme` | `WingifyFme` |
| `VWOInitOptions` | `WingifyInitOptions` |
| `VWOUserContext` | `WingifyUserContext` |
| `VWOStorageConnector` | `WingifyStorageConnector` |

Existing code does not need to change immediately. We recommend adopting the Wingify API for new projects and migrating when convenient:

```swift
// Still supported - no action required today
import VWO_FME

let options = VWOInitOptions(
    sdkKey: "32-alpha-numeric-sdk-key",
    accountId: 123456
)

VWOFme.initialize(options: options) { result in
    switch result {
    case .success:
        let context = VWOUserContext(id: "user-123")
        _ = VWOFme.getFlag(featureKey: "feature-key", context: context)
    case .failure(let error):
        print(error.localizedDescription)
    }
}
```

**Migration tip:** Replace `VWOFme` -> `WingifyFme`, `VWOInitOptions` -> `WingifyInitOptions`, and `VWOUserContext` -> `WingifyUserContext`, and update imports from `VWO_FME` to `Wingify_FME`. Method signatures and SDK behavior are unchanged.

## [1.17.2] - 2026-05-18

## Changed

Updated gateway user details request context handling to include ipAddress only when gateway configuration is present in VWOInitOptions.

## [1.17.1] - 2026-05-115

### Added

Fetch settings parallelly even when cache is not expired

## [1.17.0] - 2026-04-28

### Added

- Introduced holdout group support for feature flags and events, including holdout settings in the configuration, SDK-side holdout evaluation, and exclusion of users in holdout groups from feature rollouts and experiments.


## [1.16.0] - 2026-03-16

### Fixed

- Stability and performance improvements: Enhanced Core Data handling for more reliable store initialization and improved thread-safety in concurrent network.

## [1.15.0] - 2026-03-12

### Added

- Added support for cachedDecisionExpiryTime, allowing cached flag decisions to automatically expire and be cleared after the configured time interval.

```swift
// Decisions expire after 60 seconds (60_000 ms); re-evaluation happens on the next getFlag call
 let options = VWOInitOptions(sdkKey: SDK_KEY, accountId: ACCOUNT_ID, cachedDecisionExpiryTime: 60000)
```

## [1.14.1] - 2026-03-10

### Fixed

- Optimize network monitoring and event synchronization

## [1.14.0] - 2026-02-03

### Added

- Refactored the SDK to provide support for multiple instances. Previously, the SDK was singleton-based, which caused state to be shared across multiple SDK instances. Now, you can create any number of SDK instances, each with its own isolated utils, services, and associated state.

```swift
import VWO_FME

// Initialize first instance
let options1 = VWOInitOptions(
    sdkKey: "first_sdk_key",
    accountId: 123456,
    logLevel: .info,
    logPrefix: "Instance1",
    batchUploadTimeInterval: 60000  // 1 minute
)

VWOFme.initialize(options: options1) { result in
    switch result {
    case .success:
        print("First instance initialized")

        let userContext1 = VWOUserContext(id: "user_123")
        VWOFme.getFlag(featureKey: "feature_1", context: userContext1) { flag in
            // Use flag from first instance
        }
    case .failure(let error):
        print("First instance initialization failed: \(error)")
    }
}

// Initialize second instance with different configuration
let options2 = VWOInitOptions(
    sdkKey: "second_sdk_key",
    accountId: 789012,
    logLevel: .debug,
    logPrefix: "Instance2",
    batchUploadTimeInterval: 120000  // 2 minutes
)

VWOFme.initialize(options: options2) { result in
    switch result {
    case .success:
        print("Second instance initialized")

        let userContext2 = VWOUserContext(id: "user_456")
        VWOFme.getFlag(featureKey: "feature_2", context: userContext2) { flag in
            // Use flag from second instance
        }
    case .failure(let error):
        print("Second instance initialization failed: \(error)")
    }
}
```

Each SDK instance maintains its own:

- Settings and configuration
- Services (storage, logger, network layer, etc.)
- Utils and helper functions
- State and cached data

This ensures complete isolation between instances, allowing you to safely use multiple VWO accounts or environments in the same application without any interference.


### Fixed

- Prevent API call retries when invalid credentials are provided.

## [1.13.0] - 2025-11-27

### Added

- Enhanced Logging capabilities at VWO by sending `vwo_sdkDebug` event with additional debug properties.


## [1.12.1] - 2025-11-12

### Fixed

- Fixed issue where `getVariable()` and `getVariables()` returned fallback/empty values when fetching user data from storage for rollout rule.

## [1.12.0] - 2025-09-30


### Added

- Introducing alias ID support - associate original user ID with it's temporary ID for easier identity management and better reporting.


## [1.11.1] - 2025-09-21

### Fixed

- Added support for multiple VWO FME initialization with proper concurrency handling to prevent crashes.

## [1.11.0] - 2025-09-10

### Added

- Smarter Segmentation: Attribute Support for Pre/Post Custom Variables

## [1.10.0] - 2025-09-01

### Added

- Sends usage statistics to VWO servers automatically during SDK initialization
- Added compatibility with Objective-C projects.


## [1.9.1] - 2025-08-22

### Added

- Update UserAgent to support Device Type.


## [1.9.0] - 2025-08-06

### Added

- Added support for sending a one-time SDK initialization event to VWO server as part of health-check milestones.


## [1.8.2] - 2025-07-25

### Added

- Send the SDK name and version in the events and batching call to VWO as query parameters.


## [1.8.1] - 2025-07-24

### Added

- Added the SDK name and version in the settings call to VWO as query parameters.


## [1.8.0] - 2025-07-16

### Added

- Added support for using custom storage instead of built-in App storage.

```swift
   import VWO_FME

    let options = VWOInitOptions(sdkKey: SDK_KEY,
                             accountId: ACCOUNT_ID,
                             gatewayService: ["url": "REPLACE_WITH_GATEWAY_URL"],
                             cachedSettingsExpiryTime: 10 * 60 * 1000, // in milliseconds
                             pollInterval: nil,
                             storage: CustomStorage.shared)

    VWOFme.initialize(options: options) { result in
        switch result {
            case .success(let message):
                print("VWO init success")

            case .failure(let error):
                print("VWO init failed")
        }
    }

    class CustomStorage : VWOStorageConnector {

        static let shared = CustomStorage()
        private init() {}

        func set(_ value: Any?, forKey key: String) {
            // Use key and value to store
        }

        func getData(forKey key: String) -> Data? {
            // Use key to retrieve data
        }

    }
```

## [1.7.1] - 2025-07-11

### Added

- Support to use Device ID if `context.id` is not available

```swift
   let userContext = VWOUserContext(customVariables: customVariables, shouldUseDeviceIdAsUserId: true)
```

## [1.7.0] - 2025-06-12

### Added

- Platform support for `tvOS`, `macOS`, and `watchOS`.

## [1.6.1] - 2025-06-03

### Added

- Expanded test coverage.

## [1.6.0] - 2025-05-09

### Added

- Enhanced tracking and collection of usage statistics for SDK features and configurations, providing valuable insights for analytics.
- Added comprehensive test cases for core SDK functionalities.

### Changed

- Renamed `VWOContext` to `VWOUserContext` for improved clarity and consistency across other SDKs.

### Fixed

- Fixed schema validation error that occurred when no feature flags were configured or in running state in the VWO application.
- Fix for segmentation operators to handle mixed-type comparisons.

## [1.5.0] - 2025-03-11

### Added

- Added support to use DACDN as a substitute for the Gateway Service.


## [1.4.1] - 2025-03-10

### Added

- Added LogTransport protocol, it serves as a bridge to capture and redirect log messages from the native SDK to external systems.
- Added support for uploading error messages to VWO.


## [1.4.0] - 2025-02-14

### Added

- Added support for custom salt values in campaign rules to ensure consistent user bucketing across different campaigns. This allows multiple campaigns to share the same salt value, resulting in users being assigned to the same variations across those campaigns. Salt for a campaign can be configured inside VWO application only when the campaign is in the draft state.
- Support for sending multiple attributes at once.

```swift
    let attributeName1 = "attribute-name-string"
    let attributeValue1 = "attribute-value-text"
    let attributeName2 = "attribute-name-float"
    let attributeValue2 = 7.0
    let attributeDict: [String: Any] = [attributeName1: attributeValue1,
                                        attributeName2: attributeValue2]
    VWOFme.setAttribute(attributes: [attributeDict], context: userContext)
```

- Support for configuring SDK when linking with VWO Mobile Insights SDK. This can be configured by setting session data received via callback from Mobile Insights SDK via FmeConfig.

```swift
    //The `VWOSessionCallback` protocol in Mobile Insights SDK includes a callback method to provide session information
     func vwoScreenCaptureSessionDidUpdate(data: [String : Any]) {
         FmeConfig.setSessionData(data)
     }
```


## [1.3.1] - 2025-02-11

### Fixed

- Fix for crash during SDK initialization when loading model from bundle via Cocoapods.


## [1.3.0] - 2025-01-10

### Added

- Added support for storing impression events while the device is offline, ensuring no data loss. These events are batched and seamlessly synchronized with VWO servers once the device reconnects to the internet.
- Online event batching, allowing synchronization of impression events while the device is online. This feature can be configured by setting either the minimum batch size or the batch upload time interval during SDK initialization.


## [1.2.0] - 2024-12-20

### Added

- Support for passing SDK name and version for hybrid SDKs i.e. React Native & Flutter SDKs


## [1.1.0] - 2024-11-08

### Added

- Added support for Personalise rules within Mutually Exclusive Groups.
- Storage support: Built in storage capabilities to manage feature and variation data and preventing changes in variations upon each initialization.
- Settings cache: Cached settings will be used till it expires. Client can set the expiry time of cache.
- Added SPM support.

```swift
import VWO_FME

let options = VWOInitOptions(sdkKey: SDK_KEY,
                             accountId: ACCOUNT_ID,
                             gatewayService: ["url": "REPLACE_WITH_GATEWAY_URL"],
                             cachedSettingsExpiryTime: 10 * 60 * 1000) // in milliseconds

VWOFme.initialize(options: options) { result in
    switch result {
        case .success(let message):
            print("VWO init success")

        case .failure(let error):
            print("VWO init failed")
    }
}
```

## [1.0.0] - 2024-10-15

### Added

- Added integration support with [VWO Gateway Service](https://hub.docker.com/r/wingifysoftware/vwo-fme-gateway-service)

```swift
import VWO_FME

let options = VWOInitOptions(sdkKey: sdkKey, accountId: accountId, gatewayService: ["url": "REPLACE_WITH_GATEWAY_URL"])

VWOFme.initialize(options: options) { result in
    switch result {
        case .success(let message):
            print("VWO init success")

        case .failure(let error):
            print("VWO init failed")
    }
}

let userContext = VWOContext(
    id: USER_ID,
    ipAddress: "1.2.3.4", // pass actual IP Address
    userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 14_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148" // pass actual user agent
)

let featureFlagObj = VWOFme.getFlag(featureKey: FEATURE_KEY, context: userContext)
```

## [0.1.0] - 2024-09-26

### Added

- First release of VWO Feature Management and Experimentation capabilities

    ```swift
    import VWO_FME

    // Initialize VWO SDK with your SDK_KEY and ACCOUNT_ID
    let options = VWOInitOptions(sdkKey: SDK_KEY, accountId: ACCOUNT_ID)

    VWOFme.initialize(options: options) { result in
        switch result {
            case .success(let message):
                print("VWO init success")

                // for targeting conditions
                let customVariables: [String : Any] = ["key_1": 2, "key_2": 0]
                // Create VWOContext object
                let userContext = VWOContext(id: "unique_user_id", customVariables: customVariables)

                // Get the GetFlag object for the feature key and context
                let featureFlagObj = VWOFme.getFlag(featureKey: "feature_flag_name", context: userContext)

                // Check if flag is enabled
                let isFlagEnabled = featureFlagObj?.isEnabled()

                // Get the variable value for the given variable key and default value
                let variable1 = featureFlagObj?.getVariable(key: "feature_flag_variable1", defaultValue: "default-value1")

                // Track the event for the given event name and context
                let eventProperties: [String: Any] = ["cart_value":"999"]
                VWOFme.trackEvent(eventName: "vwo_event_name", context: userContext, eventProperties: eventProperties)

                // Send attributes data
                let attributeName = "attribute-name"
                let attributeValue = "attribute-value"
                VWOFme.setAttribute(attributeKey: attributeName , attributeValue: attributeValue, context: userContext)


            case .failure(let error):
                break
        }
    }
    ```
