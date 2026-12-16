//
//  RainOutlookTests.swift
//  climyteTests
//

import XCTest
@testable import climyte

nonisolated final class RainOutlookTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_788_960_000)

    // MARK: - Reading the minute forecast

    /// Minutes already over are not an outlook. The minute in progress is
    /// kept: it has not finished raining yet.
    @MainActor func testMinutesBeforeNowAreDropped() throws {
        let minutes = (-10..<10).map { minute(at: $0, rate: $0 < 0 ? 600 : 12) }
        let outlook = try XCTUnwrap(RainOutlook(minutes: minutes, now: now))

        XCTAssertEqual(outlook.steps.count, 2)
        XCTAssertEqual(outlook.steps[0].millimetres, 1, accuracy: 0.0001)
        XCTAssertEqual(outlook.steps[0].time, now)
    }

    @MainActor func testNoMoreThanAnHourIsKept() throws {
        let outlook = try XCTUnwrap(RainOutlook(minutes: (0..<90).map { minute(at: $0, rate: 1) }, now: now))
        XCTAssertEqual(outlook.steps.count, RainOutlook.stepCount)
    }

    /// Each minute's rate is an hour's worth, so five minutes at 0, 6, 12, 18
    /// and 24 mm an hour put down a millimetre between them.
    @MainActor func testFiveMinutesMakeOneStep() throws {
        let rates: [Double] = [0, 6, 12, 18, 24]
        let outlook = try XCTUnwrap(RainOutlook(
            minutes: rates.enumerated().map { minute(at: $0.offset, rate: $0.element) }, now: now))

        XCTAssertEqual(outlook.steps.count, 1)
        XCTAssertEqual(outlook.steps[0].millimetres, 1, accuracy: 0.0001)
    }

    /// A negative rate is meaningless and would draw a bar hanging below the
    /// baseline.
    @MainActor func testNegativeRatesCountAsDry() throws {
        let outlook = try XCTUnwrap(make([-3, 0.2]))
        XCTAssertEqual(outlook.steps[0].millimetres, 0)
    }

    @MainActor func testAnEmptyOrEntirelyPastHourGivesNothing() {
        XCTAssertNil(RainOutlook(minutes: [], now: now))
        XCTAssertNil(RainOutlook(minutes: (-90 ..< -30).map { minute(at: $0, rate: 5) }, now: now))
    }

    // MARK: - What the strip says

    /// Four tenths of a millimetre an hour is the line between damp air and
    /// rain: a thirtieth of a millimetre in five minutes.
    @MainActor func testDryMeansNoStepReachesTheThreshold() throws {
        let damp = try XCTUnwrap(make([0.02, 0.03]))
        XCTAssertTrue(damp.isDry)

        let wet = try XCTUnwrap(make([0, 0.04]))
        XCTAssertFalse(wet.isDry)
    }

    @MainActor func testTotalIsEverythingExpectedToFall() throws {
        let outlook = try XCTUnwrap(make([0.3, 0.5, 0.8, 0.1]))
        XCTAssertEqual(outlook.total, 1.7, accuracy: 0.0001)
    }

    @MainActor func testArrivalIsTheFirstWetStepNotTheHeaviest() throws {
        let outlook = try XCTUnwrap(make([0, 0.2, 4.0]))

        XCTAssertEqual(outlook.arrival?.millimetres ?? 0, 0.2, accuracy: 0.0001)
        XCTAssertEqual(outlook.peak?.millimetres ?? 0, 4.0, accuracy: 0.0001)
    }

    /// The rate is the number people recognise, and five minutes' fall is
    /// twelve times as much in an hour. Reporting the step as though it were an
    /// hourly rate would understate a downpour twelvefold.
    @MainActor func testPeakRateIsPerHourNotPerStep() throws {
        let outlook = try XCTUnwrap(make([0.25, 0.5]))
        XCTAssertEqual(outlook.peakRatePerHour, 6.0, accuracy: 0.0001)
    }

    /// Scaling purely to the heaviest step would draw a drizzle at full height,
    /// where it reads as a downpour.
    @MainActor func testDrizzleDoesNotFillTheChart() throws {
        let drizzle = try XCTUnwrap(make([0.05, 0.1]))
        XCTAssertEqual(drizzle.scale, 2.0 / 12, accuracy: 0.0001, "two millimetres an hour at least")

        let downpour = try XCTUnwrap(make([1, 3]))
        XCTAssertEqual(downpour.scale, 3, accuracy: 0.0001,
                       "past the floor the chart scales to what is actually falling")
    }

    // MARK: - The next 24 hours

    /// London at 2 pm: every drop fell before 5 am. None of it may count.
    @MainActor func testRainThatHasAlreadyFallenIsLeftOut() throws {
        let rain: [Double] = [0.4, 0.2, 0, 0.6, 0.1] + Array(repeating: 0.0, count: 19)
        let chance: [Int] = [62, 71, 76, 76, 69] + Array(repeating: 0, count: 19)
        let ahead = try XCTUnwrap(hours(from: -10, rain: rain, chance: chance))

        XCTAssertEqual(ahead.chance, 0)
        XCTAssertEqual(ahead.amount, 0, accuracy: 0.0001)
        XCTAssertNil(ahead.start)
    }

    /// The hour already under way has not finished raining.
    @MainActor func testTheHourInProgressCounts() throws {
        let ahead = try XCTUnwrap(hours(from: 0, rain: [2, 0], chance: [90, 0]))

        XCTAssertEqual(ahead.amount, 2, accuracy: 0.0001)
        XCTAssertEqual(ahead.chance, 90)
        XCTAssertEqual(ahead.start, now.addingTimeInterval(-20 * 60), "that hour began before now")
    }

    @MainActor func testOnlyTwentyFourHoursCount() throws {
        let ahead = try XCTUnwrap(hours(from: 0, rain: Array(repeating: 1, count: 48),
                                        chance: Array(repeating: 50, count: 48)))
        XCTAssertEqual(ahead.amount, 24, accuracy: 0.0001)
    }

    /// The same measure the day's figure used — its peak hour — so the 20%
    /// threshold keeps its meaning.
    @MainActor func testTheChanceIsTheHighestHourAhead() throws {
        let ahead = try XCTUnwrap(hours(from: 0, rain: [0, 0, 0], chance: [10, 80, 30]))
        XCTAssertEqual(ahead.chance, 80)
    }

    @MainActor func testTheStartIsTheFirstMeasurableRainNotTheFirstDamp() throws {
        let ahead = try XCTUnwrap(hours(from: 0, rain: [0, 0.05, 0.3, 2], chance: [0, 20, 60, 90]))
        XCTAssertEqual(ahead.start, now.addingTimeInterval(TimeInterval((-20 + 120) * 60)))
    }

    /// A saved reading a day old has no hours left ahead. Nothing beats a
    /// guess from hours long gone.
    @MainActor func testAReadingWithNoHoursAheadGivesNothing() {
        XCTAssertNil(hours(from: -30, rain: [1, 1], chance: [50, 50]))
        XCTAssertNil(RainAhead(hours: [], now: now))
    }

    // MARK: - Helpers

    @MainActor private func minute(at offset: Int, rate: Double) -> WeatherSnapshot.Minute {
        WeatherSnapshot.Minute(date: now.addingTimeInterval(TimeInterval(offset * 60)), precipitationRate: rate)
    }

    /// Five-minute steps from now holding the given millimetres each.
    @MainActor private func make(_ millimetres: [Double]) -> RainOutlook? {
        let minutes = millimetres.enumerated().flatMap { step, amount in
            (0..<5).map { minute(at: step * 5 + $0, rate: amount * 12) }
        }
        return RainOutlook(minutes: minutes, now: now)
    }

    /// Hours on the hour, starting `first` hours from the one in progress.
    /// `now` is twenty minutes past the hour.
    @MainActor private func hours(from first: Int, rain: [Double], chance: [Int]) -> RainAhead? {
        let hours = rain.indices.map { index in
            WeatherSnapshot.Hour(
                date: now.addingTimeInterval(TimeInterval((-20 + 60 * (first + index)) * 60)),
                temperature: 15,
                precipitationChance: chance[index],
                precipitation: rain[index]
            )
        }
        return RainAhead(hours: hours, now: now)
    }
}
