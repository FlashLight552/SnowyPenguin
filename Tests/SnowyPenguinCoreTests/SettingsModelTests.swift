import XCTest
@testable import SnowyPenguinCore

final class SettingsModelTests: XCTestCase {
    func testDefaultsEnableAllFlakePatternsAndNormalSize() {
        let settings = SnowSettings()
        XCTAssertEqual(settings.snowSize, 1.0, accuracy: 0.0001)
        XCTAssertEqual(settings.snowflakePatterns, SnowflakePattern.all)
        XCTAssertEqual(settings.snowflakePatterns.count, SnowflakePattern.allCases.count)
        XCTAssertEqual(SnowflakePattern.allCases.count, 5)
        XCTAssertTrue(settings.autoUpdateEnabled)
        XCTAssertEqual(settings.snowmanLimit, SnowSettings.defaultSnowmanLimit, accuracy: 0.0001)
        XCTAssertEqual(settings.snowmanLimitCount, 8)
        XCTAssertEqual(settings.snowmanLifetime, 0, accuracy: 0.0001)
        XCTAssertEqual(settings.snowmanLifetimeSeconds, 0, accuracy: 0.0001)
    }

    func testSnowmanLimitsClampAndRound() {
        var settings = SnowSettings(snowmanLimit: -5, snowmanLifetime: 999)
        XCTAssertEqual(settings.snowmanLimit, SnowSettings.snowmanLimitRange.lowerBound, accuracy: 0.0001)
        XCTAssertEqual(settings.snowmanLimitCount, 1)
        XCTAssertEqual(settings.snowmanLifetime, SnowSettings.snowmanLifetimeRange.upperBound, accuracy: 0.0001)
        XCTAssertEqual(settings.snowmanLifetimeSeconds, 300, accuracy: 0.0001)

        settings.snowmanLimit = 7.6
        settings.snowmanLifetime = 42.4
        settings.clamp()
        XCTAssertEqual(settings.snowmanLimit, 8, accuracy: 0.0001)
        XCTAssertEqual(settings.snowmanLimitCount, 8)
        XCTAssertEqual(settings.snowmanLifetime, 42, accuracy: 0.0001)
        XCTAssertEqual(settings.snowmanLifetimeSeconds, 42, accuracy: 0.0001)

        settings.snowmanLifetime = -3
        settings.clamp()
        XCTAssertEqual(settings.snowmanLifetime, 0, accuracy: 0.0001)
        XCTAssertEqual(settings.snowmanLifetimeSeconds, 0, accuracy: 0.0001)
    }

    func testClampKeepsSnowSizeInRange() {
        var settings = SnowSettings(snowSize: 9)
        XCTAssertEqual(settings.snowSize, SnowSettings.snowSizeRange.upperBound, accuracy: 0.0001)
        settings.snowSize = -3
        settings.clamp()
        XCTAssertEqual(settings.snowSize, SnowSettings.snowSizeRange.lowerBound, accuracy: 0.0001)

        settings.snowSize = 1.35
        settings.clamp()
        XCTAssertEqual(settings.snowSize, 1.35, accuracy: 0.0001)
    }

    func testAnySubsetOfPatternsIsAllowedAndEmptyFallsBackToAll() {
        var settings = SnowSettings(snowflakePatterns: [.star])
        XCTAssertEqual(settings.snowflakePatterns, [.star])

        settings.snowflakePatterns = [.star, .crystal, .sparkle]
        settings.clamp()
        XCTAssertEqual(settings.snowflakePatterns, [.star, .crystal, .sparkle])

        settings.snowflakePatterns = []
        settings.clamp()
        XCTAssertEqual(settings.snowflakePatterns, SnowflakePattern.all)
    }

    func testCodableRoundTripPreservesNewFields() throws {
        let original = SnowSettings(
            snowIntensity: 0.8,
            capSpeed: 1.1,
            focusBehavior: .melt,
            penguinSize: 72,
            batterySaverEnabled: false,
            snowSize: 1.6,
            snowflakePatterns: [.round, .hex, .sparkle],
            autoUpdateEnabled: false,
            snowmanLimit: 12,
            snowmanLifetime: 90
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SnowSettings.self, from: data)
        XCTAssertEqual(decoded, original)
    }

    func testDecodingLegacySettingsWithoutNewKeysUsesDefaults() throws {
        let legacyJSON = """
        {
          "snowIntensity": 0.7,
          "capSpeed": 0.9,
          "focusBehavior": "accumulate",
          "penguinSize": 64,
          "batterySaverEnabled": true
        }
        """
        let decoded = try JSONDecoder().decode(SnowSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.snowIntensity, 0.7, accuracy: 0.0001)
        XCTAssertEqual(decoded.capSpeed, 0.9, accuracy: 0.0001)
        XCTAssertEqual(decoded.penguinSize, 64, accuracy: 0.0001)
        XCTAssertEqual(decoded.snowSize, SnowSettings.defaultSnowSize, accuracy: 0.0001)
        XCTAssertEqual(decoded.snowflakePatterns, SnowflakePattern.all)
        XCTAssertTrue(decoded.autoUpdateEnabled)
        XCTAssertEqual(decoded.snowmanLimit, SnowSettings.defaultSnowmanLimit, accuracy: 0.0001)
        XCTAssertEqual(decoded.snowmanLifetime, 0, accuracy: 0.0001)
    }
}
