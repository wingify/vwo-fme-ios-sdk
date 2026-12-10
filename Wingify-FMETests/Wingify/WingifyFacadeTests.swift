import XCTest
#if canImport(Wingify_FME)
@testable import Wingify_FME
#elseif canImport(VWO_FME)
@testable import VWO_FME
#endif

final class WingifyFacadeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductConfig.resetForTesting()
    }

    override func tearDown() {
        ProductConfig.resetForTesting()
        super.tearDown()
    }

    func testWingifyOptionsSwitchesBrandDefaults() {
        _ = WingifyInitOptions(sdkKey: "sdk-key", accountId: 12345)

        XCTAssertEqual(Constants.SDK_NAME, "wingify-fme-ios-sdk")
        XCTAssertEqual(Constants.SDK_USERDEFAULT_SUITE, "com.vwo.fme.userdefault.suite")
        XCTAssertEqual(WingifyInitSuccess.initializationSuccess.message, "Wingify is ready to use.")
    }

    func testWingifyUserContextUsesWingifyUserAgent() {
        let context = WingifyUserContext(id: "user-1", customVariables: [:])

        XCTAssertTrue(context.userAgent.contains("Wingify_FME"))
        XCTAssertTrue(context.userAgent.contains("/\(Constants.SDK_VERSION)"))
    }

    func testWingifyUsesServingUrlForGetAndCollectionUrlForPost() {
        _ = WingifyInitOptions(sdkKey: "sdk-key", accountId: 12345)

        XCTAssertEqual(UrlService.getBaseUrl(for: .get), "edge.wingify.net")
        XCTAssertEqual(UrlService.getBaseUrl(for: .post), "collect.wingify.net")
    }

    func testRequestModelEncodesQueryParameters() {
        _ = WingifyInitOptions(sdkKey: "sdk-key", accountId: 12345)

        var request = RequestModel(
            url: UrlService.getBaseUrl(for: .post),
            method: HTTPMethod.post.rawValue,
            path: UrlEnum.events.rawValue,
            query: [
                "en": "vwo_sdkDebug",
                "a": "1258838",
                "env": "sdk-key"
            ],
            body: nil,
            headers: nil,
            scheme: Constants.HTTPS_PROTOCOL,
            port: 0
        )
        request.setOptions()

        let path = request.options["path"] as? String
        XCTAssertTrue(path?.contains("en=vwo_sdkDebug") == true)
        XCTAssertTrue(path?.contains("a=1258838") == true)
        XCTAssertFalse(path?.contains("url=") == true, "Event query should not include a recursive url param")
    }

    func testWingifyLocalizesLogTemplatesWithoutChangingEventNames() {
        _ = WingifyInitOptions(sdkKey: "sdk-key", accountId: 12345)

        XCTAssertEqual(
            ProductConfig.localizeLogMessage("VWO Client initialized"),
            "Wingify Client initialized"
        )
        XCTAssertEqual(
            ProductConfig.localizeLogMessage("Online event batching is disabled because gatewayService is configured in WingifyInitOptions."),
            "Online event batching is disabled because gatewayService is configured in WingifyInitOptions."
        )
        XCTAssertEqual(
            ProductConfig.localizeLogMessage("Impression built for vwo_variationShown event for Account ID:{accountId}"),
            "Impression built for vwo_variationShown event for Account ID:{accountId}"
        )
    }

    func testDefaultBrandIsWingifyAfterReset() {
        ProductConfig.resetForTesting()

        XCTAssertEqual(Constants.SDK_NAME, "wingify-fme-ios-sdk")
        XCTAssertEqual(WingifyInitSuccess.initializationSuccess.message, "Wingify is ready to use.")
        XCTAssertEqual(UrlService.getBaseUrl(for: .get), "edge.wingify.net")
        XCTAssertEqual(UrlService.getBaseUrl(for: .post), "collect.wingify.net")
    }

    func testGetSettingsJSONReturnsNilWhenSettingsAreNotReady() {
        WingifyFme.clearAllInstances()
        XCTAssertNil(WingifyFme.getSettingsJSON())

        let instance = WingifyFme(wingifyClient: WingifyClient(options: nil, settingObj: nil))
        XCTAssertNil(instance.getSettingsJSON())
    }

    func testGetSettingsJSONReflectsCurrentProcessedSettings() throws {
        let initial = try XCTUnwrap(FlagTestDataLoader.loadTestData(jsonFileName: SettingsTestJson.RolloutAndTestingSettings.jsonFileName))
        let updated = try XCTUnwrap(FlagTestDataLoader.loadTestData(jsonFileName: SettingsTestJson.OnlyRolloutSettings.jsonFileName))
        let client = WingifyClient(options: nil, settingObj: initial)
        let instance = WingifyFme(wingifyClient: client)

        let initialJSON = try XCTUnwrap(instance.getSettingsJSON())
        XCTAssertEqual(try featureKeys(in: initialJSON), instance.getFeatureKeys())
        XCTAssertTrue(stringValues(named: "sdkKey", in: initialJSON).isEmpty)
        XCTAssertEqual(client.processedSettings?.sdkKey, initial.sdkKey)

        // Polling applies new settings through WingifyClient.updateSettings.
        client.updateSettings(newSettings: updated)

        let updatedJSON = try XCTUnwrap(instance.getSettingsJSON())
        XCTAssertNotEqual(updatedJSON, initialJSON)
        XCTAssertEqual(try featureKeys(in: updatedJSON), instance.getFeatureKeys())
        XCTAssertTrue(stringValues(named: "sdkKey", in: updatedJSON).isEmpty)
        XCTAssertEqual(client.processedSettings?.sdkKey, updated.sdkKey)
    }

    func testGetSettingsJSONOmitsSecretsAndKeepsFlagRules() throws {
        let loaded = try XCTUnwrap(FlagTestDataLoader.loadTestData(jsonFileName: SettingsTestJson.SettingsWithSameSalt.jsonFileName))
        let client = WingifyClient(options: nil, settingObj: loaded)
        var stamped = try XCTUnwrap(client.processedSettings)
        stamped.usageStatsAccountId = 4242
        stamped.sdkMetaInfo = SdkMetaInfo()
        var sampling = EventCategorySamplingRates()
        var platform = PlatformSamplingRates()
        platform.client = 20
        sampling.usage = platform
        stamped.sampling = sampling
        client.updateSettings(newSettings: stamped)

        let instance = WingifyFme(wingifyClient: client)
        let json = try XCTUnwrap(instance.getSettingsJSON())
        let object = try jsonObject(from: json)

        XCTAssertNil(object["sdkKey"])
        XCTAssertNil(object["sampling"])
        XCTAssertNil(object["usageStatsAccountId"])
        XCTAssertNil(object["sdkMetaInfo"])
        XCTAssertTrue(stringValues(named: "sdkKey", in: json).isEmpty)
        XCTAssertTrue(stringValues(named: "salt", in: json).isEmpty)

        let features = try XCTUnwrap(object["features"] as? [[String: Any]])
        let rules = try XCTUnwrap(features.first?["rules"] as? [[String: Any]])
        XCTAssertEqual(rules.first?["ruleKey"] as? String, "rolloutRule1")
        let campaigns = try XCTUnwrap(object["campaigns"] as? [[String: Any]])
        XCTAssertNotNil(campaigns.first?["key"])

        let stored = try XCTUnwrap(client.processedSettings)
        XCTAssertEqual(stored.sdkKey, loaded.sdkKey)
        XCTAssertEqual(stored.usageStatsAccountId, 4242)
        XCTAssertNotNil(stored.sampling)
        XCTAssertNotNil(stored.sdkMetaInfo)
        XCTAssertTrue(campaignSalts(in: stored).contains("rolloutSalt"))
        XCTAssertTrue(campaignSalts(in: stored).contains("testingSalt"))
    }

    private func featureKeys(in json: Data) throws -> [String] {
        let features = try XCTUnwrap(try jsonObject(from: json)["features"] as? [[String: Any]])
        return features.compactMap { $0["key"] as? String }
    }

    private func jsonObject(from json: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
    }

    private func stringValues(named key: String, in json: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: json) else { return [] }
        var found: [String] = []
        func walk(_ value: Any) {
            if let dictionary = value as? [String: Any] {
                if let string = dictionary[key] as? String {
                    found.append(string)
                }
                dictionary.values.forEach(walk)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        walk(object)
        return found
    }

    private func campaignSalts(in settings: Settings) -> [String] {
        var salts: [String] = []
        func collect(campaigns: [Campaign]?) {
            for campaign in campaigns ?? [] {
                if let salt = campaign.salt { salts.append(salt) }
                func collectVariations(_ variations: [Variation]) {
                    for variation in variations {
                        if let salt = variation.salt { salts.append(salt) }
                        collectVariations(variation.variations)
                    }
                }
                collectVariations(campaign.variations ?? [])
            }
        }
        collect(campaigns: settings.campaigns)
        for feature in settings.features {
            collect(campaigns: feature.rulesLinkedCampaign)
        }
        return salts
    }

    func testVWOFacadeSwitchesBrandToVWO() {
        _ = VWOInitOptions(sdkKey: "sdk-key", accountId: 12345)

        XCTAssertEqual(Constants.SDK_NAME, "vwo-fme-ios-sdk")
        XCTAssertEqual(WingifyInitSuccess.initializationSuccess.message, "VWO is ready to use.")
        XCTAssertEqual(UrlService.getBaseUrl(for: .get), "dev.visualwebsiteoptimizer.com")
        XCTAssertEqual(UrlService.getBaseUrl(for: .post), "dev.visualwebsiteoptimizer.com")
    }
}
