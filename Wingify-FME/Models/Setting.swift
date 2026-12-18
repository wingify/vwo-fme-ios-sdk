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
 * Represents Wingify settings.
 *
 * This class serves as a container for various settings and configurations used by the Wingify SDK.
 */
public struct Settings: Codable, Equatable {
    var features: [Feature] = []
    var accountId: Int?
    var groups: [String: Groups]?
    var campaignGroups: [String: Int]?
    var isNBv2: Bool = false
    var campaigns: [Campaign]?
    var isNB: Bool = false
    var sdkKey: String?
    var version: Int?
    var lastUpdatedOn: Int64?
    var collectionPrefix: String?
    var sdkMetaInfo:  SdkMetaInfo?
    var usageStatsAccountId : Int?
    var holdoutGroups: [HoldoutGroup]?
    /**
     * Enables per-user tracking billing for the account (settings key: `isMAU`).
     *
     * Sent by DaCDN only for accounts on user-tracking billing. When `true`, `getFlag` may emit
     * a user-tracking event (`vwo_fmeMauEvaluated`) for evaluations without a `variationShown`
     * impression. When absent, `false`, or `null`, the SDK uses the standard per-impression flow.
     */
    var isMAU: Bool?
    /**
     * Internal event sampling configuration from DaCDN settings.
     *
     * Contains per-platform sampling rates for usage stats and debug events.
     * Example: `{ usage: { client: 20 }, debug: { client: 20 } }`
     */
    var sampling: EventCategorySamplingRates?
    /**
     * Flags indicating whether sampling should always be applied per platform.
     *
     * Example: `{ server: false, client: false, serverless: false }`
     */
    var alwaysApplySampling: AlwaysApplySampling?

    enum CodingKeys: String, CodingKey {
        case features
        case accountId
        case groups
        case campaignGroups
        case isNBv2
        case campaigns
        case isNB
        case sdkKey
        case version
        case lastUpdatedOn
        case collectionPrefix
        case sdkMetaInfo
        case usageStatsAccountId
        case holdoutGroups = "holdouts"
        case isMAU
        case sampling
        case alwaysApplySampling
    }

    public init() {}
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Decode element-wise so one malformed feature/campaign cannot discard the rest.
        features = (try? container.decodeIfPresent([FailableDecodable<Feature>].self, forKey: .features))?
            .compactMap { $0.value } ?? []
        accountId = try container.decodeIfPresent(Int.self, forKey: .accountId)
        groups = try container.decodeIfPresent([String: Groups].self, forKey: .groups)
        campaignGroups = try container.decodeIfPresent([String: Int].self, forKey: .campaignGroups)
        isNBv2 = try container.decodeIfPresent(Bool.self, forKey: .isNBv2) ?? false
        campaigns = (try? container.decodeIfPresent([FailableDecodable<Campaign>].self, forKey: .campaigns))?
            .compactMap { $0.value } ?? []
        isNB = try container.decodeIfPresent(Bool.self, forKey: .isNB) ?? false
        sdkKey = try container.decodeIfPresent(String.self, forKey: .sdkKey)
        version = try container.decodeIfPresent(Int.self, forKey: .version)
        if let lastUpdated = try? container.decodeIfPresent(Int64.self, forKey: .lastUpdatedOn) {
            lastUpdatedOn = lastUpdated
        } else if let lastUpdatedString = try? container.decodeIfPresent(String.self, forKey: .lastUpdatedOn) {
            lastUpdatedOn = Int64(lastUpdatedString)
        } else {
            lastUpdatedOn = nil
        }
        collectionPrefix = try container.decodeIfPresent(String.self, forKey: .collectionPrefix)
        sdkMetaInfo = try container.decodeIfPresent(SdkMetaInfo.self, forKey: .sdkMetaInfo)
        usageStatsAccountId = try container.decodeIfPresent(Int.self, forKey: .usageStatsAccountId)
        isMAU = try container.decodeIfPresent(Bool.self, forKey: .isMAU)
        sampling = try container.decodeIfPresent(EventCategorySamplingRates.self, forKey: .sampling)
        alwaysApplySampling = try container.decodeIfPresent(AlwaysApplySampling.self, forKey: .alwaysApplySampling)

        // Holdouts can come as an array, an object map, or an empty object ({}).
        // Be lenient here so decoding doesn't fail when there are no holdouts.
        if let groupsArray = try? container.decodeIfPresent([HoldoutGroup].self, forKey: .holdoutGroups) {
            holdoutGroups = groupsArray
        } else if let groupsDict = try? container.decodeIfPresent([String: HoldoutGroup].self, forKey: .holdoutGroups) {
            holdoutGroups = Array(groupsDict.values)
        } else {
            holdoutGroups = nil
        }
    }
}

/// Decodes `T` if possible; otherwise keeps the array position advancing and drops the element.
private struct FailableDecodable<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}
