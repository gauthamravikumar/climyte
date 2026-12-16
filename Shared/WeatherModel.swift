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

    static func from(wmoCode: Int) -> WeatherCondition {
        switch wmoCode {
        case 0, 1:
            return .sunny
        case 2, 3:
            return .cloudy
        case 45, 48:
            return .foggy
        case 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82:
            return .rainy
        case 71, 73, 75, 77, 85, 86:
            return .snowy
        case 95, 96, 99:
            return .stormy
        default:
            return .sunny
        }
    }
}

extension Array {
    /// Index access that returns nil rather than trapping. The daily arrays are
    /// parallel but the API does not guarantee they are the same length.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension Array {
    /// Bounds-checked access to an array of optionals, flattening the double
    /// optional that `self[safe:]` would otherwise produce.
    func value<T>(at index: Int) -> T? where Element == T? {
        indices.contains(index) ? self[index] : nil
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
    
    static func == (lhs: City, rhs: City) -> Bool {
        return lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
    }
}

/// Sunrise and sunset for one day, as instants rather than display strings.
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

    /// The city's actual time zone.
    ///
    /// Built from the IANA identifier where the response carries one, not from
    /// `utc_offset_seconds`. An offset is a single instant's answer: rebuild a
    /// zone from Paris's +2 in August and every date after the October
    /// transition is an hour out — which is invisible in the displayed string,
    /// because it round-trips through the same wrong offset, but wrong in the
    /// sunrise and sunset *instants* the widget flips its palette on.
    let timeZone: TimeZone

    /// Rain over the next two hours, when the response carries it.
    ///
    /// Nil for a cached response fetched before this was requested, and for
    /// anywhere the model publishes no quarter-hour data. The section is absent
    /// rather than empty in that case.
    let rainOutlook: RainOutlook?

    /// Sunrise and sunset for every day the response covers, in order.
    ///
    /// Kept as dates rather than the formatted strings alongside them, because
    /// the widget renders entries scheduled hours after the fetch that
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
    /// Nil for a response cached before hourly rain was requested.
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

    /// The response this was built from, retained so a successful fetch can be
    /// written to the cache and rebuilt later without a second parse.
    let response: WeatherResponse

    /// Whether it is night in this city right now.
    var isNight: Bool { isNight(at: Date()) }

    /// Whether it is night in this city at `date`.
    ///
    /// Locates the day `date` actually falls in rather than assuming today's
    /// pair. Comparing a 5am entry against *today's* sunset would call every
    /// hour after this evening night, straight through tomorrow's morning.
    func isNight(at date: Date) -> Bool {
        guard !solarDays.isEmpty else {
            // No parseable sun times; the reading's own daylight flag is all
            // that is left, and it can only speak for when it was fetched.
            return response.current.is_day == 0
        }

        // The most recent sunrise on or before `date`. Nothing matching means
        // `date` precedes every sunrise the response covers, which is night.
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
    
    /// A formatter for the API's own date strings.
    ///
    /// `en_US_POSIX` is the point. A bare DateFormatter inherits
    /// `Locale.current`, including its calendar — so on a device whose Region
    /// is Thailand, `string(from: Date())` yields the Buddhist year 2569 and
    /// `date(from: "2026-08-31T06:00")` reads 2026 as a Buddhist year and
    /// returns 1483. Neither then matches anything the API sent. This is a
    /// Region setting, not a language one: it fires for an English-speaking
    /// reader who has simply chosen a different region.
    private static func apiFormatter(_ format: String, in timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        formatter.timeZone = timeZone
        return formatter
    }

    init(city: City, response: WeatherResponse) {
        self.id = UUID()
        self.city = city
        self.response = response
        self.temperature = response.current.temperature_2m
        self.feelsLike = response.current.apparent_temperature
        self.condition = WeatherCondition.from(wmoCode: response.current.weather_code)
        
        let cityTimeZone = response.timezone.flatMap(TimeZone.init(identifier:))
            ?? TimeZone(secondsFromGMT: response.utc_offset_seconds)
            ?? TimeZone.current
        self.timeZone = cityTimeZone

        // Gregorian explicitly, not Calendar.current. A reader whose Region is
        // Thailand or Saudi Arabia has a Buddhist or Hijri calendar, and every
        // date here is a Gregorian one the API sent us.
        var cityCalendar = Calendar(identifier: .gregorian)
        cityCalendar.timeZone = cityTimeZone

        let isoFormatter = Self.apiFormatter("yyyy-MM-dd'T'HH:mm", in: cityTimeZone)

        self.rainOutlook = response.minutely_15.flatMap {
            RainOutlook(times: $0.time, precipitation: $0.precipitation,
                        parser: isoFormatter, now: Date())
        }
        let dateParser = Self.apiFormatter("yyyy-MM-dd", in: cityTimeZone)

        // Day names are for reading, so this one follows the reader's locale.
        // Its calendar is still pinned: weekday names are the same either way,
        // but nothing here should depend on which calendar happens to be set.
        let dayFormatter = DateFormatter()
        dayFormatter.dateFormat = "EEE"
        dayFormatter.timeZone = cityTimeZone
        dayFormatter.calendar = cityCalendar
        
        // The request asks for one past day so day length can be compared with
        // yesterday, which means index 0 is *yesterday*, not today. Find today
        // by date rather than assuming a position — that stays correct however
        // many past days are requested.
        // Dates are yyyy-MM-dd so they compare lexicographically. If today is
        // not present, take the first day at or after it — falling back to
        // index 0 would silently render yesterday as today, which looks
        // entirely plausible and is wrong.
        let todayKey = dateParser.string(from: Date())
        // Today's own entry and nothing else. A saved forecast old enough for
        // its days to have passed has no today, and taking another day's high,
        // UV or daylight instead put figures on screen that looked right and
        // were not today's.
        let todayIndex = response.daily.time.firstIndex(of: todayKey)

        // The week starts at the first day not yet over; days already gone
        // are not a forecast.
        let firstDayAhead = response.daily.time.firstIndex { $0 >= todayKey } ?? response.daily.time.count

        var dailyList: [DailyForecast] = []
        let dailyCount = min(response.daily.time.count, response.daily.temperature_2m_max.count, response.daily.temperature_2m_min.count)
        
        // Clamped: mismatched array lengths can put firstDayAhead past
        // dailyCount, and `firstDayAhead..<dailyCount` traps when reversed.
        for i in min(firstDayAhead, dailyCount)..<dailyCount {
            let dateStr = response.daily.time[i]

            // Drop a day the API has no readings for rather than charting a
            // zero, which would put a false trough in the week's ribbon.
            guard let low: Double = response.daily.temperature_2m_min.value(at: i),
                  let high: Double = response.daily.temperature_2m_max.value(at: i) else { continue }

            var dayLabel = dateStr
            if let date = dateParser.date(from: dateStr) {
                dayLabel = cityCalendar.isDateInToday(date)
                    ? String(localized: "Today", comment: "Row label for today in the weekly forecast")
                    : dayFormatter.string(from: date)
            }

            let forecast = DailyForecast(
                id: dateStr,
                day: dayLabel,
                minTemp: low,
                maxTemp: high
            )
            dailyList.append(forecast)
        }
        self.dailyForecasts = dailyList
        self.maxTemp = todayIndex.flatMap { response.daily.temperature_2m_max.value(at: $0) }
        self.minTemp = todayIndex.flatMap { response.daily.temperature_2m_min.value(at: $0) }
        self.coversToday = todayIndex != nil
        
        self.humidity = response.current.relative_humidity_2m.toInt(.towardZero)
        self.dewPoint = response.current.dew_point_2m
        self.windGusts = response.current.wind_gusts_10m

        self.rainAhead = RainAhead(
            times: response.hourly.time,
            precipitation: response.hourly.precipitation,
            probability: response.hourly.precipitation_probability,
            parser: isoFormatter,
            now: Date()
        )

        // A day holds at most 86,400 seconds of daylight; anything outside
        // that is a broken response, and the row says nothing rather than
        // report a change of a trillion minutes.
        let possibleDaylight = 0.0...86_400.0
        let daylight = { (index: Int) -> Double? in
            response.daily.daylight_duration.value(at: index).flatMap { possibleDaylight.contains($0) ? $0 : nil }
        }
        let daylightToday: Double? = todayIndex.flatMap(daylight)
        self.daylightSeconds = daylightToday
        if let daylightToday, let todayIndex,
           todayIndex > 0,
           let yesterday = daylight(todayIndex - 1) {
            self.daylightChangeSeconds = daylightToday - yesterday
        } else {
            self.daylightChangeSeconds = nil
        }
        self.windSpeed = response.current.wind_speed_10m
        self.uvIndex = todayIndex.flatMap { response.daily.uv_index_max.value(at: $0) } ?? 0.0
        self.visibility = response.current.visibility / 1000.0
        
        // `.shortened` rather than a hardcoded "h:mm a": the header clock in
        // CurrentConditionsView already honours the reader's 12/24-hour
        // setting, and a screen showing "4:13" beside "6:00 am" is showing two
        // different clocks.
        let sunTimeStyle = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: cityTimeZone)
        
        if let todayIndex, let sunriseStr: String = response.daily.sunrise.value(at: todayIndex),
           let sunriseDate = isoFormatter.date(from: sunriseStr) {
            self.sunriseFormatted = sunriseDate.formatted(sunTimeStyle).lowercased()
        } else {
            self.sunriseFormatted = "--"
        }
        
        if let todayIndex, let sunsetStr: String = response.daily.sunset.value(at: todayIndex),
           let sunsetDate = isoFormatter.date(from: sunsetStr) {
            self.sunsetFormatted = sunsetDate.formatted(sunTimeStyle).lowercased()
        } else {
            self.sunsetFormatted = "--"
        }
        
        // Every day the response covers, not just today: an entry rendered
        // after midnight has to be judged against that day's own sunrise.
        self.solarDays = zip(response.daily.sunrise, response.daily.sunset)
            .compactMap { sunrise, sunset in
                guard let sunrise, let sunset,
                      let sunriseDate = isoFormatter.date(from: sunrise),
                      let sunsetDate = isoFormatter.date(from: sunset) else { return nil }
                return SolarDay(sunrise: sunriseDate, sunset: sunsetDate)
            }
        
        // Same reasoning: "2 pm" for a 12-hour reader, "14" for a 24-hour one.
        let hourStyle = Date.FormatStyle(timeZone: cityTimeZone)
            .hour(.defaultDigits(amPM: .abbreviated))
        
        var hourlyList: [HourlyForecast] = []
        let currentEpoch = Date().timeIntervalSince1970
        let hourCount = min(response.hourly.time.count, response.hourly.temperature_2m.count)
        var parsedHours = 0
        
        for i in 0..<hourCount {
            guard parsedHours < 24 else { break }
            let timeString = response.hourly.time[i]
            
            if let date = isoFormatter.date(from: timeString) {
                // Keep only current and future hours (within a 24h window)
                // Subtract 3600s (1h) so the user gets context of the current ongoing hour
                if date.timeIntervalSince1970 >= currentEpoch - 3600 {
                    // A null hour is skipped, not fatal: the rest of the day
                    // is still worth showing.
                    guard let temperature: Double = response.hourly.temperature_2m.value(at: i) else { continue }

                    let forecast = HourlyForecast(
                        id: timeString,
                        time: date.formatted(hourStyle).lowercased(),
                        temperature: temperature,
                        rainChance: response.hourly.precipitation_probability?.value(at: i)
                    )
                    hourlyList.append(forecast)
                    parsedHours += 1
                }
            }
        }
        self.hourlyForecasts = hourlyList
    }
}

/// `id` is the raw API timestamp rather than a fresh UUID, so the same hour
/// keeps its identity across refreshes and SwiftUI animates the value change
/// instead of rebuilding every row.
struct HourlyForecast: Identifiable {
    let id: String   // e.g. "2026-07-25T23:00"
    let time: String // e.g. "11 pm"
    let temperature: Double

    /// The chance of rain in this hour, 0-100. Nil where the model publishes
    /// none, and for a response cached before it was requested.
    var rainChance: Int? = nil
}

struct DailyForecast: Identifiable {
    let id: String  // e.g. "2026-07-25"
    let day: String // e.g. "Today", "Wed"
    let minTemp: Double
    let maxTemp: Double
}

// MARK: - Open-Meteo Geocoding Decodable Structures
nonisolated struct GeocodingResponse: Decodable {
    let results: [GeocodingResult]?
}

nonisolated struct GeocodingResult: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let latitude: Double
    let longitude: Double
    let country: String?
    let country_code: String?
    let admin1: String?

    /// The county or district. Shown only to tell apart namesakes that share
    /// a state, so a response without it costs nothing.
    var admin2: String? = nil
}

// MARK: - Open-Meteo Weather Decodable Structures
nonisolated struct WeatherResponse: Codable {
    let latitude: Double
    let longitude: Double
    let utc_offset_seconds: Int

    /// The city's IANA zone, e.g. "Europe/Paris", from `timezone=auto`.
    ///
    /// Optional so that responses cached before this was requested still
    /// decode — a non-optional field here would have invalidated every
    /// reader's cache on upgrade.
    var timezone: String?
    let current: CurrentWeatherResponse
    let hourly: HourlyWeatherResponse
    let daily: DailyWeatherResponse

    /// Quarter-hour precipitation, for the next two hours.
    ///
    /// Optional for the same reason `timezone` is: every reader has a cached
    /// response from before this was asked for, and a non-optional field here
    /// would throw all of them away on upgrade.
    var minutely_15: MinutelyWeatherResponse?
}

nonisolated struct MinutelyWeatherResponse: Codable {
    let time: [String]
    let precipitation: [Double?]
}

nonisolated struct CurrentWeatherResponse: Codable {
    let temperature_2m: Double
    let apparent_temperature: Double
    let is_day: Int
    let weather_code: Int
    let relative_humidity_2m: Double
    let dew_point_2m: Double
    let wind_speed_10m: Double
    let wind_gusts_10m: Double
    let visibility: Double
}

nonisolated struct HourlyWeatherResponse: Codable {
    let time: [String]

    /// Optional for the same reason the daily arrays are: Open-Meteo sends
    /// null past the horizon of the model backing a field, and one null in a
    /// non-optional array fails the whole decode. That asymmetry meant a
    /// single missing hour cost the reader the entire city — temperature,
    /// forecast and all — reported as "Couldn't read the weather data".
    let temperature_2m: [Double?]

    /// Hourly rain and its chance, for the Rain row's next 24 hours. `var` with
    /// a nil default, which buys two things: a response cached before these
    /// were requested still decodes rather than being thrown away, and the
    /// memberwise initialiser keeps the shape the tests already call it with.
    var precipitation: [Double?]? = nil
    var precipitation_probability: [Int?]? = nil
}

nonisolated struct DailyWeatherResponse: Codable {
    let time: [String]

    /// Every value here is optional because Open-Meteo sends null past the
    /// horizon of the model backing it, and a single null in a non-optional
    /// array fails the entire decode — blanking the city rather than the one
    /// day that is missing.
    let temperature_2m_max: [Double?]
    let temperature_2m_min: [Double?]
    let sunrise: [String?]
    let sunset: [String?]
    let uv_index_max: [Double?]
    let daylight_duration: [Double?]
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
