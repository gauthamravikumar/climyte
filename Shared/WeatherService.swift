//
//  WeatherService.swift
//  climyte
//
//  Created by Antigravity on 23/7/2026.
//

import CoreLocation
import Foundation
import MapKit
import WeatherKit
import os

/// Forecasts from Apple's WeatherKit, and city search from MapKit.
final class WeatherService {
    static let shared = WeatherService()

    /// The instance the widget extension fetches with.
    ///
    /// A shorter leash than the app's: an extension that sits waiting on a
    /// slow network is killed rather than allowed to finish, and a widget with
    /// no answer should fall back to the cache quickly instead.
    static let widget = WeatherService(timeLimit: .seconds(15))

    private let timeLimit: Duration?

    init(timeLimit: Duration? = nil) {
        self.timeLimit = timeLimit
    }

    enum WeatherError: LocalizedError {
        case invalidLocation
        case unavailable
        case offline
        case timedOut
        case unreachable
        case insecureConnection
        case networkError(Error)

        var errorDescription: String? {
            switch self {
            case .invalidLocation:
                return String(localized: "The city's location is not valid.")
            case .unavailable:
                return String(localized: "The weather service is unavailable.")
            case .offline:
                return String(localized: "No internet connection.")
            case .timedOut:
                return String(localized: "The request timed out.")
            case .unreachable:
                return String(localized: "Could not reach the weather service.")
            case .insecureConnection:
                return String(localized: "The secure connection failed.")
            case .networkError(let error):
                return String(localized: "Network error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Weather

    func fetchWeather(for city: City) async throws -> CityWeather {
        // A city decoded from a corrupted store can carry NaN, infinity, or
        // coordinates off the globe. Asking about one would come back as "the
        // weather service is unavailable", blaming Apple for a question we
        // should never have asked.
        guard city.latitude.isFinite, city.longitude.isFinite,
              (-90...90).contains(city.latitude),
              (-180...180).contains(city.longitude) else {
            Log.weather.error("Refusing to fetch for out-of-range coordinates")
            throw WeatherError.invalidLocation
        }

        var city = city
        let location = CLLocation(latitude: city.latitude, longitude: city.longitude)
        let timeZone: TimeZone
        if let known = city.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) {
            timeZone = known
        } else if let found = await Self.lookUpTimeZone(at: location) {
            timeZone = found
            city.timeZoneIdentifier = found.identifier
        } else {
            // Times would be told in the reader's zone rather than the city's.
            // Wrong for a city abroad, but a page rather than an error, and
            // the next fetch looks again.
            Log.weather.error("No time zone for the city; using the device's")
            timeZone = .current
        }

        let snapshot = try await withinTimeLimit {
            try await Self.snapshot(at: location, timeZone: timeZone)
        }
        return CityWeather(city: city, snapshot: snapshot)
    }

    /// One request for everything the page shows: now, the next day by the
    /// hour, the week from yesterday, and the next hour by the minute where
    /// Apple has it.
    private nonisolated static func snapshot(at location: CLLocation,
                                             timeZone: TimeZone) async throws -> WeatherSnapshot {
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let weekAhead = calendar.date(byAdding: .day, value: 8, to: today) ?? today

        let (current, hours, days, minutes) = try await WeatherKit.WeatherService.shared.weather(
            for: location,
            including: .current,
            .hourly(startDate: now.addingTimeInterval(-3_600), endDate: now.addingTimeInterval(25 * 3_600)),
            .daily(startDate: yesterday, endDate: weekAhead),
            .minute
        )

        return WeatherSnapshot(
            timeZone: timeZone.identifier,
            current: WeatherSnapshot.Current(
                temperature: current.temperature.converted(to: .celsius).value,
                feelsLike: current.apparentTemperature.converted(to: .celsius).value,
                condition: WeatherCondition(current.condition, cloudCover: current.cloudCover),
                isDaylight: current.isDaylight,
                humidity: current.humidity * 100,
                dewPoint: current.dewPoint.converted(to: .celsius).value,
                windSpeed: current.wind.speed.converted(to: .kilometersPerHour).value,
                windGusts: (current.wind.gust ?? current.wind.speed).converted(to: .kilometersPerHour).value,
                visibility: current.visibility.converted(to: .meters).value
            ),
            hours: hours.map { hour in
                WeatherSnapshot.Hour(
                    date: hour.date,
                    temperature: hour.temperature.converted(to: .celsius).value,
                    precipitationChance: (hour.precipitationChance * 100).toInt(),
                    precipitation: hour.precipitationAmount.converted(to: .millimeters).value
                )
            },
            days: days.map { day in
                WeatherSnapshot.Day(
                    date: day.date,
                    high: day.highTemperature.converted(to: .celsius).value,
                    low: day.lowTemperature.converted(to: .celsius).value,
                    sunrise: day.sun.sunrise,
                    sunset: day.sun.sunset,
                    uvIndex: Double(day.uvIndex.value)
                )
            },
            minutes: minutes?.map { minute in
                // A rate in metres a second; an hour's worth in millimetres.
                WeatherSnapshot.Minute(
                    date: minute.date,
                    precipitationRate: minute.precipitationIntensity.converted(to: .metersPerSecond).value * 3_600_000
                )
            }
        )
    }

    /// The zone a city keeps its clocks in, for a city saved without one.
    private static func lookUpTimeZone(at location: CLLocation) async -> TimeZone? {
        do {
            return try await CLGeocoder().reverseGeocodeLocation(location).first?.timeZone
        } catch {
            Log.weather.error("Time zone lookup failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - City search

    /// Towns whose names start with `query`, in MapKit's order.
    func searchCities(query: String) async throws -> [PlaceSuggestion] {
        do {
            var seen = Set<String>()
            return try await completer.suggestions(for: query)
                .filter { seen.insert($0.id).inserted }
        } catch let error as MKError where error.code == .placemarkNotFound {
            // MapKit's way of saying "no matches", which is not a failure.
            return []
        } catch {
            throw Self.weatherError(for: error)
        }
    }

    /// Looks up the town a tapped suggestion names.
    ///
    /// ponytail: searches the suggestion's own text rather than holding on to
    /// MapKit's completion object, which cannot cross actors. Its text names
    /// one town, and MapKit's best match for it is that town.
    func place(for suggestion: PlaceSuggestion) async throws -> PlaceResult {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = suggestion.id
        request.resultTypes = .address
        request.addressFilter = MKAddressFilter(including: .locality)

        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let place = response.mapItems.lazy.compactMap(PlaceResult.init).first else {
                throw WeatherError.unavailable
            }
            return place
        } catch {
            throw Self.weatherError(for: error)
        }
    }

    private let completer = Completer()

    // MARK: - Errors

    /// Runs `work`, giving up after `timeLimit` if there is one, and maps
    /// whatever it throws onto `WeatherError`.
    private func withinTimeLimit<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        do {
            guard let timeLimit else { return try await work() }
            return try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask { try await work() }
                group.addTask {
                    try await Task.sleep(for: timeLimit)
                    throw WeatherError.timedOut
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw WeatherError.timedOut }
                return first
            }
        } catch {
            throw Self.weatherError(for: error)
        }
    }

    /// Maps a failure onto what the reader is told.
    ///
    /// A network failure arrives as a URLError, sometimes wrapped as the
    /// underlying error of WeatherKit's or MapKit's own. Anything else is the
    /// service declining to answer.
    nonisolated static func weatherError(for error: Error) -> WeatherError {
        if let error = error as? WeatherError { return error }

        let nsError = error as NSError
        let urlError = (error as? URLError)
            ?? (nsError.userInfo[NSUnderlyingErrorKey] as? URLError)
            ?? (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap { underlying in
                underlying.domain == NSURLErrorDomain ? URLError(URLError.Code(rawValue: underlying.code)) : nil
            }
            ?? (nsError.domain == NSURLErrorDomain ? URLError(URLError.Code(rawValue: nsError.code)) : nil)

        guard let urlError else {
            // Log the raw error: the user-facing message is deliberately plain,
            // but the domain and code are what identify the fault.
            Log.weather.error("Weather service error \(nsError.domain, privacy: .public) \(nsError.code): \(error.localizedDescription)")
            return .unavailable
        }

        Log.weather.error("URLError \(urlError.code.rawValue): \(urlError.localizedDescription)")
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost,
             .dataNotAllowed, .internationalRoamingOff:
            return .offline
        case .timedOut:
            return .timedOut
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .resourceUnavailable:
            return .unreachable
        case .secureConnectionFailed, .serverCertificateUntrusted,
             .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .appTransportSecurityRequiresSecureConnection:
            return .insecureConnection
        default:
            return .networkError(urlError)
        }
    }
}

// MARK: - From Apple's terms to the app's

extension WeatherCondition {

    /// Apple's thirty-odd conditions, in the app's six.
    ///
    /// Wind and temperature conditions ("Breezy", "Hot") say nothing about
    /// the sky, so the cloud cover decides those.
    nonisolated init(_ condition: WeatherKit.WeatherCondition, cloudCover: Double) {
        switch condition {
        case .clear, .mostlyClear:
            self = .sunny
        case .partlyCloudy, .mostlyCloudy, .cloudy:
            self = .cloudy
        case .foggy, .haze, .smoky, .blowingDust:
            self = .foggy
        case .drizzle, .rain, .heavyRain, .sunShowers, .freezingDrizzle, .freezingRain:
            self = .rainy
        case .flurries, .sunFlurries, .snow, .heavySnow, .blowingSnow, .blizzard,
             .sleet, .wintryMix:
            self = .snowy
        case .isolatedThunderstorms, .scatteredThunderstorms, .thunderstorms,
             .strongStorms, .tropicalStorm, .hurricane, .hail:
            self = .stormy
        case .breezy, .windy, .hot, .frigid:
            self = cloudCover >= 0.5 ? .cloudy : .sunny
        @unknown default:
            self = cloudCover >= 0.5 ? .cloudy : .sunny
        }
    }
}

extension PlaceResult {

    /// A search result as the app keeps it. Nil for one with no name to show.
    init?(_ item: MKMapItem) {
        let place = item.placemark
        guard let name = place.locality ?? item.name else { return nil }
        self.init(
            name: name,
            country: place.country,
            countryCode: place.isoCountryCode,
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            timeZoneIdentifier: item.timeZone?.identifier
        )
    }
}

/// MapKit's type-ahead search, asked one fragment at a time.
///
/// The completer answers through a delegate; this turns that into one awaited
/// call. A newer fragment supersedes an older one still waiting.
private final class Completer: NSObject, MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    private var waiting: CheckedContinuation<[PlaceSuggestion], Error>?

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        completer.addressFilter = MKAddressFilter(including: .locality)
    }

    func suggestions(for fragment: String) async throws -> [PlaceSuggestion] {
        try await withCheckedThrowingContinuation { continuation in
            waiting?.resume(throwing: CancellationError())
            waiting = continuation
            // The completer stays silent when the fragment has not changed,
            // as on a retry, so clear it first.
            completer.queryFragment = ""
            completer.queryFragment = fragment
        }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        waiting?.resume(returning: completer.results.map { PlaceSuggestion(title: $0.title, subtitle: $0.subtitle) })
        waiting = nil
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        waiting?.resume(throwing: error)
        waiting = nil
    }
}
