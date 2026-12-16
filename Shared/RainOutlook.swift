//
//  RainOutlook.swift
//  climyte
//

import Foundation

/// Rain at one city over the next hour, in five-minute steps.
///
/// From Apple's minute forecast, which covers the next hour in some countries
/// and nowhere else. Where there is none the outlook is nil and the section
/// does not appear.
///
/// One point rather than a map: it knows what happens over the city, and rain
/// passing twenty kilometres north is invisible here.
nonisolated struct RainOutlook: Equatable {

    nonisolated struct Step: Equatable {
        let time: Date

        /// Millimetres falling in these five minutes.
        let millimetres: Double
    }

    let steps: [Step]

    static let stepMinutes = 5

    /// How far ahead to look: the hour the minute forecast covers.
    static let stepCount = 12

    static let stepsPerHour = Double(60 / stepMinutes)

    /// Below this a step is not worth drawing. Four tenths of a millimetre an
    /// hour is the line between damp air and rain.
    static let wetThreshold: Double = 0.4 / stepsPerHour

    var isDry: Bool {
        !steps.contains { $0.millimetres >= Self.wetThreshold }
    }

    /// Everything expected to fall across the window.
    var total: Double {
        steps.reduce(0) { $0 + $1.millimetres }
    }

    /// When it starts, or nil if it never does.
    var arrival: Step? {
        steps.first { $0.millimetres >= Self.wetThreshold }
    }

    /// The heaviest five minutes.
    var peak: Step? {
        steps.max { $0.millimetres < $1.millimetres }
    }

    /// The peak as a rate, which is the number people recognise.
    var peakRatePerHour: Double {
        (peak?.millimetres ?? 0) * Self.stepsPerHour
    }

    /// What the tallest bar is measured against.
    ///
    /// Scaled to the heaviest step, but never to less than two millimetres an
    /// hour, so a drizzle draws as a low bar rather than filling the chart and
    /// reading like a downpour. The absolute figures are in the line above; the
    /// bars carry only the shape.
    var scale: Double {
        max(peak?.millimetres ?? 0, 2 / Self.stepsPerHour)
    }
}

extension RainOutlook {

    /// Groups the minute forecast into five-minute steps, from the minute in
    /// progress.
    ///
    /// Returns nil when no minute is left ahead of `now`, as for a saved
    /// reading whose hour has passed.
    init?(minutes: [WeatherSnapshot.Minute], now: Date) {
        let ahead = Array(minutes
            .filter { $0.date > now.addingTimeInterval(-60) }
            .prefix(Self.stepCount * Self.stepMinutes))
        guard !ahead.isEmpty else { return nil }

        self.steps = stride(from: 0, to: ahead.count, by: Self.stepMinutes).map { start in
            let step = ahead[start..<min(start + Self.stepMinutes, ahead.count)]
            // Each minute's rate is an hour's worth; a sixtieth of it falls
            // in that minute.
            let millimetres = step.reduce(0) { $0 + max($1.precipitationRate, 0) / 60 }
            return Step(time: step[step.startIndex].date, millimetres: millimetres)
        }
    }
}

/// Rain at one city over the next 24 hours, from the hourly forecast.
///
/// What the Rain row, the Home Screen widget and the rectangular Lock Screen
/// widget report. It replaces the day's own figures, which run midnight to
/// midnight and so kept describing rain that had already fallen: London at
/// 2 pm said "76% · 1.3 mm over 4h" about rain that stopped before 5 am, when
/// every hour still to come was dry. A rolling day only ever describes hours
/// still ahead, and unlike "the rest of today" it does not go quiet late in the
/// evening about the next morning.
nonisolated struct RainAhead: Equatable {
    /// The highest hourly chance in the window, 0–100. The same measure the
    /// day's figure was — its peak hour — without the hours already gone, so
    /// the 20% threshold keeps its meaning.
    let chance: Int

    /// Everything expected to fall across the window, in millimetres.
    let amount: Double

    /// The start of the first hour with measurable rain, or nil if none is
    /// expected. Earlier than now when that hour is the one in progress.
    let start: Date?

    static let hourCount = 24

    /// A tenth of a millimetre in an hour: the least that counts as rain
    /// starting rather than damp air.
    static let wetThreshold: Double = 0.1
}

extension RainAhead {

    /// Reads the next 24 hours out of the hourly forecast.
    ///
    /// Returns nil when no hour is left ahead of `now`, as for a saved reading
    /// a day old. The row then says nothing until the next fetch, rather than
    /// describing hours long gone — the very thing this type exists to stop.
    init?(hours: [WeatherSnapshot.Hour], now: Date) {
        // The hour in progress counts: it has not finished raining yet. An hour
        // that ended before now is exactly what is being left out.
        let ahead = hours
            .filter { $0.date > now.addingTimeInterval(-3_600) }
            .prefix(Self.hourCount)
        guard !ahead.isEmpty else { return nil }

        self.chance = ahead.map(\.precipitationChance).max() ?? 0
        self.amount = ahead.reduce(0) { $0 + max($1.precipitation, 0) }
        self.start = ahead.first { $0.precipitation >= Self.wetThreshold }?.date
    }
}
