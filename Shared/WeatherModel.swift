//
//  WeatherModel.swift
//  climyte
//
//  Created by Antigravity on 23/7/2026.
//

import Foundation
import SwiftUI

// MARK: - Color Hex Extension
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (1, 1, 1, 0)
        }

        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

// MARK: - Weather Condition
enum WeatherCondition: String, Codable {
    case sunny
    case cloudy
    case foggy
    case rainy
    case snowy
    case stormy

    /// Shown to the user, so localized rather than the raw case name.
    ///
    /// A clear sky is only sunny while the sun is up. After dark the same code
    /// reads "Clear": "Sunny" at 3 am, under a page already turned dark,
    /// contradicted the page it sat on.
    func description(isNight: Bool) -> String {
        switch self {
        case .sunny:
            return isNight
                ? String(localized: "Clear", comment: "Weather condition: a clear sky after dark")
                : String(localized: "Sunny", comment: "Weather condition")
        case .cloudy: return String(localized: "Cloudy", comment: "Weather condition")
        case .foggy: return String(localized: "Foggy", comment: "Weather condition")
        case .rainy: return String(localized: "Rainy", comment: "Weather condition")
        case .snowy: return String(localized: "Snowy", comment: "Weather condition")
        case .stormy: return String(localized: "Stormy", comment: "Weather condition")
        }
    }

    /// The SF Symbol for the condition, for the one place the app shows one:
    /// the inline Lock Screen widget, where the whole sentence crowded the
    /// date beside it. A clear sky after dark is the moon, not the sun.
    func symbolName(isNight: Bool) -> String {
        switch self {
        case .sunny: return isNight ? "moon.stars" : "sun.max"
        case .cloudy: return "cloud"
        case .foggy: return "cloud.fog"
        case .rainy: return "cloud.rain"
        case .snowy: return "cloud.snow"
        case .stormy: return "cloud.bolt.rain"
        }
    }
}

// MARK: - App Domain Models
nonisolated struct City: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let country: String

    /// ISO 3166-1 alpha-2, used to pick the city's units. Optional because
    /// cities saved before this existed decode without one.
    var countryCode: String?

    let latitude: Double
    let longitude: Double

    /// The city's IANA time zone, e.g. "Europe/Paris". Every time on its page
    /// is told in it, and WeatherKit does not say what it is. Nil for a city
    /// saved before this existed; its first fetch looks it up.
    var timeZoneIdentifier: String?

    static func == (lhs: City, rhs: City) -> Bool {
        return lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
    }
}

/// Sunrise and sunset for one day.
nonisolated struct SolarDay {
    let sunrise: Date
    let sunset: Date
}

struct CityWeather: Identifiable {
    let id: UUID
    let city: City
    let temperature: Double
    let feelsLike: Double
    let condition: WeatherCondition
    let hourlyForecasts: [HourlyForecast]

    /// The city's actual time zone, not the reader's. A zone rebuilt from one
    /// instant's UTC offset would put every date after a daylight-saving
    /// change an hour out, including the sunrise and sunset instants the
    /// widget flips its palette on.
    let timeZone: TimeZone

    /// Rain over the next hour, where Apple publishes a minute forecast.
    ///
    /// Nil everywhere else, and once a saved reading's hour has passed. The
    /// section is absent rather than empty then.
    let rainOutlook: RainOutlook?

    /// Sunrise and sunset for every day the reading covers, in order.
    ///
    /// The widget renders entries scheduled hours after the fetch that
    /// produced them and has to ask whether it is night *then*, not now.
    let solarDays: [SolarDay]
    let dailyForecasts: [DailyForecast]
    /// Today's high and low. Nil when today is not in the forecast — one
    /// saved long enough ago that its days have passed — rather than another
    /// day's figures shown as today's.
    let maxTemp: Double?
    let minTemp: Double?

    /// Whether the forecast has an entry for today at all. A saved one whose
    /// days have all passed does not, and nothing on the page should claim to
    /// be today's then.
    let coversToday: Bool
    let humidity: Int
    let windSpeed: Double
    let uvIndex: Double
    let sunriseFormatted: String
    let sunsetFormatted: String
    let visibility: Double

    let dewPoint: Double
    let windGusts: Double

    /// Rain over the next 24 hours: what the Rain row and both widgets report.
    /// Nil once a saved reading has no hours left ahead of now.
    let rainAhead: RainAhead?

    /// The highest hourly chance of rain in the next 24 hours, 0-100.
    ///
    /// Not today's figure. The day runs midnight to midnight, so its chance
    /// and total kept describing rain that had already fallen — see
    /// `RainAhead`.
    var precipitationChance: Int? { rainAhead?.chance }
    var precipitationAmount: Double? { rainAhead?.amount }
    var precipitationStart: Date? { rainAhead?.start }

    let daylightSeconds: Double?
    /// Today's daylight minus yesterday's. Nil when yesterday is unavailable.
    let daylightChangeSeconds: Double?

    /// The reading this was built from, retained so a successful fetch can be
    /// written to the cache and rebuilt later for a different moment.
    let snapshot: WeatherSnapshot

    /// Whether it is night in this city right now.
    var isNight: Bool { isNight(at: Date()) }

    /// Whether it is night in this city at `date`.
    ///
    /// Locates the day `date` actually falls in rather than assuming today's
    /// pair. Comparing a 5am entry against *today's* sunset would call every
    /// hour after this evening night, straight through tomorrow's morning.
    func isNight(at date: Date) -> Bool {
        guard !solarDays.isEmpty else {
            // No sun times at all, as under the polar night or the midnight
            // sun; the reading's own daylight flag is all that is left, and it
            // can only speak for when it was fetched.
            return !snapshot.current.isDaylight
        }

        // The most recent sunrise on or before `date`. Nothing matching means
        // `date` precedes every sunrise the reading covers, which is night.
        guard let day = solarDays.last(where: { $0.sunrise <= date }) else {
            return true
        }

        // A day or more past the last sunrise the forecast has, its sun times
        // no longer describe `date`: a saved forecast whose days have all
        // passed would otherwise judge today against a sunset a week gone and
        // keep the page dark all day. The sun itself decides instead.
        guard date.timeIntervalSince(day.sunrise) < 86_400 else {
            return !SolarPosition.isSunUp(at: date, latitude: city.latitude, longitude: city.longitude)
        }
        return date > day.sunset
    }

    /// The condition in words, for the moment it is shown.
    ///
    /// `date` matters to the widget, whose entries are drawn at moments still
    /// to come: one reading can be shown by day and again after sunset.
    func conditionDescription(at date: Date = Date()) -> String {
        condition.description(isNight: isNight(at: date))
    }

    /// The condition's symbol, for the moment it is shown. See `symbolName`.
    func conditionSymbol(at date: Date = Date()) -> String {
        condition.symbolName(isNight: isNight(at: date))
    }

    init(city: City, snapshot: WeatherSnapshot) {
        let now = Date()
        let current = snapshot.current

        self.id = UUID()
        self.city = city
        self.snapshot = snapshot
        self.temperature = current.temperature
        self.feelsLike = current.feelsLike
        self.condition = current.condition
        self.humidity = current.humidity.toInt(.towardZero)
        self.dewPoint = current.dewPoint
        self.windSpeed = current.windSpeed
        self.windGusts = current.windGusts
        self.visibility = current.visibility / 1000.0

        let cityTimeZone = TimeZone(identifier: snapshot.timeZone) ?? TimeZone.current
        self.timeZone = cityTimeZone

        // Gregorian explicitly, not Calendar.current. A reader whose Region is
        // Thailand or Saudi Arabia has a Buddhist or Hijri calendar, and
        // "today" here is the city's own Gregorian day.
        var cityCalendar = Calendar(identifier: .gregorian)
        cityCalendar.timeZone = cityTimeZone

        self.rainOutlook = snapshot.minutes.flatMap { RainOutlook(minutes: $0, now: now) }
        self.rainAhead = RainAhead(hours: snapshot.hours, now: now)

        // The reading starts with yesterday so day length can be compared
        // with it. Today is found by date, not by position: a saved reading
        // old enough for its days to have passed has no today, and taking
        // another day's high, UV or daylight put figures on screen that
        // looked right and were not today's.
        let days = snapshot.days
        let todayIndex = days.firstIndex { cityCalendar.isDate($0.date, inSameDayAs: now) }
        let today = todayIndex.map { days[$0] }

        // Day names are for reading, so this one follows the reader's locale.
        // Its calendar is still pinned: weekday names are the same either way,
        // but nothing here should depend on which calendar happens to be set.
        let dayFormatter = DateFormatter()
        dayFormatter.dateFormat = "EEE"
        dayFormatter.timeZone = cityTimeZone
        dayFormatter.calendar = cityCalendar

        // The week starts at the first day not yet over; days already gone
        // are not a forecast.
        self.dailyForecasts = days
            .filter { cityCalendar.compare($0.date, to: now, toGranularity: .day) != .orderedAscending }
            .map { day in
                DailyForecast(
                    id: day.date,
                    day: cityCalendar.isDate(day.date, inSameDayAs: now)
                        ? String(localized: "Today", comment: "Row label for today in the weekly forecast")
                        : dayFormatter.string(from: day.date),
                    minTemp: day.low,
                    maxTemp: day.high
                )
            }
        self.maxTemp = today?.high
        self.minTemp = today?.low
        self.coversToday = today != nil
        self.uvIndex = today?.uvIndex ?? 0.0

        let daylight = { (day: WeatherSnapshot.Day) in
            day.daylight(latitude: city.latitude, longitude: city.longitude)
        }
        let daylightToday = today.flatMap(daylight)
        self.daylightSeconds = daylightToday
        if let daylightToday, let todayIndex, todayIndex > 0,
           let yesterday = daylight(days[todayIndex - 1]) {
            self.daylightChangeSeconds = daylightToday - yesterday
        } else {
            self.daylightChangeSeconds = nil
        }

        // `.shortened` rather than a hardcoded "h:mm a": the header clock in
        // CurrentConditionsView already honours the reader's 12/24-hour
        // setting, and a screen showing "4:13" beside "6:00 am" is showing two
        // different clocks.
        let sunTimeStyle = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: cityTimeZone)
        self.sunriseFormatted = today?.sunrise?.formatted(sunTimeStyle).lowercased() ?? "--"
        self.sunsetFormatted = today?.sunset?.formatted(sunTimeStyle).lowercased() ?? "--"

        // Every day the reading covers, not just today: an entry rendered
        // after midnight has to be judged against that day's own sunrise.
        self.solarDays = days.compactMap { day in
            guard let sunrise = day.sunrise, let sunset = day.sunset else { return nil }
            return SolarDay(sunrise: sunrise, sunset: sunset)
        }

        // The hour in progress and the 23 after it. An hour that started up
        // to an hour ago is still the one under way.
        self.hourlyForecasts = snapshot.hours
            .filter { $0.date >= now.addingTimeInterval(-3_600) }
            .prefix(24)
            .map { hour in
                HourlyForecast(
                    id: hour.date,
                    time: hour.date.hourLabel(in: cityTimeZone),
                    startsOnTheHour: hour.date.startsOnTheHour(in: cityTimeZone),
                    temperature: hour.temperature,
                    rainChance: hour.precipitationChance
                )
            }
    }
}

extension Date {

    /// Names the hour that starts at this moment, on the city's clock: "2 pm"
    /// for a 12-hour reader, "14" for a 24-hour one.
    ///
    /// Apple's hours start on the hour in UTC, so in India, Nepal, Adelaide
    /// or Newfoundland they start at half past or quarter to. Those keep
    /// their minutes ("10:30 pm"): "10 pm" would name an hour that began half
    /// an hour earlier than the one forecast.
    nonisolated func hourLabel(in timeZone: TimeZone) -> String {
        let style = startsOnTheHour(in: timeZone)
            ? Date.FormatStyle(timeZone: timeZone).hour(.defaultDigits(amPM: .abbreviated))
            : Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        return formatted(style).lowercased()
    }

    nonisolated func startsOnTheHour(in timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.component(.minute, from: self) == 0
    }
}

/// `id` is the hour itself rather than a fresh UUID, so the same hour keeps
/// its identity across refreshes and SwiftUI animates the value change
/// instead of rebuilding every row.
struct HourlyForecast: Identifiable {
    let id: Date
    let time: String // e.g. "11 pm", or "11:30 pm" in India

    /// False where the city's hours start at half past or quarter to, whose
    /// labels carry minutes and need wider columns.
    let startsOnTheHour: Bool
    let temperature: Double

    /// The chance of rain in this hour, 0-100.
    let rainChance: Int
}

struct DailyForecast: Identifiable {
    let id: Date    // the midnight that starts the day, in the city
    let day: String // e.g. "Today", "Wed"
    let minTemp: Double
    let maxTemp: Double
}

// MARK: - City search

/// A row in the search list: a town as MapKit's completer names it, before
/// it has been looked up.
///
/// The completer lists every Springfield; a one-shot search returns only the
/// one it thinks you meant. Only the row that is tapped is looked up, so
/// typing does not spend a lookup per row.
nonisolated struct PlaceSuggestion: Identifiable, Equatable, Sendable {
    let name: String

    /// Where it is, as MapKit tells namesakes apart: "MO, United States".
    let detail: String

    /// The completer gives "Springfield, MO" over "United States"; the row
    /// shows the town alone, with the rest beside it.
    init(title: String, subtitle: String) {
        let parts = title.split(separator: ", ", maxSplits: 1).map(String.init)
        name = parts.first ?? title
        detail = (parts.dropFirst() + [subtitle]).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The suggestion's full text. Searched for, it finds the same town.
    var id: String { detail.isEmpty ? name : "\(name), \(detail)" }
}

/// A suggestion once looked up: everything needed to save the city.
nonisolated struct PlaceResult: Equatable {
    let name: String
    let country: String?
    let countryCode: String?
    let latitude: Double
    let longitude: Double
    var timeZoneIdentifier: String? = nil
}

// MARK: - A reading as fetched

/// One fetch for one city, in the app's own terms: metric units, the six
/// conditions, and instants rather than display strings.
///
/// What the cache keeps and what `CityWeather` is built from. Keeping the
/// reading rather than the built page lets a page rebuilt from the cache
/// re-resolve "today", the hours ahead and the rain timing against the
/// present moment.
nonisolated struct WeatherSnapshot: Codable, Equatable {
    /// The city's IANA time zone, e.g. "Europe/Paris".
    var timeZone: String
    var current: Current
    var hours: [Hour]

    /// From yesterday on, so today's daylight can be compared with it.
    var days: [Day]

    /// Rain minute by minute over the next hour. Nil where Apple publishes
    /// no minute forecast.
    var minutes: [Minute]?

    nonisolated struct Current: Codable, Equatable {
        var temperature: Double     // °C
        var feelsLike: Double       // °C
        var condition: WeatherCondition
        var isDaylight: Bool
        var humidity: Double        // 0-100
        var dewPoint: Double        // °C
        var windSpeed: Double       // km/h
        var windGusts: Double       // km/h
        var visibility: Double      // metres
    }

    nonisolated struct Hour: Codable, Equatable {
        /// The start of the hour.
        var date: Date
        var temperature: Double     // °C
        var precipitationChance: Int // 0-100
        var precipitation: Double   // mm
    }

    nonisolated struct Day: Codable, Equatable {
        /// The midnight that starts the day, in the city.
        var date: Date
        var high: Double            // °C
        var low: Double             // °C

        /// Nil on a day the sun does not rise, or does not set.
        var sunrise: Date?
        var sunset: Date?
        var uvIndex: Double
    }

    nonisolated struct Minute: Codable, Equatable {
        var date: Date
        var precipitationRate: Double // mm an hour
    }
}

extension WeatherSnapshot.Day {

    /// Seconds of daylight in the day.
    ///
    /// Under the midnight sun or the polar night there is no sunrise or
    /// sunset at all, and the sun's height at midday says which it is. A day
    /// with only one of the two is a polar day turning, and says nothing.
    nonisolated func daylight(latitude: Double, longitude: Double) -> Double? {
        switch (sunrise, sunset) {
        case let (sunrise?, sunset?):
            // A sunset before the sunrise is the tail of the night before's
            // daylight and the start of the next: the night is what lies
            // between them.
            let span = sunset.timeIntervalSince(sunrise)
            return span >= 0 ? span : 86_400 + span
        case (nil, nil):
            let midday = date.addingTimeInterval(43_200)
            return SolarPosition.isSunUp(at: midday, latitude: latitude, longitude: longitude) ? 86_400 : 0
        default:
            return nil
        }
    }
}

struct WeatherTheme {
    let background: Color
    let primaryText: Color
    let secondaryText: Color

    /// Secondary text on the bottom bar's glass.
    ///
    /// Glass is not the page's colour. At night it sits well above the
    /// near-black ground, around #3C3D43, and the page's grey measured 2.8:1
    /// on it. This one keeps 4.5:1 there. By day the glass is as good as
    /// white and the page's own grey already holds.
    let barSecondaryText: Color
    let dividerColor: Color

    /// The fill behind a row's swipe-to-remove button, whose label the system
    /// draws in white. By day that is the text colour; at night the text
    /// colour is near-white, so a grey that stands off the near-black ground.
    let swipeFill: Color

    /// Light or dark, for system materials. Glass takes its tint from the
    /// environment, and the page follows the city's sun rather than the
    /// phone's appearance.
    let colorScheme: ColorScheme

    /// Secondary text is a different grey in each theme, on purpose.
    ///
    /// One value cannot serve both: #727272 was picked against white, where it
    /// measures 4.81:1, and reused unchanged when the palette inverted, where
    /// it measures 3.98:1 — under the 4.5:1 that normal text needs, and 11 of
    /// the 13 styles using it are normal-sized. #808080 restores the contrast
    /// night should always have had, at 4.85:1, without lightening it so far
    /// that the supporting text competes with the reading it supports.
    static func forIsNight(_ isNight: Bool) -> WeatherTheme {
        if isNight {
            return WeatherTheme(
                background: Color(hex: "0E0F13"),
                primaryText: Color(hex: "F2F2F0"),
                secondaryText: Color(hex: "808080"),
                barSecondaryText: Color(hex: "ADADAD"),
                dividerColor: Color(hex: "F2F2F0").opacity(0.12),
                swipeFill: Color(hex: "3A3B40"),
                colorScheme: .dark
            )
        } else {
            return WeatherTheme(
                background: Color(hex: "FFFFFF"),
                primaryText: Color(hex: "1A1A1A"),
                secondaryText: Color(hex: "727272"),
                barSecondaryText: Color(hex: "727272"),
                dividerColor: Color(hex: "1A1A1A").opacity(0.12),
                swipeFill: Color(hex: "1A1A1A"),
                colorScheme: .light
            )
        }
    }
}
