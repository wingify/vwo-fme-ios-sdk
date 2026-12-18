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

struct SdkMetaInfo: Codable, Equatable  {
    var wasInitializedEarlier = false
    var panic: Int64?
    var refresh: Int64?
    /// Whether the JSON object declared a `panic` key (even if null). Used to distinguish absent vs cleared.
    var hasPanicKey = false
    /// Whether the JSON object declared a `refresh` key (even if null).
    var hasRefreshKey = false

    enum CodingKeys: String, CodingKey {
        case wasInitializedEarlier
        case panic
        case refresh
    }

    /// Empty metadata. A custom decoder suppresses Swift's default initializer.
    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        wasInitializedEarlier = try container.decodeIfPresent(Bool.self, forKey: .wasInitializedEarlier) ?? false

        hasPanicKey = container.contains(.panic)
        if let panicValue = try? container.decodeIfPresent(Int64.self, forKey: .panic) {
            panic = panicValue
        } else if let panicString = try? container.decodeIfPresent(String.self, forKey: .panic) {
            panic = Int64(panicString)
        } else {
            panic = nil
        }

        hasRefreshKey = container.contains(.refresh)
        if let refreshValue = try? container.decodeIfPresent(Int64.self, forKey: .refresh) {
            refresh = refreshValue
        } else if let refreshString = try? container.decodeIfPresent(String.self, forKey: .refresh) {
            refresh = Int64(refreshString)
        } else {
            refresh = nil
        }
    }

    static func == (lhs: SdkMetaInfo, rhs: SdkMetaInfo) -> Bool {
        return lhs.wasInitializedEarlier == rhs.wasInitializedEarlier
            && lhs.panic == rhs.panic
            && lhs.refresh == rhs.refresh
            && lhs.hasPanicKey == rhs.hasPanicKey
            && lhs.hasRefreshKey == rhs.hasRefreshKey
    }
}
