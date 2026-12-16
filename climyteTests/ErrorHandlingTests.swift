//
//  ErrorHandlingTests.swift
//  climyteTests
//

import XCTest
@testable import climyte

/// What the app does when things go wrong: failed searches, hostile input,
/// a corrupted cache, and requests racing each other.
nonisolated final class ErrorHandlingTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var cacheDirectory: URL!
    private var cache: WeatherCache!

    override func setUp() {
        super.setUp()
        suiteName = "climyteTests.ErrorHandling"
        defaults = TestDefaults.suite(suiteName)
        TestDefaults.discard(suiteName + ".legacy")
        cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("climyteErrors-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        cache = WeatherCache(directory: cacheDirectory)
    }

    override func tearDown() {
        TestDefaults.discard(suiteName)
        TestDefaults.discard(suiteName + ".legacy")
        try? FileManager.default.removeItem(at: cacheDirectory)
        defaults = nil; suiteName = nil; cacheDirectory = nil; cache = nil
        super.tearDown()
    }

    // MARK: - Search failures

    /// Zero matches and a failed request are different things and must not
    /// look the same: one means "try another name", the other "try again".
    @MainActor func testZeroResultsIsDistinguishableFromAFailure() async {
        let service = StubWeatherService()
        let viewModel = makeViewModel(service: service)

        service.searchResults = []
        viewModel.searchQuery = "Zzzz"
        await settle()
        XCTAssertEqual(viewModel.searchState, SearchState.empty)

        service.searchError = WeatherService.WeatherError.offline
        viewModel.searchQuery = "Paris"
        await settle()
        guard case .failed = viewModel.searchState else {
            return XCTFail("Expected .failed, got \(viewModel.searchState)")
        }
    }

    @MainActor func testEverySearchFailureSaysSomethingUseful() {
        let cases: [(WeatherService.WeatherError, String)] = [
            (.offline, "internet"),
            (.unavailable, "unavailable"),
            (.timedOut, "timed out"),
            (.unreachable, "reach"),
            (.insecureConnection, "Secure connection"),
        ]

        for (error, fragment) in cases {
            let message = WeatherViewModel.searchErrorMessage(for: error)
            XCTAssertTrue(message.localizedCaseInsensitiveContains(fragment),
                          "\(error) produced \"\(message)\"")
            XCTAssertFalse(message.isEmpty)
        }
    }

    /// The weather path names the URLError code; the search path used to
    /// collapse every transport fault into one anonymous sentence.
    @MainActor func testAnUnrecognisedSearchFaultNamesItsCode() {
        let message = WeatherViewModel.searchErrorMessage(
            for: WeatherService.WeatherError.networkError(URLError(.init(rawValue: -1007)))
        )
        XCTAssertTrue(message.contains("-1007"), message)
        XCTAssertFalse(message.contains("-1,007"), "An error code is an identifier, not a quantity")
    }

    @MainActor func testANonWeatherErrorStillProducesAMessage() {
        let message = WeatherViewModel.searchErrorMessage(for: CocoaError(.fileNoSuchFile))
        XCTAssertFalse(message.isEmpty)
    }

    /// Typing quickly cancels the in-flight search; the last query must win.
    @MainActor func testASupersededSearchDoesNotOverwriteTheNewerOne() async {
        let service = StubWeatherService()
        let viewModel = makeViewModel(service: service)

        service.searchResults = [suggestion("London")]
        viewModel.searchQuery = "Lon"
        // No settle: replace the query while the first search is still
        // inside its debounce.
        service.searchResults = [suggestion("Tokyo")]
        viewModel.searchQuery = "Tok"
        await settle()

        XCTAssertEqual(viewModel.searchResults.map { $0.name }, ["Tokyo"])
    }

    /// A tapped row is looked up before it is saved. When that fails the
    /// reader is told why, and nothing half-made is added.
    @MainActor func testAFailedLookUpSaysWhyAndAddsNothing() async {
        let service = StubWeatherService()
        service.lookUpError = WeatherService.WeatherError.offline
        let viewModel = makeViewModel(service: service)
        let before = viewModel.entries.count

        let place = await viewModel.lookUp(suggestion("London"))

        XCTAssertNil(place)
        XCTAssertEqual(viewModel.entries.count, before)
        XCTAssertEqual(viewModel.searchState, .failed("No internet connection."))
    }

    /// A query of only spaces is not a search. The view and the search have
    /// to agree about that, or the saved-cities list disappears and nothing
    /// takes its place.
    @MainActor func testAWhitespaceOnlyQueryIsNotASearch() async {
        let service = StubWeatherService()
        service.searchResults = [suggestion("London")]
        let viewModel = makeViewModel(service: service)

        viewModel.searchQuery = "   "
        await settle()

        XCTAssertFalse(viewModel.hasSearchQuery, "The view would show an empty results list")
        XCTAssertEqual(viewModel.searchState, SearchState.idle)
    }

    @MainActor func testARealQuerySurroundedBySpacesStillSearches() async {
        let service = StubWeatherService()
        service.searchResults = [suggestion("London")]
        let viewModel = makeViewModel(service: service)

        viewModel.searchQuery = "  London  "
        await settle()

        XCTAssertTrue(viewModel.hasSearchQuery)
        XCTAssertEqual(viewModel.searchResults.map { $0.name }, ["London"])
    }

    // MARK: - What a failure is called

    /// WeatherKit and MapKit hand a network failure back as a URLError, or as
    /// the underlying error of one of their own. Each has to reach the reader
    /// as what it is, not as "the service is unavailable".
    @MainActor func testNetworkFailuresAreRecognisedHoweverTheyArrive() {
        let offline = URLError(.notConnectedToInternet)
        let wrapped = NSError(domain: "WeatherDaemon", code: 2,
                              userInfo: [NSUnderlyingErrorKey: offline])
        let wrappedAsNSError = NSError(domain: "MKErrorDomain", code: 1, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        ])

        guard case .offline = WeatherService.weatherError(for: offline) else {
            return XCTFail("A bare URLError")
        }
        guard case .offline = WeatherService.weatherError(for: wrapped) else {
            return XCTFail("A URLError under the service's own error")
        }
        guard case .timedOut = WeatherService.weatherError(for: wrappedAsNSError) else {
            return XCTFail("An NSURLErrorDomain error under the service's own error")
        }
        guard case .unavailable = WeatherService.weatherError(for: NSError(domain: "WeatherDaemon", code: 2)) else {
            return XCTFail("A service error with no network fault in it")
        }
    }

    /// A city whose coordinates are nonsense must not ask for weather
    /// somewhere arbitrary.
    @MainActor func testAbsurdCoordinatesAreRejectedRatherThanRequested() async {
        let broken: [(String, Double, Double)] = [
            ("not a number", .nan, 0),
            ("infinite", 0, .infinity),
            ("off the globe", 91, 0),
            ("past the date line", 0, -181),
        ]

        for (label, latitude, longitude) in broken {
            let city = City(id: UUID(), name: "Nowhere", country: "Nowhere",
                            countryCode: nil, latitude: latitude, longitude: longitude)
            do {
                _ = try await WeatherService.shared.fetchWeather(for: city)
                XCTFail("Expected a throw for \(label)")
            } catch let error as WeatherService.WeatherError {
                guard case .invalidLocation = error else {
                    return XCTFail("\(label): expected .invalidLocation, got \(error)")
                }
            } catch {
                XCTFail("\(label): expected WeatherError, got \(error)")
            }
        }
    }

    // MARK: - Corrupt storage

    @MainActor func testATruncatedCacheFileReadsAsEmptyRatherThanCrashing() throws {
        cache.save(city: sydney, snapshot: TestSnapshot.make())
        let file = cacheDirectory.appendingPathComponent("cached-weather.json")

        let data = try Data(contentsOf: file)
        try data.prefix(data.count / 2).write(to: file)

        XCTAssertEqual(cache.loadAll().count, 0)
        XCTAssertNil(cache.load(for: sydney))
    }

    @MainActor func testGarbageInTheCacheFileReadsAsEmpty() throws {
        let file = cacheDirectory.appendingPathComponent("cached-weather.json")
        try Data([0xFF, 0x00, 0xFE, 0x42]).write(to: file)

        XCTAssertEqual(cache.loadAll().count, 0)
    }

    /// And the app still works afterwards: a corrupt file must not be a
    /// permanent dead end.
    @MainActor func testAWriteAfterCorruptionRecovers() throws {
        let file = cacheDirectory.appendingPathComponent("cached-weather.json")
        try Data("not json at all".utf8).write(to: file)

        cache.save(city: sydney, snapshot: TestSnapshot.make(temperature: 19))

        XCTAssertEqual(cache.load(for: sydney)?.snapshot.current.temperature, 19)
    }

    // MARK: - Requests racing each other

    @MainActor func testRapidRepeatedRefreshesSettleOnTheLastResult() async {
        let service = StubWeatherService()
        let viewModel = makeViewModel(service: service)
        let key = viewModel.entries[0].id

        for temperature in 1...20 {
            service.result = .success(makeWeather(temperature: Double(temperature)))
            await viewModel.refresh(cityKey: key)
        }

        XCTAssertEqual(viewModel.entries[0].weather?.temperature, 20)
        XCTAssertNil(viewModel.entries[0].errorMessage)
        XCTAssertFalse(viewModel.entries[0].isLoading)
    }

    @MainActor func testAddingACityWhileARefreshIsInFlightDisturbsNeither() async {
        let service = StubWeatherService()
        service.result = .success(makeWeather(temperature: 11))
        service.delayNanoseconds = 120_000_000
        let viewModel = makeViewModel(service: service)

        let first = viewModel.entries[0].id
        async let refresh: Void = viewModel.refresh(cityKey: first)
        viewModel.selectCity(PlaceResult(name: "Tokyo", country: "Japan", countryCode: "JP",
                                         latitude: 35.68, longitude: 139.65))
        await refresh

        XCTAssertEqual(viewModel.entries.count, 2)
        XCTAssertEqual(viewModel.entries.first { $0.id == first }?.weather?.temperature, 11,
                       "The in-flight result still landed on its own city")
    }

    // MARK: - Helpers

    @MainActor private var sydney: City { WeatherViewModel.defaultCity }

    @MainActor private func makeViewModel(service: WeatherFetching) -> WeatherViewModel {
        WeatherViewModel(service: service, defaults: defaults, cache: cache,
                         legacyDefaults: UserDefaults(suiteName: suiteName + ".legacy"),
                         reloader: SilentReloader(),
                         citiesSources: .init(mirror: cacheDirectory.appendingPathComponent("saved-cities.json"),
                                              backingFile: nil))
    }

    /// Longer than the 300ms debounce, so the search task has run.
    @MainActor private func settle() async {
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    @MainActor private func suggestion(_ name: String) -> PlaceSuggestion {
        PlaceSuggestion(title: name, subtitle: "Testland")
    }

    @MainActor private func makeWeather(temperature: Double) -> CityWeather {
        CityWeather(city: sydney, snapshot: TestSnapshot.make(temperature: temperature))
    }
}

private final class SilentReloader: WidgetReloading {
    func reload() {}
}

/// This file's own stub; the one in WeatherViewModelTests is private to it.
@MainActor
private final class StubWeatherService: WeatherFetching {
    var result: Result<CityWeather, Error>?
    var searchResults: [PlaceSuggestion] = []
    var searchError: Error?
    var lookUpError: Error?
    var delayNanoseconds: UInt64 = 0

    func fetchWeather(for city: City) async throws -> CityWeather {
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        switch result {
        case .success(let weather): return weather
        case .failure(let error): throw error
        case nil: throw WeatherService.WeatherError.offline
        }
    }

    func searchCities(query: String) async throws -> [PlaceSuggestion] {
        if let searchError { throw searchError }
        return searchResults
    }

    func place(for suggestion: PlaceSuggestion) async throws -> PlaceResult {
        if let lookUpError { throw lookUpError }
        return PlaceResult(name: suggestion.name, country: suggestion.detail, countryCode: nil,
                           latitude: 1, longitude: 2)
    }
}

private extension WeatherViewModel {
    /// The results of the last successful search, or none. Only these tests
    /// want the search state reduced to a list, so it lives here, not in the app.
    var searchResults: [PlaceSuggestion] {
        if case .results(let results) = searchState { return results }
        return []
    }
}
