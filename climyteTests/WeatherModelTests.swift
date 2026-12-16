//
//  WeatherModelTests.swift
//  climyteTests
//

import XCTest
import UIKit
import WeatherKit
@testable import climyte

nonisolated final class WeatherModelTests: XCTestCase {

    private let sydney = City(
        id: UUID(),
        name: "Sydney",
        country: "Australia",
        latitude: -33.8688,
        longitude: 151.2093
    )

    // MARK: - The cache's format

    /// A reading is what the cache keeps, so it has to come back exactly as
    /// it went in, minute forecast and missing sun times included.
    @MainActor func testAReadingSurvivesTheCache() throws {
        var snapshot = TestSnapshot.make(rainSteps: [0, 0.2, 0.4])
        snapshot.days[0].sunset = nil

        let decoded = try JSONDecoder().decode(WeatherSnapshot.self,
                                               from: JSONEncoder().encode(snapshot))

        XCTAssertEqual(decoded, snapshot)
    }

    // MARK: - Hours

    @MainActor func testHourlyForecastKeepsCurrentAndFutureHoursCappedAt24() throws {
        let weather = CityWeather(city: sydney, snapshot: makeSnapshot(hourOffsets: -2...25))

        XCTAssertEqual(weather.hourlyForecasts.count, 24)

        // The hour label follows the reader's 12/24-hour setting, so assert the
        // shape rather than one convention: "2 pm" for a 12-hour reader, "14"
        // for a 24-hour one. Pinning this to am/pm would have made the app
        // wrong for most of the world in order to keep the test green.
        let first = try XCTUnwrap(weather.hourlyForecasts.first)
        let usesTwelveHourClock = first.time.hasSuffix("am") || first.time.hasSuffix("pm")
        let usesTwentyFourHourClock = Int(first.time.trimmingCharacters(in: .whitespaces)) != nil

        XCTAssertTrue(usesTwelveHourClock || usesTwentyFourHourClock,
                      "Hour label should be '2 pm' or '14', got \(first.time)")
    }

    /// The hour under way is kept; the one before it is over.
    @MainActor func testTheHourUnderWayIsTheFirst() throws {
        let weather = CityWeather(city: sydney, snapshot: makeSnapshot(hourOffsets: -2...3))
        let first = try XCTUnwrap(weather.hourlyForecasts.first)

        XCTAssertLessThanOrEqual(first.id, Date())
        XCTAssertGreaterThan(first.id, Date().addingTimeInterval(-3_600))
    }

    // MARK: - Days

    /// No days means no today: the range is unknown, not the current
    /// temperature standing in for a high and a low it isn't.
    @MainActor func testNoDaysLeaveTodaysRangeUnknown() {
        var snapshot = TestSnapshot.make()
        snapshot.days = []

        let weather = CityWeather(city: sydney, snapshot: snapshot)

        XCTAssertTrue(weather.dailyForecasts.isEmpty)
        XCTAssertNil(weather.maxTemp)
        XCTAssertNil(weather.minTemp)
        XCTAssertFalse(weather.coversToday)
        XCTAssertEqual(weather.sunriseFormatted, "--")
        XCTAssertEqual(weather.sunsetFormatted, "--")
        XCTAssertEqual(weather.uvIndex, 0.0)
    }

    /// Taking the first day would render yesterday as today — plausible
    /// looking and wrong. When today is absent the week starts at the next
    /// day forward, and no other day's figures are passed off as today's.
    @MainActor func testMissingTodayStartsTheWeekTomorrowAndClaimsNoRange() {
        let snapshot = withDays(offsets: [-1, 1], highs: [99, 21])
        let weather = CityWeather(city: sydney, snapshot: snapshot)

        XCTAssertEqual(weather.dailyForecasts.first?.maxTemp, 21, "The week starts tomorrow, not with yesterday's 99")
        XCTAssertNil(weather.maxTemp, "Tomorrow's high is not today's")
        XCTAssertFalse(weather.coversToday)
    }

    @MainActor func testTheWeekStartsWithTodayAndCallsItToday() {
        let weather = CityWeather(city: sydney, snapshot: withDays(offsets: [-1, 0, 1, 2], highs: [10, 20, 21, 22]))

        XCTAssertEqual(weather.dailyForecasts.map(\.maxTemp), [20, 21, 22])
        XCTAssertEqual(weather.dailyForecasts.first?.day, "Today")
        XCTAssertEqual(weather.maxTemp, 20)
    }

    // MARK: - Derived values

    @MainActor func testVisibilityIsConvertedFromMetresToKilometres() {
        let weather = CityWeather(city: sydney, snapshot: TestSnapshot.make(visibilityMetres: 10_000))
        XCTAssertEqual(weather.visibility, 10.0, accuracy: 0.001)
    }

    /// Apple's thirty-odd conditions fall into the app's six.
    @MainActor func testAppleConditionsFallIntoTheSix() {
        let cases: [(WeatherKit.WeatherCondition, climyte.WeatherCondition)] = [
            (.clear, .sunny), (.mostlyClear, .sunny),
            (.partlyCloudy, .cloudy), (.cloudy, .cloudy),
            (.foggy, .foggy), (.haze, .foggy), (.smoky, .foggy),
            (.drizzle, .rainy), (.heavyRain, .rainy), (.freezingRain, .rainy),
            (.flurries, .snowy), (.sleet, .snowy), (.blizzard, .snowy),
            (.thunderstorms, .stormy), (.hail, .stormy), (.hurricane, .stormy),
        ]
        for (apple, expected) in cases {
            XCTAssertEqual(climyte.WeatherCondition(apple, cloudCover: 0), expected, "\(apple)")
        }
    }

    /// "Windy" and "Hot" say nothing about the sky; the cloud cover does.
    @MainActor func testWindAndHeatReadTheSkyFromTheCloudCover() {
        XCTAssertEqual(climyte.WeatherCondition(.windy, cloudCover: 0.2), .sunny)
        XCTAssertEqual(climyte.WeatherCondition(.windy, cloudCover: 0.8), .cloudy)
        XCTAssertEqual(climyte.WeatherCondition(.hot, cloudCover: 0), .sunny)
    }

    @MainActor func testNightIsDerivedFromSunriseAndSunsetRatherThanTheDaylightFlag() {
        // The sun set an hour ago, but the reading still says it is daylight.
        let snapshot = makeSnapshot(sunriseOffsetHours: -12, sunsetOffsetHours: -1, isDay: true)
        XCTAssertTrue(CityWeather(city: sydney, snapshot: snapshot).isNight,
                      "Past sunset should read as night regardless of the flag")
    }

    @MainActor func testDaytimeIsDerivedFromSunriseAndSunsetWindow() {
        let snapshot = makeSnapshot(sunriseOffsetHours: -2, sunsetOffsetHours: 6, isDay: false)
        XCTAssertFalse(CityWeather(city: sydney, snapshot: snapshot).isNight,
                       "Between sunrise and sunset should read as day")
    }

    // MARK: - Daylight

    @MainActor func testDaylightIsTheTimeBetweenSunriseAndSunset() {
        let weather = CityWeather(city: sydney, snapshot: TestSnapshot.make(daylightToday: 49_993,
                                                                            daylightYesterday: 50_233))
        XCTAssertEqual(try XCTUnwrap(weather.daylightSeconds), 49_993, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(weather.daylightChangeSeconds), -240, accuracy: 0.001)
    }

    /// Under the midnight sun and the polar night there is neither a sunrise
    /// nor a sunset, and the sun at midday says which it is.
    @MainActor func testAPolarDayIsAllDaylightAndAPolarNightNone() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Oslo")!
        let midsummer = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21))!
        let midwinter = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))!

        // Tromsø, well inside the Arctic Circle.
        let summer = WeatherSnapshot.Day(date: midsummer, high: 12, low: 8, sunrise: nil, sunset: nil, uvIndex: 3)
        let winter = WeatherSnapshot.Day(date: midwinter, high: -2, low: -6, sunrise: nil, sunset: nil, uvIndex: 0)

        XCTAssertEqual(summer.daylight(latitude: 69.65, longitude: 18.96), 86_400)
        XCTAssertEqual(winter.daylight(latitude: 69.65, longitude: 18.96), 0)
    }

    /// A day with a sunset but no sunrise is the polar day ending, and its
    /// length cannot be said.
    @MainActor func testADayWithOnlyASunsetHasNoDaylightFigure() {
        let day = WeatherSnapshot.Day(date: Date(), high: 0, low: 0, sunrise: nil,
                                      sunset: Date(), uvIndex: 0)
        XCTAssertNil(day.daylight(latitude: 69.65, longitude: 18.96))
    }

    // MARK: - A clear sky by day and by night

    /// A clear sky after dark is not sunny. The words follow the city's own
    /// sunrise and sunset — the same clock that turns the page dark — so the
    /// line under the reading never contradicts the page it sits on.
    @MainActor func testAClearSkyAfterDarkReadsClearNotSunny() {
        let snapshot = makeSnapshot(sunriseOffsetHours: -12, sunsetOffsetHours: -1, isDay: true)
        let weather = CityWeather(city: sydney, snapshot: snapshot)
        XCTAssertEqual(weather.condition, .sunny, "The fixture is a clear sky")

        XCTAssertEqual(weather.conditionDescription(), "Clear")
    }

    @MainActor func testAClearSkyByDayStillReadsSunny() {
        let snapshot = makeSnapshot(sunriseOffsetHours: -2, sunsetOffsetHours: 6, isDay: false)
        XCTAssertEqual(CityWeather(city: sydney, snapshot: snapshot).conditionDescription(), "Sunny")
    }

    /// A widget draws entries for moments still to come, so one reading can be
    /// shown by day and again after sunset. The words are for the moment
    /// drawn, not the moment fetched.
    @MainActor func testTheWordsFollowTheMomentTheyAreShownFor() {
        let snapshot = makeSnapshot(sunriseOffsetHours: -2, sunsetOffsetHours: 6, isDay: true)
        let weather = CityWeather(city: sydney, snapshot: snapshot)

        XCTAssertEqual(weather.conditionDescription(at: Date()), "Sunny")
        XCTAssertEqual(weather.conditionDescription(at: Date().addingTimeInterval(7 * 3_600)), "Clear")
    }

    @MainActor func testOnlyAClearSkyChangesItsWordsAtNight() {
        XCTAssertEqual(climyte.WeatherCondition.sunny.description(isNight: false), "Sunny")
        XCTAssertEqual(climyte.WeatherCondition.sunny.description(isNight: true), "Clear")
        XCTAssertEqual(climyte.WeatherCondition.cloudy.description(isNight: true), "Cloudy")
        XCTAssertEqual(climyte.WeatherCondition.rainy.description(isNight: true), "Rainy")
    }

    // MARK: - A saved forecast whose days have passed

    /// A forecast saved ten days ago and shown before a new one arrives — or
    /// for as long as there is no connection. Its last day used to stand in
    /// for the whole week and for today's high, UV and daylight.
    @MainActor func testAForecastWhoseDaysHaveAllPassedClaimsNothingAboutToday() {
        var snapshot = withDays(offsets: [-11, -10], highs: [21, 22])
        snapshot.hours = makeSnapshot(hourOffsets: -270 ..< -240).hours
        let weather = CityWeather(city: sydney, snapshot: snapshot)

        XCTAssertTrue(weather.dailyForecasts.isEmpty, "Days that are over are not a forecast")
        XCTAssertTrue(weather.hourlyForecasts.isEmpty, "Nor are hours that are over")
        XCTAssertNil(weather.maxTemp)
        XCTAssertNil(weather.minTemp)
        XCTAssertNil(weather.daylightSeconds)
        XCTAssertEqual(weather.uvIndex, 0, "No UV row from a day long gone")
        XCTAssertFalse(weather.coversToday)
    }

    @MainActor func testAForecastThatIncludesTodayCoversIt() {
        let weather = CityWeather(city: sydney, snapshot: TestSnapshot.make())
        XCTAssertTrue(weather.coversToday)
        XCTAssertEqual(weather.maxTemp, 26)
    }

    /// The page's theme follows the sun. When every day in a saved forecast has
    /// passed, its sun times can't say whether it is day now: judged against a
    /// sunset a week gone, the page stayed dark all day. The sun itself answers
    /// instead.
    @MainActor func testAForecastWhoseDaysHavePassedStillKnowsDayFromNight() {
        let utc = ISO8601DateFormatter()
        var snapshot = TestSnapshot.make()
        snapshot.timeZone = "Australia/Sydney"
        snapshot.days = [
            WeatherSnapshot.Day(date: utc.date(from: "2026-08-31T14:00:00Z")!, high: 20, low: 10,
                                sunrise: utc.date(from: "2026-08-31T20:10:00Z")!,
                                sunset: utc.date(from: "2026-09-01T07:40:00Z")!, uvIndex: 0),
            WeatherSnapshot.Day(date: utc.date(from: "2026-09-01T14:00:00Z")!, high: 21, low: 11,
                                sunrise: utc.date(from: "2026-09-01T20:09:00Z")!,
                                sunset: utc.date(from: "2026-09-02T07:41:00Z")!, uvIndex: 0),
        ]
        let weather = CityWeather(city: sydney, snapshot: snapshot)
        XCTAssertFalse(weather.solarDays.isEmpty, "The fixture has sun times, just old ones")

        XCTAssertFalse(weather.isNight(at: utc.date(from: "2026-09-13T02:00:00Z")!), "Midday in Sydney")
        XCTAssertTrue(weather.isNight(at: utc.date(from: "2026-09-13T14:00:00Z")!), "Midnight in Sydney")
    }

    // MARK: - The inline widget's symbol

    /// The inline Lock Screen widget shows a symbol and the temperature. A
    /// clear sky after dark is the moon; every other condition keeps its own
    /// symbol by day and by night.
    @MainActor func testEachConditionHasItsSymbol() {
        XCTAssertEqual(climyte.WeatherCondition.sunny.symbolName(isNight: false), "sun.max")
        XCTAssertEqual(climyte.WeatherCondition.sunny.symbolName(isNight: true), "moon.stars")
        XCTAssertEqual(climyte.WeatherCondition.cloudy.symbolName(isNight: true), "cloud")
        XCTAssertEqual(climyte.WeatherCondition.foggy.symbolName(isNight: false), "cloud.fog")
        XCTAssertEqual(climyte.WeatherCondition.rainy.symbolName(isNight: false), "cloud.rain")
        XCTAssertEqual(climyte.WeatherCondition.snowy.symbolName(isNight: false), "cloud.snow")
        XCTAssertEqual(climyte.WeatherCondition.stormy.symbolName(isNight: false), "cloud.bolt.rain")
    }

    /// A misspelt symbol name draws nothing, silently. Every one must exist.
    @MainActor func testEverySymbolExists() {
        let all: [climyte.WeatherCondition] = [.sunny, .cloudy, .foggy, .rainy, .snowy, .stormy]
        for condition in all {
            for night in [false, true] {
                XCTAssertNotNil(UIImage(systemName: condition.symbolName(isNight: night)),
                                "\(condition), night: \(night)")
            }
        }
    }

    /// Like the words, the symbol is for the moment the widget is drawn, so
    /// one reading shows the sun by day and the moon after sunset.
    @MainActor func testTheSymbolFollowsTheMomentItIsShownFor() {
        let snapshot = makeSnapshot(sunriseOffsetHours: -2, sunsetOffsetHours: 6, isDay: true)
        let weather = CityWeather(city: sydney, snapshot: snapshot)

        XCTAssertEqual(weather.conditionSymbol(at: Date()), "sun.max")
        XCTAssertEqual(weather.conditionSymbol(at: Date().addingTimeInterval(7 * 3_600)), "moon.stars")
    }

    // MARK: - Fixtures

    /// A reading with hours at the given offsets from the current hour, and
    /// today's sun at the given offsets from now.
    @MainActor private func makeSnapshot<S: Sequence>(
        hourOffsets: S = 0..<3,
        sunriseOffsetHours: Int = -6,
        sunsetOffsetHours: Int = 6,
        isDay: Bool = true
    ) -> WeatherSnapshot where S.Element == Int {
        var snapshot = TestSnapshot.make(isDay: isDay)
        let now = Date()
        let hourStart = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3_600).rounded(.down) * 3_600)

        snapshot.hours = hourOffsets.map { offset in
            WeatherSnapshot.Hour(date: hourStart.addingTimeInterval(TimeInterval(offset * 3_600)),
                                 temperature: 20 + Double(offset), precipitationChance: 0, precipitation: 0)
        }
        snapshot.days[1].sunrise = now.addingTimeInterval(TimeInterval(sunriseOffsetHours * 3_600))
        snapshot.days[1].sunset = now.addingTimeInterval(TimeInterval(sunsetOffsetHours * 3_600))
        return snapshot
    }

    /// A reading whose days fall the given number of days from today, in UTC.
    @MainActor private func withDays(offsets: [Int], highs: [Double]) -> WeatherSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.startOfDay(for: Date())

        var snapshot = TestSnapshot.make()
        snapshot.days = zip(offsets, highs).map { offset, high in
            WeatherSnapshot.Day(date: today.addingTimeInterval(TimeInterval(offset) * 86_400),
                                high: high, low: high - 10, sunrise: nil, sunset: nil, uvIndex: 5)
        }
        return snapshot
    }
}
