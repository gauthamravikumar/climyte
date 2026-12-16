//
//  UnitsAndTimeZoneTests.swift
//  climyteTests
//

import XCTest
@testable import climyte

/// Units are chosen per country and per dimension; time zones come from the
/// city's IANA name rather than from a single instant's offset.
nonisolated final class UnitsAndTimeZoneTests: XCTestCase {

    /// Apple's hours start on the hour in UTC. Where the city's clock is
    /// half or three quarters of an hour off that, the label keeps the
    /// minutes, so it names the hour that was actually forecast. Asserted on
    /// the digits, not the words, so it holds in every region CI runs.
    @MainActor func testHoursStartingOffTheHourKeepTheirMinutes() {
        let fivePMUTC = Date(timeIntervalSince1970: 1_797_440_400)  // 2026-12-16 17:00 UTC

        XCTAssertTrue(fivePMUTC.hourLabel(in: TimeZone(identifier: "Asia/Kolkata")!).contains("30"),
                      "22:30 in India")
        XCTAssertTrue(fivePMUTC.hourLabel(in: TimeZone(identifier: "Asia/Kathmandu")!).contains("45"),
                      "22:45 in Nepal")
        XCTAssertFalse(fivePMUTC.hourLabel(in: TimeZone(identifier: "Europe/London")!).contains(":"),
                       "On the hour, the hour alone")
    }


    // MARK: - Per-dimension units

    @MainActor func testTheUnitedStatesIsImperialThroughout() {
        let units = UnitSystem.forCountry(code: "US", name: "United States")

        XCTAssertEqual(units.temperature(0), "32°")
        XCTAssertEqual(units.windSpeed(100), "62 mph")
        XCTAssertEqual(units.visibility(10), "6 mi")
        XCTAssertTrue(units.precipitation(25.4).hasSuffix("in"))
    }

    /// The case the old single-enum model could not express, and got wrong.
    @MainActor func testBritainIsCelsiusAndMillimetresButMilesAndMilesPerHour() {
        let units = UnitSystem.forCountry(code: "GB", name: "United Kingdom")

        XCTAssertEqual(units.temperature(20), "20°", "The Met Office forecasts in Celsius")
        XCTAssertEqual(units.windSpeed(100), "62 mph", "Wind is reported in mph")
        XCTAssertEqual(units.visibility(10), "6 mi", "Visibility is reported in miles")
        XCTAssertTrue(units.precipitation(9.5).hasSuffix("mm"), "Rainfall stays metric")
    }

    /// Fahrenheit and metric wind is a combination no country actually uses:
    /// where Fahrenheit survives, so do miles.
    @MainActor func testFahrenheitCountriesAreImperialThroughout() {
        for code in ["BS", "BZ", "KY", "PW", "FM", "MH", "LR", "PR", "GU", "VI", "MP"] {
            let units = UnitSystem.forCountry(code: code, name: nil)

            XCTAssertEqual(units.temperatureUnit, .fahrenheit, code)
            XCTAssertEqual(units.speedUnit, .milesPerHour, code)
            XCTAssertEqual(units.distanceUnit, .miles, code)
        }
    }

    /// Celsius, but imperial road units — the British pattern.
    @MainActor func testUKTerritoriesAndCommonwealthKeepCelsiusWithMiles() {
        for code in ["GB", "BM", "GI", "FK", "MM", "WS", "AG", "LC", "VG", "TC"] {
            let units = UnitSystem.forCountry(code: code, name: nil)

            XCTAssertEqual(units.temperatureUnit, .celsius, code)
            XCTAssertEqual(units.speedUnit, .milesPerHour, code)
            XCTAssertEqual(units.rainfallUnit, .millimetres, code)
        }
    }

    @MainActor func testEverywhereElseIsFullyMetric() {
        for code in ["AU", "FR", "JP", "IN", "BR", "ZA", "CA", "DE"] {
            XCTAssertEqual(UnitSystem.forCountry(code: code, name: nil), .metric, code)
        }
    }

    /// A blank code is not a country. Treating it as one meant a legacy city
    /// with an empty string never reached the name fallback.
    @MainActor func testABlankCodeFallsBackToTheCountryName() {
        XCTAssertEqual(UnitSystem.forCountry(code: "", name: "United States"), .imperial)
        XCTAssertEqual(UnitSystem.forCountry(code: "   ", name: "United Kingdom"), .british)
        XCTAssertEqual(UnitSystem.forCountry(code: nil, name: "United Kingdom"), .british)
    }

    @MainActor func testAnUnknownCodeIsMetricRatherThanAGuess() {
        XCTAssertEqual(UnitSystem.forCountry(code: "ZZ", name: nil), .metric)
        XCTAssertEqual(UnitSystem.forCountry(code: nil, name: nil), .metric)
    }

    /// `String(format:)` has no locale and always emits a full stop, so a
    /// German reader saw "9.5 mm" where the language expects "9,5 mm".
    /// Run under `-testRegion DE` this asserts the comma; elsewhere it asserts
    /// whatever the reader's own separator is, which is the actual rule.
    @MainActor func testRainfallUsesTheReadersDecimalSeparator() {
        let separator = Locale.current.decimalSeparator ?? "."
        let rendered = UnitSystem.metric.precipitation(9.5)

        XCTAssertTrue(rendered.contains("9\(separator)5"),
                      "Expected 9\(separator)5 in \(rendered)")

        let inches = UnitSystem.imperial.precipitation(25.4)
        XCTAssertTrue(inches.contains("1\(separator)00"), "Expected 1\(separator)00 in \(inches)")
    }

    // MARK: - Time zones

    /// Every time on the page is told in the city's own zone, not the
    /// reader's.
    @MainActor func testTheCityKeepsItsOwnTimeZone() {
        var snapshot = TestSnapshot.make()
        snapshot.timeZone = "Europe/Paris"
        let city = City(id: UUID(), name: "Paris", country: "France",
                        countryCode: "FR", latitude: 48.8566, longitude: 2.3522)

        XCTAssertEqual(CityWeather(city: city, snapshot: snapshot).timeZone.identifier, "Europe/Paris")
    }

    @MainActor func testAnUnrecognisedZoneNameFallsBackRatherThanFailing() {
        var snapshot = TestSnapshot.make()
        snapshot.timeZone = "Mars/Olympus_Mons"

        let city = City(id: UUID(), name: "Nowhere", country: "Nowhere",
                        countryCode: "FR", latitude: 0, longitude: 0)
        XCTAssertEqual(CityWeather(city: city, snapshot: snapshot).timeZone, TimeZone.current)
    }
}
