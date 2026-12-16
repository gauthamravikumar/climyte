//
//  SafeRoundingTests.swift
//  climyteTests
//

import XCTest
@testable import climyte

/// Every number the app displays is rounded from a Double a remote service
/// sent. `Int(_:)` traps on infinity and NaN, so each of those roundings was a
/// way for the weather API to terminate the app.
nonisolated final class SafeRoundingTests: XCTestCase {

    private let limit = 1_000_000_000_000

    @MainActor func testOrdinaryValuesRoundNormally() {
        XCTAssertEqual((21.4).toInt(), 21)
        XCTAssertEqual((21.5).toInt(), 22)
        XCTAssertEqual((-3.5).toInt(), -4)
        XCTAssertEqual((0.0).toInt(), 0)
    }

    @MainActor func testTowardZeroTruncates() {
        XCTAssertEqual((2.9).toInt(.towardZero), 2)
        XCTAssertEqual((-2.9).toInt(.towardZero), -2)
    }

    @MainActor func testInfinitySaturatesInsteadOfTrapping() {
        XCTAssertEqual(Double.infinity.toInt(), limit)
        XCTAssertEqual((-Double.infinity).toInt(), -limit)
    }

    @MainActor func testAbsurdValuesSaturate() {
        XCTAssertEqual(1e300.toInt(), limit)
        XCTAssertEqual((-1e300).toInt(), -limit)
        XCTAssertEqual(Double.greatestFiniteMagnitude.toInt(), limit)
    }

    /// Saturating at Int.max and Int.min only moved the crash: the display
    /// code negates, subtracts and multiplies what this returns, and each of
    /// those traps at the edge of Int.
    @MainActor func testWhatItReturnsSurvivesTheArithmeticCallersDoOnIt() {
        let high = 1e300.toInt()
        let low = (-1e300).toInt()

        XCTAssertEqual(-low, high)
        XCTAssertGreaterThan(high - low, 0)
        XCTAssertGreaterThan(abs(low) * 60, 0)
    }

    @MainActor func testAnAbsurdDaylightChangeReadsRatherThanCrashing() {
        XCTAssertNotNil(WeatherDetails.daylightChange(-1e300))
        XCTAssertNotNil(WeatherDetails.daylightChangeSpoken(1e20))
    }

    @MainActor func testAnAbsurdFeelsLikeReadsRatherThanCrashing() {
        let colder = CurrentConditionsView.summary(
            condition: "Clear", actual: (0.0).toInt(), apparent: (-1e300).toInt())
        let opposite = CurrentConditionsView.summary(
            condition: "Clear", actual: (-1e300).toInt(), apparent: (1e300).toInt())

        XCTAssertTrue(colder.hasPrefix("Clear"))
        XCTAssertTrue(opposite.hasPrefix("Clear"))
    }

    @MainActor func testNaNBecomesZeroRatherThanCrashing() {
        XCTAssertEqual(Double.nan.toInt(), 0)
        XCTAssertEqual(Double.signalingNaN.toInt(), 0)
    }

    /// The end-to-end version: a response carrying absurd numbers must render
    /// something, however meaningless, rather than terminate the process.
    @MainActor func testAnAbsurdResponseRendersRatherThanCrashing() {
        let city = City(id: UUID(), name: "Nowhere", country: "Nowhere",
                        countryCode: "AU", latitude: 0, longitude: 0)
        let response = TestResponse.make(
            temperature: .infinity,
            apparent: .infinity,
            humidity: .infinity,
            windSpeed: 1e308,
            windGusts: 1e308,
            visibilityMetres: -1e308,
            maxTemp: .infinity,
            minTemp: -.infinity
        )

        let weather = CityWeather(city: city, response: response)
        let units = UnitSystem.metric

        // Each of these traps on the unguarded conversion.
        XCTAssertFalse(units.temperature(weather.temperature).isEmpty)
        XCTAssertFalse(units.windSpeed(weather.windSpeed).isEmpty)
        XCTAssertFalse(units.visibility(weather.visibility).isEmpty)
        XCTAssertEqual(weather.humidity, limit)
    }
}

/// Values that reach an `Int` conversion from the on-disk cache rather than
/// from the network, where a corrupted file can supply anything a `Double`
/// can hold.
nonisolated final class CachedTimestampRoundingTests: XCTestCase {

    @MainActor func testAnAbsurdCachedTimestampDoesNotCrashTheStaleNotice() {
        let corrupt = Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude)

        XCTAssertFalse(StaleDataNotice.age(of: corrupt).isEmpty)
        XCTAssertFalse(StaleDataNotice.age(of: Date(timeIntervalSinceReferenceDate: -.infinity)).isEmpty)
    }

    @MainActor func testAnAbsurdAgeDoesNotCrashTheWidgetsMarker() {
        XCTAssertNotNil(ReadingAge.short(.infinity))
        XCTAssertNil(ReadingAge.short(.nan), "NaN is not a stale reading")
        XCTAssertNotNil(ReadingAge.short(1e300))
    }
}
