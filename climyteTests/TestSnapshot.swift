//
//  TestSnapshot.swift
//  climyteTests
//

import Foundation
@testable import climyte

/// Builds readings for tests.
///
/// Everything is in UTC, and the days start with yesterday, mirroring the real
/// request — so tests exercise the same finding of today that the app does
/// rather than a simpler shape.
enum TestSnapshot {

    static func make(
        temperature: Double = 20,
        feelsLike: Double = 20,
        isDay: Bool = true,
        condition: WeatherCondition = .sunny,
        humidity: Double = 60,
        dewPoint: Double = 10,
        windSpeed: Double = 10,
        windGusts: Double = 12,
        visibilityMetres: Double = 20_000,
        uvIndex: Double = 0,
        rainChance: Int = 0,
        rainAmount: Double = 0,
        rainHours: Double = 0,
        daylightToday: TimeInterval = 49_993,
        daylightYesterday: TimeInterval = 50_233,
        maxTemp: Double = 26,
        minTemp: Double = 15,
        hours: [WeatherSnapshot.Hour]? = nil,

        /// Millimetres in each five minutes from now, for the cases that turn
        /// on the next hour rather than on the day.
        rainSteps: [Double]? = nil
    ) -> WeatherSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let now = Date()
        let today = calendar.startOfDay(for: now)
        let yesterday = today.addingTimeInterval(-86_400)

        // Put the sun either side of now, or both behind it, so the derived
        // isNight matches what the caller asked for.
        let sunset = now.addingTimeInterval(isDay ? 3_600 : -3_600)
        let sunrise = sunset.addingTimeInterval(-daylightToday)
        let sunriseYesterday = sunrise.addingTimeInterval(-86_400)

        // Hourly rain from the top of the current hour, spread over the first
        // `rainHours` hours, starting with the one in progress.
        let hourStart = Date(timeIntervalSince1970:
            (now.timeIntervalSince1970 / 3_600).rounded(.down) * 3_600)
        let rainyHours = max(Int(rainHours.rounded()), 1)
        let generatedHours = (0..<24).map { index in
            WeatherSnapshot.Hour(
                date: hourStart.addingTimeInterval(TimeInterval(index * 3_600)),
                temperature: temperature,
                precipitationChance: rainChance,
                precipitation: index < rainyHours ? rainAmount / Double(rainyHours) : 0
            )
        }

        // Each step's millimetres as five minutes at the matching hourly rate.
        let minutes = rainSteps.map { steps in
            steps.enumerated().flatMap { step, millimetres in
                (0..<5).map { minute in
                    WeatherSnapshot.Minute(
                        date: now.addingTimeInterval(TimeInterval((step * 5 + minute) * 60)),
                        precipitationRate: millimetres * 12
                    )
                }
            }
        }

        return WeatherSnapshot(
            timeZone: "UTC",
            current: WeatherSnapshot.Current(
                temperature: temperature,
                feelsLike: feelsLike,
                condition: condition,
                isDaylight: isDay,
                humidity: humidity,
                dewPoint: dewPoint,
                windSpeed: windSpeed,
                windGusts: windGusts,
                visibility: visibilityMetres
            ),
            hours: hours ?? generatedHours,
            days: [
                WeatherSnapshot.Day(date: yesterday, high: maxTemp, low: minTemp,
                                    sunrise: sunriseYesterday,
                                    sunset: sunriseYesterday.addingTimeInterval(daylightYesterday),
                                    uvIndex: uvIndex),
                WeatherSnapshot.Day(date: today, high: maxTemp, low: minTemp,
                                    sunrise: sunrise, sunset: sunset, uvIndex: uvIndex)
            ],
            minutes: minutes
        )
    }
}
