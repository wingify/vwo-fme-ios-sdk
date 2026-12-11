# VWO Feature Management and Experimentation SDK for iOS

[![pod version](https://img.shields.io/cocoapods/v/VWO-FME?style=for-the-badge&color=grey)](https://github.com/wingify/vwo-fme-ios-sdk)
[![License](https://img.shields.io/github/license/wingify/vwo-fme-ios-sdk?style=for-the-badge&color=blue)](http://www.apache.org/licenses/LICENSE-2.0)

[![CI](https://img.shields.io/github/actions/workflow/status/wingify/vwo-fme-ios-sdk/main.yml?style=for-the-badge&logo=github)](https://github.com/wingify/vwo-fme-ios-sdk/actions?query=workflow%3ACI)

## Overview

The **VWO Feature Management and Experimentation SDK** (VWO FME iOS SDK) enables developers to integrate feature flagging and experimentation into their applications across Apple platforms. This SDK provides full control over feature rollout, A/B testing, and event tracking, allowing teams to manage features dynamically and gain insights into user behavior.


## Supported Platforms

The SDK is compatible with the following Apple platforms and minimum OS versions:

- iOS 12.0 and later
- watchOS 7.0 and later
- tvOS 12.0 and later
- macOS 10.14 and later


## Installation

### CocoaPods


VWO FME is available through [CocoaPods](http://cocoapods.org).

To install
it, simply add the following line to your Podfile:

```bash
pod 'VWO-FME'
```

And then run:
```bash
pod install
```

### Swift Package Manager

To install VWO FME using [Swift Package Manager](https://github.com/swiftlang/swift-package-manager) you can follow the [tutorial published by Apple](https://developer.apple.com/documentation/xcode/adding-package-dependencies-to-your-app) using the URL for the VWO FME repo with the current version:

1. In Xcode, select “File” → “Add Package Dependencies...”
1. Enter https://github.com/wingify/vwo-fme-ios-sdk
1. Add package


## Basic Usage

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
            // Create VWOUserContext object
            let userContext = VWOUserContext(id: "unique_user_id", customVariables: customVariables)
            
            //Or 
            // if you want to configure DeviceID
            let userContext = VWOUserContext(shouldUseDeviceIdAsUserId: true, customVariables: customVariables)

            // Get the GetFlag object for the feature key and context
            VWOFme.getFlag(featureKey: "feature_flag_name", context: userContext, completion: { featureFlagObj in
                // Check if flag is enabled
                let isFlagEnabled = featureFlagObj.isEnabled()
                            
                // Get the variable value for the given variable key and default value
                let variable1 = featureFlagObj.getVariable(key: "feature_flag_variable", defaultValue: "default-value")
            })

            // Track the event for the given event name and context
            let eventProperties: [String: Any] = ["cart_value":"999"]
            VWOFme.trackEvent(eventName: "vwo_event_name", context: userContext, eventProperties: eventProperties)

            // Send attributes data
            let attributeName1 = "attribute-name-string"
            let attributeValue1 = "attribute-value-text"
            let attributeName2 = "attribute-name-float"
            let attributeValue2 = 7.0

            let attributeDict: [String: Any] = [attributeName1: attributeValue1,
                                                attributeName2: attributeValue2]

            VWOFme.setAttribute(attributes: attributeDict, context: userContext)



        case .failure(let error):
            break
    }
}
```

## Advanced Configuration Options
To customize the SDK further, additional parameters can be passed to the `VWOInitOptions` initializer. Here’s a table describing each option:

| **Parameter**                | **Description**                                                                                                                                             | **Required** | **Type** | **Example**                     |
| ---------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------ | -------- | ------------------------------- |
| `accountId`                  | VWO Account ID for authentication.                                                                                                                          | Yes          | Int      | `123456`                        |
| `sdkKey`                     | SDK key corresponding to the specific environment to initialize the VWO SDK Client. You can get this key from VWO Application.                              | Yes          | String   | `"32-alpha-numeric-sdk-key"`    |
| `logLevel`                   | The level of logging to be used.                                                                                                                            | No           | Enum     | `.error`                        |
| `logPrefix`                  | A prefix to be added to log messages.                                                                                                                        | No           | String   | `"VWO"`                         |
| `pollInterval`               | Time interval for fetching updates from VWO servers (in milliseconds).                                                                                      | No           | Int64    | `60000`                         |
| `integrations`               | Callback for integrations.                                                                                                                                  | No           | IntegrationCallback | See [Integrations](#integrations) section |
| `cachedSettingsExpiryTime`   | Expiry time for cached settings in milliseconds.                                                                                                            | No           | Int64    | `3600000`                       |
| `cachedDecisionExpiryTime`   | Expiry time for cached Get Flag decisions in milliseconds. When set to a value > 0, stored decisions are re-evaluated after this duration. Use `0` (default) for decisions to remain valid indefinitely. | No           | Int64    | `60000`                         |
| `batchMinSize`               | Minimum size of batch to upload.                                                                                                                            | No           | Int      | `10`                            |
| `batchUploadTimeInterval`    | Batch upload time interval in milliseconds.                                                                                                                 | No           | Int64    | `300000`                        |
| `logTransport`               | Custom log transport for handling log messages.                                                                                                             | No           | LogTransport  | See [LogTransport](#logtransport) section |

Refer to the [official VWO documentation](https://developers.vwo.com/v2/docs/fme-ios-install) for additional parameter details.

### Multi-Instance Support

The VWO FME iOS SDK supports initializing and managing multiple SDK instances simultaneously. This is particularly useful when you need to work with different VWO accounts, environments, or configurations within the same application.

#### Use Cases

- **Multiple Accounts**: Managing feature flags from different VWO accounts in the same app
- **Environment Separation**: Using different SDK keys for development, staging, and production environments
- **Independent Configuration**: Each instance can have its own batch upload settings, polling intervals, and logging configurations
- **Isolated Data**: Each instance maintains its own event storage, settings cache, and user data

#### Initializing Multiple Instances

Each instance is identified by a unique combination of `accountId` and `sdkKey`. You can initialize multiple instances as follows:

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

#### Getting an Instance

After initialization, you can retrieve a specific VWOFme instance using the `getInstance()` method:

```swift
// Get a specific instance by accountId and sdkKey
if let vwoInstance = VWOFme.getInstance(accountId: 123456, sdkKey: "first_sdk_key") {
    // Use the instance for operations
    let userContext = VWOUserContext(id: "user_123")
    
    // Instance-specific operations
    vwoInstance.getFlag(featureKey: "feature_1", context: userContext) { flag in
        // Handle flag
    }
    
    vwoInstance.trackEvent(eventName: "event_name", context: userContext)
    vwoInstance.setAttribute(attributes: ["key": "value"], context: userContext)
} else {
    print("Instance not found. Make sure it has been initialized first.")
}
```

**Note**: The `getInstance()` method returns `nil` if the instance hasn't been initialized yet. Always check for `nil` before using the instance.

#### Using Instance vs Static Methods

The SDK provides two ways to perform operations:

**1. Static Methods (Backward Compatible)**
```swift
// Uses the default (most recently initialized) instance
VWOFme.getFlag(featureKey: "feature_1", context: userContext) { flag in
    // Handle flag
}
```

**2. Instance Methods (Recommended for Multi-Instance)**
```swift
// Get the specific instance first
if let vwoInstance = VWOFme.getInstance(accountId: 123456, sdkKey: "first_sdk_key") {
    // Use instance methods for guaranteed instance-specific behavior
    vwoInstance.getFlag(featureKey: "feature_1", context: userContext) { flag in
        // Handle flag
    }
}
```

**Recommendation**: When working with multiple instances, always use `getInstance()` to retrieve the specific instance and then use instance methods. This ensures operations are performed on the correct instance.

#### Instance Isolation

Each instance maintains complete isolation:

- **Storage**: Settings, events, and user data are stored separately per instance
- **Network Requests**: All API calls include the correct account information
- **Batch Processing**: Each instance has its own batch upload timer and event queue
- **Logging**: Instance-specific log prefixes help identify which instance generated each log


#### Important Notes

- Each instance must have a unique combination of `accountId` and `sdkKey`
- All operations automatically route to the correct instance based on account information
- Logs include instance prefixes (e.g., "Instance1:", "Instance2:") for easy identification
- Gateway service configuration is instance-specific when provided


### User Context

The `context` object uniquely identifies users and is crucial for consistent feature rollouts. A typical `context` includes an `id` for identifying the user. It can also include other attributes that can be used for targeting and segmentation, such as `customVariables`.

#### Parameters Table

The following table explains all the parameters in the `context` object:

| **Parameter**              | **Description**                                                                                             | **Required** | **Type**     | **Example**                                |
| -------------------------- | ----------------------------------------------------------------------------------------------------------- | ------------ | ------------ | ------------------------------------------ |
| `id`                       | Unique identifier for the user.                                                                            | Yes          | String       | `"unique_user_id"`                         |
| `customVariables`          | Custom attributes for targeting.                                                                           | No           | Dictionary   | `["key_1": 2, "key_2": 0]`                 |
| `shouldUseDeviceIdAsUserId` | Use device ID as user ID when user ID is not provided.                                                   | No           | Boolean      | `true`                                     |
| `bucketingSeed`            | Optional custom seed for variation bucketing. When set and non-empty, it is used **instead of** `id` for consistent variation assignment (e.g. cross-platform or alias-stable IDs). | No           | String       | `"stable-seed-123"`                        |
| `hasConsented`             | Whether the user has consented to data being sent to VWO. When `false`, the SDK is no-op for that user (no decision, flag disabled, default variables, no user events). Defaults to `true`. | No           | Boolean      | `true`                                     |


#### Example

```swift
let customVariables: [String : Any] = ["key_1": 2, "key_2": 0]
let userContext = VWOUserContext(
    id: "unique_user_id",
    customVariables: customVariables,
    ipAddress: "1.2.3.4",
    hasConsented: true
)

// Or update consent later (e.g. after a CMP choice):
userContext.hasConsented = false
```

#### Using a Custom Bucketing Seed

When you want variation assignment to be driven by a stable seed (for example, a CRM ID or a cross-platform identifier) instead of the user ID, you can pass a `bucketingSeed`:

```swift
let customVariables: [String : Any] = ["key_1": 2, "key_2": 0]

// Bucketing is now based on "stable-seed-123" instead of "user_123"
let userContext = VWOUserContext(
    id: "user_123",
    customVariables: customVariables,
    bucketingSeed: "stable-seed-123"
)

// Behaviour:
// - Same bucketingSeed across different user IDs -> same variation allocation
// - Same user ID with different bucketingSeed values -> different variation allocations
```

#### Device ID Configuration

The SDK supports automatic device ID generation when a user ID is not provided. This feature helps maintain consistent user identification across app sessions.

##### Enable Device ID

To enable device ID generation, set the `shouldUseDeviceIdAsUserId` property in your `VWOUserContext`:

##### How It Works

- User ID Priority: If a user ID is provided, it takes precedence over device ID
- Device ID Fallback: When no user ID is available and `shouldUseDeviceIdAsUserId` is enabled, the SDK generates a persistent device ID
- Persistent: Device IDs remain consistent across app uninstalls/reinstalls but may change on factory resets

#### Example 

```swift
let customVariables: [String : Any] = ["key_1": 2, "key_2": 0]
let userContext = VWOUserContext(shouldUseDeviceIdAsUserId: true, customVariables: customVariables )
```

##### Error Handling

If neither a user ID is provided nor device ID is enabled, the SDK will log an error.

This feature is particularly useful for anonymous users or scenarios where explicit user identification is not available.


### Basic Feature Flagging

Feature Flags serve as the foundation for all testing, personalization, and rollout rules within FME. To implement a feature flag, use the `getFlag` API to retrieve one flag, or the `getFlags` API to retrieve several flags in a single call. Both return feature flag objects that contain methods for checking a feature's status and retrieving any associated variables.

| **Parameter** | **Description**                                                      | **Required** | **Type** | **Example**          |
| ------------- | -------------------------------------------------------------------- | ------------ | -------- | -------------------- |
| `featureKey`  | Unique identifier of the feature flag                                | Yes          | String   | `"new_checkout"`     |
| `context`     | Object containing user identification and contextual information     | Yes          | VWOUserContext | `VWOUserContext(id: "user_123", customVariables: ["key": "value"])` |

Example usage:

```swift
let userContext = VWOUserContext(id: "user_123", customVariables: ["key": "value"])

VWOFme.getFlag(featureKey: "feature_flag_name", context: userContext) { featureFlagObj in
    // Check if flag is enabled
    let isFlagEnabled = featureFlagObj.isEnabled()
    
    // Get all variables for a feature flag                      
    let variables = featureFlag.getVariables()
    
    // Get the variable value for the given variable key and default value
    let variable1 = featureFlagObj.getVariable(key: "feature_flag_variable", defaultValue: "default-value")
}
```

#### Get multiple feature flags

Use `getFlags` when you need several flags for the same user in one call. Pass specific feature keys, or pass `nil` or an empty array to evaluate every feature flag from settings. The completion handler receives a `FlagCollection` that you look up by feature key.

| **Parameter**              | **Description**                                                                                          | **Required** | **Type**         | **Example**                                                                 |
| -------------------------- | -------------------------------------------------------------------------------------------------------- | ------------ | ---------------- | --------------------------------------------------------------------------- |
| `flagNames`                | Feature keys to evaluate. Pass `nil` or `[]` to evaluate every feature flag from settings.              | No           | `[String]?`      | `["new_checkout", "new_header"]`                                            |
| `context`                  | Object containing user identification and contextual information                                         | Yes          | VWOUserContext   | `VWOUserContext(id: "user_123", customVariables: ["key": "value"])`         |
                                                                 |

Example usage:

```swift
let userContext = VWOUserContext(id: "user_123", customVariables: ["key": "value"])

// Evaluate specific flags. Omit the Bool parameters to use the defaults (both true).
VWOFme.getFlags(
    flagNames: ["feature_flag_1", "feature_flag_2"],
    context: userContext
) { flagCollection in
    let checkoutFlag = flagCollection.get("feature_flag_1")
    let isEnabled = checkoutFlag.isEnabled()
    let variable = checkoutFlag.getVariable(key: "feature_flag_variable", defaultValue: "default-value")
    let variables = checkoutFlag.getVariables()

    // Walk every flag that was evaluated
    flagCollection.forEach { featureKey, flag in
        print(featureKey, flag.isEnabled())
    }
}

// Evaluate every feature flag from settings
VWOFme.getFlags(flagNames: nil, context: userContext) { flagCollection in
    let flag = flagCollection.get("feature_flag_1")
    _ = flag.isEnabled()
}

```

On a specific instance:

```swift
let userContext = VWOUserContext(id: "user_123", customVariables: ["key": "value"])

if let vwoInstance = VWOFme.getInstance(accountId: 123456, sdkKey: "first_sdk_key") {
    vwoInstance.getFlags(
        flagNames: ["feature_flag_1", "feature_flag_2"],
        context: userContext
    ) { flagCollection in
        let flag = flagCollection.get("feature_flag_1")
        _ = flag.isEnabled()
    }
}
```

### Custom Event Tracking

Feature flags can be enhanced with connected metrics to track key performance indicators (KPIs) for your features. These metrics help measure the effectiveness of your testing rules by comparing control versus variation performance, and evaluate the impact of personalization and rollout campaigns. Use the `trackEvent` API to track custom events like conversions, user interactions, and other important metrics:

| **Parameter**     | **Description**                                                            | **Required** | **Type** | **Example**                                      |
| ----------------- | -------------------------------------------------------------------------- | ------------ | -------- | ------------------------------------------------ |
| `eventName`       | Name of the event you want to track                                        | Yes          | String   | `"purchase_completed"`                           |
| `context`         | Object containing user identification and other contextual information     | Yes          | VWOUserContext | `VWOUserContext(id: "user_123", customVariables: ["key": "value"])` |
| `eventProperties` | Additional properties/metadata associated with the event                   | No           | Dictionary | `["amount": 49.99]`                              |

Example usage:

```swift
// Create user context
let userContext = VWOUserContext(id: "user_123", customVariables: ["key": "value"])

// Track the event for the given event name and context
let eventProperties: [String: Any] = ["cart_value": 999]

VWOFme.trackEvent(eventName: "vwo_event_name", context: userContext, eventProperties: eventProperties)
```
See [Tracking Conversions](https://developers.vwo.com/v2/docs/fme-ios-metrics#usage) documentation for more information.

### Pushing Attributes

User attributes provide rich contextual information about users, enabling powerful personalization. The `setAttribute` method provides a simple way to associate these attributes with users in VWO for advanced segmentation. Here's what you need to know about the method parameters:


| **Parameter**    | **Description**                                                            | **Required** | **Type**   | **Example**                                                                                          |
| ---------------- | -------------------------------------------------------------------------- | ------------ | ---------- | ---------------------------------------------------------------------------------------------------- |
| `attributeKey`   | The unique identifier/name of the attribute you want to set                | Yes          | String     | `"attribute-name"`                                                  |
| `attributeValue` | The value to be assigned to the attribute                                  | Yes          | String, Number, Boolean        | `"attribute-value-text"`, `7.0, true`                                                                      |
| `context`        | Object containing user identification and other contextual information     | Yes          | VWOUserContext | `VWOUserContext(id: "user_123", customVariables: ["key": "value"])`                                      |

Example usage:

```swift
// Create user context
let userContext = VWOUserContext(id: "user_123", customVariables: ["key": "value"])

// Send attributes data
let attributeName1 = "attribute-name-string"
let attributeValue1 = "attribute-value-text"
let attributeName2 = "attribute-name-float"
let attributeValue2 = 7.0

let attributeDict: [String: Any] = [
    attributeName1: attributeValue1,
    attributeName2: attributeValue2
]

VWOFme.setAttribute(attributes: attributeDict, context: userContext)
```

See [Pushing Attributes](https://developers.vwo.com/v2/docs/fme-ios-attributes#usage) documentation for additional information.

### User Alias Management

The `setAlias` method allows you to link a temporary user ID to an original user ID. This is particularly useful when users start as anonymous (with a temporary ID) and later log in with their actual user ID, ensuring consistent user identification across sessions.

| **Parameter** | **Description**                                                            | **Required** | **Type**   | **Example**                                                                                          |
| -------------- | -------------------------------------------------------------------------- | ------------ | ---------- | ---------------------------------------------------------------------------------------------------- |
| `userContext`  | VWOUserContext containing the temporary user ID                           | Yes          | VWOUserContext | `VWOUserContext(id: "temp_user_123", customVariables: ["key": "value"])` |
| `alias`        | The original/authenticated user ID to link to the temporary ID            | Yes          | String     | `"authenticated_user_456"`                                                                           |

#### Use Cases

- **Anonymous to Authenticated**: When a user starts using your app anonymously and later logs in
- **Cross-Device Tracking**: Linking user sessions across different devices
- **User Journey Continuity**: Maintaining consistent user identification throughout the user lifecycle

#### Example Usage

```swift
// Create user context with temporary ID (anonymous user)
let tempUserContext = VWOUserContext(id: "temp_user_123", customVariables: ["key": "value"])

// When user logs in, link the temporary ID to their authenticated ID
VWOFme.setAlias(from: tempUserContext, to: "authenticated_user_456")

```

#### Important Notes

- The alias feature must be enabled in your VWO account settings
- The temporary user ID and alias cannot be the same
- Both user IDs must be non-empty strings
- The method will log appropriate success/error messages for debugging


### Integrations

VWO SDKs help you integrate with several third-party destinations. SDKs help you integrate with any kind of tool, be it analytics, monitoring, customer data platforms, messaging, etc. by implementing a very basic and generic callback that is capable of receiving VWO-specific properties.

Example usage:

```swift
class MyClass: IntegrationCallback {
    func execute(_ properties: [String: Any]) {
        // Handle the integration callback here
        print("Integration callback executed with properties: \(properties)")
    }
}

// Create an instance of your class
let integrationClass = MyClass()

let options = VWOInitOptions(
    sdkKey: SDK_KEY,
    accountId: ACCOUNT_ID,
    integrations: integrationClass,
    // true: fire integration callback on every evaluation (including cached decisions)
    // false/default: fire only on first-time unique evaluation payload
    isTriggerIntegrationCallbackEverytime: true
)
```
See [Integrations](https://developers.vwo.com/v2/docs/fme-ios-integrations#usage) documentation for additional information.


### Log Transport

You can implement the `LogTransport` protocol to customize how logs are handled and sent to external systems

Example usage:

```swift
// Define a class that conforms to the LogTransport protocol
class MyClass: LogTransport {
    // Implement the log method to handle log messages
    func log(logType: String, message: String) {
        // Send log to a third-party service or handle it as needed
        print("Log Type: \(logType), Message: \(message)")
    }
}

// Create an instance of your class
let logClass = MyClass()

// Initialize VWOInitOptions with the custom log transport
let options = VWOInitOptions(sdkKey: SDK_KEY, accountId: ACCOUNT_ID,  logTransport:logClass)
```
See [Logging](https://developers.vwo.com/v2/docs/fme-ios-logging) documentation for additional information.


### Polling Interval Adjustment

The `pollInterval` is an optional parameter that allows the SDK to automatically fetch and update settings from the VWO server at specified intervals. Setting this parameter ensures your application always uses the latest configuration.

Example usage:

```swift
// Initialize VWOInitOptions with a custom polling interval in milliseconds
let options = VWOInitOptions(sdkKey: SDK_KEY, accountId: ACCOUNT_ID,  pollInterval:600000)
```
See [Polling](https://developers.vwo.com/v2/docs/polling) documentation for additional information.

### Reading the Current Settings

After a successful `initialize`, `getSettingsJSON()` returns a read-only JSON copy of the settings the SDK is currently using (features, rules, campaigns, groups and holdouts). The copy is refreshed whenever polling or `updateSettings` applies new settings. It returns `nil` while settings are not ready. The SDK key, bucketing salts, sampling configuration, usage-stats account id, and SDK metadata are left out of the copy. Multi-account apps should call `getInstance(accountId:sdkKey:)` and then `getSettingsJSON()` on that instance. The static method reads the default instance.

```swift
if let settingsData = WingifyFme.getSettingsJSON(),
   let settings = try? JSONSerialization.jsonObject(with: settingsData) as? [String: Any] {
    let features = settings["features"] as? [[String: Any]] ?? []
    // Inspect feature rules, e.g. to check whether a flag is on for everyone.
}
```

### Cached Settings Expiry Time

The `cachedSettingsExpiryTime` parameter allows you to specify how long the cached settings should be considered valid before fetching new settings from the VWO server. This helps in managing the freshness of the configuration data.

Example usage:

```swift
// Initialize VWOInitOptions with a custom cached settings expiry time
let options = VWOInitOptions(sdkKey: SDK_KEY, accountId: ACCOUNT_ID, cachedSettingsExpiryTime:600000)
```

### Cached Decision Expiry Time

The `cachedDecisionExpiryTime` parameter controls how long a stored Get Flag decision (rollout/experiment assignment) is considered valid. When set to a value **greater than 0** (in milliseconds), the SDK stores an expiry timestamp with each decision. After that duration has passed, the next `getFlag` call for that feature and user will **re-evaluate** instead of reusing the stored result, so users can get fresh assignments (e.g. after campaign or traffic changes).

- **`0` (default)**: Stored decisions never expire; the SDK reuses them until the app is updated or storage is cleared. Use this when you want maximum consistency and minimal re-evaluation.
- **`> 0`**: Stored decisions expire after the given number of milliseconds. After expiry, the SDK re-evaluates and may log a warning (e.g. `DECISION_EXPIRED`) before computing a new decision.

Example usage:

```swift
// Decisions expire after 60 seconds (60_000 ms); re-evaluation happens on the next getFlag call
let options = VWOInitOptions(sdkKey: SDK_KEY, accountId: ACCOUNT_ID, cachedDecisionExpiryTime: 60000)

// Default: decisions never expire (infinite validity)
let optionsDefault = VWOInitOptions(sdkKey: SDK_KEY, accountId: ACCOUNT_ID)  // cachedDecisionExpiryTime is 0
```

### Event Batching Configuration

The VWO SDK supports storing impression events while the device is offline, ensuring no data loss. These events are batched and seamlessly synchronized with VWO servers once the device reconnects to the internet. Additionally, online event batching allows synchronization of impression events while the device is online. This feature can be configured by setting either the minimum batch size or the batch upload time interval during SDK initialization. 

#### NOTE: The uploading of events will get triggered based on whichever condition is met first if using both options.

| **Parameter**               | **Description**                                                                                     | **Required** | **Type** | **Example** |
| --------------------------- | --------------------------------------------------------------------------------------------------- | ------------ | -------- | ----------- |
| `batchMinSize`              | Minimum size of the batch to upload.                                                               | No           | Int      | `10`        |
| `batchUploadTimeInterval`   | Batch upload time interval in milliseconds. Please specify at least a few minutes.                  | No           | Int64    | `300000`    |

Example usage:

```swift
// Initialize VWOInitOptions with batch configuration
let options = VWOInitOptions(sdkKey: SDK_KEY, accountId: ACCOUNT_ID, batchMinSize:10, batchUploadTimeInterval: 300000)
```

## Running Tests

To ensure the reliability of our iOS SDK, follow these steps to run tests in Xcode:

1. **Clone the Repository**: 
   ```bash
   git clone https://github.com/wingify/vwo-fme-ios-sdk.git
   cd vwo-fme-ios-sdk
   ```

2. **Open the Project**: Launch Xcode and open the project.

3. **Choose Target**: Select the test target VWO-FMETests.

4. **Run Tests**: Press `Cmd + U` to execute all tests. Alternatively, you can go to the menu bar and select `Product > Test`.

5. **View Results**: Check the Test Navigator for results and logs.


## Authors

* [Vishwajeet Singh](https://github.com/vishwajeet-wingify)

## Changelog

Refer [CHANGELOG.md](https://github.com/wingify/vwo-fme-ios-sdk/blob/master/CHANGELOG.md)

## Contributing

Please go through our [contributing guidelines](https://github.com/wingify/vwo-fme-ios-sdk/blob/master/CONTRIBUTING.md)

## Code of Conduct

[Code of Conduct](https://github.com/wingify/vwo-fme-ios-sdk/blob/master/CODE_OF_CONDUCT.md)

## License

[Apache License, Version 2.0](https://github.com/wingify/vwo-fme-ios-sdk/blob/master/LICENSE)

Copyright 2024-2026 Wingify Software Pvt. Ltd.
