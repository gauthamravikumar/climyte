//
//  WeatherViewModelTests.swift
//  climyteTests
//

import XCTest
import CoreLocation
@testable import climyte

nonisolated final class WeatherViewModelTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var cacheDirectory: URL!
    private var cache: WeatherCache!
    private var legacyDefaults: UserDefaults!
    private var legacySuiteName: String!
    private var citiesMirror: URL!

    override func setUp() {
        super.setUp()
        // An isolated suite and cache directory so tests never read or clobber
        // the real app's state, and can't leak into each other.
        suiteName = "climyteTests.WeatherViewModel"
        defaults = TestDefaults.suite(suiteName)

        legacySuiteName = "climyteTests.WeatherViewModel.legacy"
        legacyDefaults = TestDefaults.suite(legacySuiteName)

        cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("climyteTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        cache = WeatherCache(directory: cacheDirectory)

        // The mirror belongs to this suite. Left at its default it is the real
        // app's, and every test would answer for every other.
        citiesMirror = cacheDirectory.appendingPathComponent("saved-cities.json")
    }

    override func tearDown() {
        TestDefaults.discard(suiteName)
        TestDefaults.discard(legacySuiteName)
        try? FileManager.default.removeItem(at: cacheDirectory)
        defaults = nil
        suiteName = nil
        cacheDirectory = nil
        cache = nil
        citiesMirror = nil
        legacyDefaults = nil
        legacySuiteName = nil
        super.tearDown()
    }

    // MARK: - Saved cities

    @MainActor func testDefaultsToSydneyWhenNothingIsPersisted() {
        let viewModel = makeViewModel()

        XCTAssertEqual(viewModel.entries.count, 1)
        XCTAssertEqual(viewModel.entries.first?.city.name, "Sydney")
        XCTAssertEqual(viewModel.selectedCityKey, viewModel.entries.first?.id)
    }

    @MainActor func testLoadsPersistedCitiesInOrder() throws {
        let cities = [paris, tokyo]
        defaults.set(try JSONEncoder().encode(cities), forKey: "saved_cities")

        let viewModel = makeViewModel()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Paris", "Tokyo"])
        XCTAssertEqual(viewModel.selectedCityKey, paris.key)
    }

    /// Anyone upgrading from the single-city build should keep their city
    /// rather than being silently reset to Sydney.
    @MainActor func testMigratesTheLegacySingleCityKey() throws {
        defaults.set(try JSONEncoder().encode(paris), forKey: "saved_active_city")

        let viewModel = makeViewModel()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Paris"])
    }

    // MARK: - A read that fails is not an empty list

    /// The bug this pins destroyed data on launch with no user action. The
    /// saved list read as absent, the fallback city stood in for it, and the
    /// cache was pruned against that fallback — deleting every other city's
    /// reading. The read failing is not evidence that a city was removed.
    @MainActor func testAFailedReadDoesNotPruneTheWeatherCache() throws {
        cache.save(city: paris, snapshot: makeSnapshot(temperature: 12))
        cache.save(city: tokyo, snapshot: makeSnapshot(temperature: 20))
        defaults.set(Data("not a list this build can read".utf8), forKey: "saved_cities")

        _ = makeViewModel()

        XCTAssertEqual(Set(cache.loadAll().map(\.city.name)), ["Paris", "Tokyo"],
                       "A cache may only be pruned against a list we actually read")
    }

    /// The same launch must still leave the reader with a usable app.
    @MainActor func testAFailedReadStillShowsSomething() throws {
        defaults.set(Data("not a list this build can read".utf8), forKey: "saved_cities")

        let viewModel = makeViewModel()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Sydney"])
    }

    /// A reader who genuinely has no cities is a different case, and pruning
    /// is correct there.
    @MainActor func testAnEmptyStoreStillPrunes() throws {
        cache.save(city: paris, snapshot: makeSnapshot(temperature: 12))

        _ = makeViewModel()

        XCTAssertTrue(cache.loadAll().isEmpty,
                      "Nothing saved means nothing in the cache belongs to a saved city")
    }

    // MARK: - Current location

    /// The located city is put in front when it is new to the list — that is
    /// the whole reason to surface it.
    @MainActor func testANewlyLocatedCityIsPlacedFirstAndSelected() async throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")
        let viewModel = makeViewModel(locatedAt: berlinPlace)

        await viewModel.loadWeatherOnLaunch()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Berlin", "Paris", "Tokyo"])
        XCTAssertTrue(viewModel.entries[0].isCurrentLocation)
        XCTAssertEqual(viewModel.selectedCityKey, viewModel.entries[0].id)
    }

    /// A city already in the list keeps the place the reader gave it. It used
    /// to be dragged to the front on every launch, which would silently undo a
    /// reordering the moment CoreLocation answered.
    @MainActor func testALocatedCityAlreadySavedKeepsItsPosition() async throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")
        let viewModel = makeViewModel(locatedAt: tokyoPlace, coordinate: tokyoCoordinate)

        await viewModel.loadWeatherOnLaunch()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Paris", "Tokyo"],
                       "Being where you are is not a reason to reorder the list")
        XCTAssertTrue(viewModel.entries[1].isCurrentLocation)
        XCTAssertEqual(viewModel.selectedCityKey, viewModel.entries[1].id)
    }

    /// Where the reader is gets saved, and sent to the weather service, only
    /// to about a kilometre: the accuracy the app asks CoreLocation for, and
    /// all a forecast needs. The full fix pinned down their street.
    @MainActor func testTheLocatedCityIsKeptToAboutAKilometre() async throws {
        let precise = CLLocation(latitude: 52.516_274_9, longitude: 13.377_704_3)
        let viewModel = makeViewModel(locatedAt: berlinPlace, coordinate: precise)

        await viewModel.loadWeatherOnLaunch()

        let located = try XCTUnwrap(viewModel.entries.first(where: \.isCurrentLocation)).city
        XCTAssertEqual(located.latitude, 52.52)
        XCTAssertEqual(located.longitude, 13.38)
    }

    /// Travelling replaces the located entry rather than collecting one per
    /// trip.
    @MainActor func testMovingReplacesThePreviousLocatedCity() async throws {
        let viewModel = makeViewModel(locatedAt: berlinPlace)
        await viewModel.loadWeatherOnLaunch()
        XCTAssertEqual(viewModel.entries.filter(\.isCurrentLocation).count, 1)

        locationProvider.location = tokyoCoordinate
        geocoder.result = .success(tokyoPlace)
        await viewModel.loadWeatherOnLaunch()

        XCTAssertEqual(viewModel.entries.filter(\.isCurrentLocation).map(\.city.name), ["Tokyo"])
        XCTAssertFalse(viewModel.entries.contains { $0.city.name == "Berlin" },
                       "The old located city should not linger once it is not where you are")
    }

    /// Sydney is only a stand-in until the reader's own city is known. Kept, a
    /// new install in Berlin opened with a city nobody had chosen beside it.
    @MainActor func testTheStandInCityGivesWayToTheLocatedOne() async throws {
        let viewModel = makeViewModel(locatedAt: berlinPlace)

        await viewModel.loadWeatherOnLaunch()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Berlin"])
        XCTAssertEqual(try savedNames(), ["Berlin"])
    }

    @MainActor func testTheStandInCityStaysWhenThereIsNoLocation() async throws {
        let viewModel = makeViewModel(authorization: .denied)

        await viewModel.loadWeatherOnLaunch()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Sydney"],
                       "With nowhere better to show, the stand-in is all there is")
    }

    /// A fix never lands on the same coordinates twice. Keyed by where it
    /// fell, the located city was a new one each launch: a second "Tokyo"
    /// beside the saved one.
    @MainActor func testAFixElsewhereInASavedCityIsThatCity() async throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")
        let acrossTown = CLLocation(latitude: 35.70, longitude: 139.70)
        let viewModel = makeViewModel(locatedAt: tokyoPlace, coordinate: acrossTown)

        await viewModel.loadWeatherOnLaunch()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Paris", "Tokyo"])
        XCTAssertTrue(viewModel.entries[1].isCurrentLocation)
        XCTAssertEqual(viewModel.entries[1].id, tokyo.key,
                       "The saved city keeps its key, and so its cached reading")
    }

    /// Location used to be asked for once, at launch. Someone who flew and
    /// reopened the app from the background kept the city they had left.
    @MainActor func testReturningToTheAppFollowsTheReaderSomewhereNew() async throws {
        let viewModel = makeViewModel(locatedAt: berlinPlace)
        await viewModel.loadWeatherOnLaunch()

        locationProvider.location = tokyoCoordinate
        geocoder.result = .success(tokyoPlace)
        await viewModel.refreshOnForeground()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Tokyo"])
        XCTAssertEqual(viewModel.selectedEntry?.city.name, "Tokyo")
    }

    /// Having moved is not a reason to turn the page someone is reading.
    @MainActor func testReturningDoesNotTurnThePageTheReaderIsOn() async throws {
        defaults.set(try JSONEncoder().encode([paris]), forKey: "saved_cities")
        let viewModel = makeViewModel(locatedAt: berlinPlace)
        await viewModel.loadWeatherOnLaunch()
        viewModel.selectEntry(viewModel.entries[1])

        locationProvider.location = tokyoCoordinate
        geocoder.result = .success(tokyoPlace)
        await viewModel.refreshOnForeground()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Tokyo", "Paris"])
        XCTAssertEqual(viewModel.selectedEntry?.city.name, "Paris")
    }

    /// A widget opens its own city's page, and finding the reader's location
    /// a moment later does not turn the page back to theirs.
    @MainActor func testAWidgetLinkOpensItsCityAndLocationDoesNotTakeItBack() async throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")
        let viewModel = makeViewModel(locatedAt: berlinPlace)

        XCTAssertTrue(viewModel.showCity(linkedBy: try XCTUnwrap(CityLink.url(for: tokyo))))
        await viewModel.loadWeatherOnLaunch()

        XCTAssertEqual(viewModel.selectedEntry?.city.name, "Tokyo")
        XCTAssertEqual(viewModel.entries.first?.city.name, "Berlin", "The located city is still added")
    }

    @MainActor func testALinkToACityNoLongerSavedIsIgnored() throws {
        defaults.set(try JSONEncoder().encode([paris]), forKey: "saved_cities")
        let viewModel = makeViewModel()

        XCTAssertFalse(viewModel.showCity(linkedBy: try XCTUnwrap(CityLink.url(for: tokyo))))
        XCTAssertFalse(viewModel.showCity(linkedBy: try XCTUnwrap(URL(string: "https://example.com/city?key=1,2"))))
        XCTAssertEqual(viewModel.selectedEntry?.city.name, "Paris")
    }

    @MainActor func testARefusedLocationIsRecordedSoTheListCanSaySo() async throws {
        defaults.set(try JSONEncoder().encode([paris]), forKey: "saved_cities")
        let viewModel = makeViewModel(authorization: .denied)

        await viewModel.loadWeatherOnLaunch()

        XCTAssertTrue(viewModel.locationAccessRefused)
        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Paris"])
    }

    /// A failed fix is not a refusal, and must not be reported as one — the
    /// reader would be sent to Settings to change something already correct.
    @MainActor func testAFailedFixIsNotReportedAsARefusal() async throws {
        defaults.set(try JSONEncoder().encode([paris]), forKey: "saved_cities")
        let viewModel = makeViewModel(authorization: .authorizedWhenInUse)
        geocoder.result = .success(nil)

        await viewModel.loadWeatherOnLaunch()

        XCTAssertFalse(viewModel.locationAccessRefused)
    }

    // MARK: - Reordering

    /// `destination` is an insertion point in the pre-move list, so moving a
    /// row down by one means a destination two past its own index. Getting
    /// this wrong is a no-op rather than a crash, which is why it is pinned.
    @MainActor func testMovingACityDownReordersAndPersists() throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo, berlin]), forKey: "saved_cities")
        let viewModel = makeViewModel()

        viewModel.moveCities(from: IndexSet(integer: 0), to: 2)

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Tokyo", "Paris", "Berlin"])
        XCTAssertEqual(try savedNames(), ["Tokyo", "Paris", "Berlin"])
    }

    @MainActor func testMovingACityUpReordersAndPersists() throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo, berlin]), forKey: "saved_cities")
        let viewModel = makeViewModel()

        viewModel.moveCities(from: IndexSet(integer: 2), to: 0)

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Berlin", "Paris", "Tokyo"])
        XCTAssertEqual(try savedNames(), ["Berlin", "Paris", "Tokyo"])
    }

    /// The order is the pager's order, but which city is on screen shouldn't
    /// change underneath someone who only dragged a row.
    @MainActor func testMovingDoesNotChangeTheSelectedCity() throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo, berlin]), forKey: "saved_cities")
        let viewModel = makeViewModel()
        viewModel.selectEntry(viewModel.entries[1])

        viewModel.moveCities(from: IndexSet(integer: 0), to: 3)

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Tokyo", "Berlin", "Paris"])
        XCTAssertEqual(viewModel.selectedCityKey, tokyo.key)
    }

    @MainActor func testMovingSeveralCitiesKeepsThemTogetherAndInOrder() throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo, berlin]), forKey: "saved_cities")
        let viewModel = makeViewModel()

        viewModel.moveCities(from: IndexSet([0, 1]), to: 3)

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Berlin", "Paris", "Tokyo"])
    }

    /// A drag that ends where it started shouldn't write to disk or reload the
    /// widget for nothing.
    @MainActor func testMovingACityOntoItselfChangesNothing() throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")
        let reloader = CountingReloader()
        let viewModel = makeViewModel(reloader: reloader)
        let before = reloader.count

        viewModel.moveCities(from: IndexSet(integer: 0), to: 0)
        viewModel.moveCities(from: IndexSet(integer: 0), to: 1)

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Paris", "Tokyo"])
        XCTAssertEqual(reloader.count, before)
    }

    @MainActor func testMovingAnOutOfRangeIndexIsIgnored() throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")
        let viewModel = makeViewModel()

        viewModel.moveCities(from: IndexSet(integer: 7), to: 0)

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Paris", "Tokyo"])
    }

    @MainActor func testSelectingASearchResultAppendsAndSelectsIt() {
        let viewModel = makeViewModel()

        viewModel.selectCity(makeTokyoResult())

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Sydney", "Tokyo"])
        XCTAssertEqual(viewModel.selectedCityKey, tokyo.key)
        XCTAssertEqual(viewModel.searchQuery, "")
    }

    /// Adding a city you already have should move to it, not duplicate it.
    @MainActor func testSelectingAnAlreadySavedCitySelectsRatherThanDuplicates() {
        let viewModel = makeViewModel()
        viewModel.selectCity(makeTokyoResult())
        XCTAssertEqual(viewModel.entries.count, 2)

        viewModel.selectCity(makeTokyoResult())

        XCTAssertEqual(viewModel.entries.count, 2)
        XCTAssertEqual(viewModel.selectedCityKey, tokyo.key)
    }

    @MainActor func testSavedCitiesPersistAcrossLaunches() {
        let viewModel = makeViewModel()
        viewModel.selectCity(makeTokyoResult())

        XCTAssertEqual(makeViewModel().entries.map(\.city.name), ["Sydney", "Tokyo"])
    }

    @MainActor func testRemovingACitySelectsANeighbourAndPersists() {
        let viewModel = makeViewModel()
        viewModel.selectCity(makeTokyoResult())
        XCTAssertEqual(viewModel.selectedCityKey, tokyo.key)

        viewModel.removeCity(viewModel.entries[1])

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Sydney"])
        XCTAssertEqual(viewModel.selectedCityKey, viewModel.entries[0].id)
        XCTAssertEqual(makeViewModel().entries.map(\.city.name), ["Sydney"])
    }

    /// An app with no cities has nothing to show and no way back.
    @MainActor func testTheLastCityCannotBeRemoved() {
        let viewModel = makeViewModel()

        XCTAssertFalse(viewModel.canRemoveCities)
        viewModel.removeCity(viewModel.entries[0])

        XCTAssertEqual(viewModel.entries.count, 1)
    }

    @MainActor func testRemovingACityPrunesItsCachedWeather() {
        let viewModel = makeViewModel()
        viewModel.selectCity(makeTokyoResult())
        cache.save(city: tokyo, snapshot: makeSnapshot(temperature: 8))
        XCTAssertNotNil(cache.load(for: tokyo))

        viewModel.removeCity(viewModel.entries[1])

        XCTAssertNil(cache.load(for: tokyo), "Removed cities shouldn't leave payloads on disk")
    }

    /// Moving storage into the App Group must not lose cities that were saved
    /// before it existed — an upgrade that silently resets to Sydney would be
    /// invisible in testing and infuriating in use.
    @MainActor func testCitiesSavedBeforeTheAppGroupAreMigrated() throws {
        legacyDefaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")
        XCTAssertNil(defaults.data(forKey: "saved_cities"), "Shared suite starts empty")

        let viewModel = makeViewModel()

        XCTAssertEqual(viewModel.entries.map(\.city.name), ["Paris", "Tokyo"])
        XCTAssertNotNil(defaults.data(forKey: "saved_cities"),
                        "Migrated data should now live in the shared suite")
    }

    /// The single-city key predates both the list and the App Group, so it has
    /// to survive two migrations in one hop.
    @MainActor func testTheLegacySingleCityKeyMigratesThroughTheAppGroup() throws {
        legacyDefaults.set(try JSONEncoder().encode(paris), forKey: "saved_active_city")

        XCTAssertEqual(makeViewModel().entries.map(\.city.name), ["Paris"])
    }

    /// Migration runs on every launch, not just the first, so it must never
    /// overwrite cities already in shared storage.
    @MainActor func testMigrationDoesNotOverwriteExistingSharedCities() throws {
        legacyDefaults.set(try JSONEncoder().encode([paris]), forKey: "saved_cities")
        defaults.set(try JSONEncoder().encode([tokyo]), forKey: "saved_cities")

        XCTAssertEqual(makeViewModel().entries.map(\.city.name), ["Tokyo"])
    }

    // MARK: - Fetching

    @MainActor func testSuccessfulFetchPublishesWeatherAgainstItsOwnEntry() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather())
        let viewModel = makeViewModel(service: service)
        let key = viewModel.entries[0].id

        await viewModel.refresh(cityKey: key)

        XCTAssertNotNil(viewModel.entries[0].weather)
        XCTAssertNil(viewModel.entries[0].errorMessage)
        XCTAssertFalse(viewModel.entries[0].isLoading)
        XCTAssertNotNil(viewModel.entries[0].lastUpdated)
    }

    @MainActor func testOfflineErrorSurfacesAsAUserFacingMessage() async {
        let service = StubWeatherService()
        service.result = .failure(WeatherService.WeatherError.offline)
        let viewModel = makeViewModel(service: service)

        await viewModel.refresh(cityKey: viewModel.entries[0].id)

        XCTAssertEqual(viewModel.entries[0].errorMessage, "No internet connection.")
        XCTAssertNil(viewModel.entries[0].weather)
        XCTAssertFalse(viewModel.entries[0].isLoading)
    }

    @MainActor func testAnUnavailableServiceSurfacesAsAUserFacingMessage() async {
        let service = StubWeatherService()
        service.result = .failure(WeatherService.WeatherError.unavailable)
        let viewModel = makeViewModel(service: service)

        await viewModel.refresh(cityKey: viewModel.entries[0].id)

        XCTAssertEqual(viewModel.entries[0].errorMessage, "The weather service is unavailable right now.")
    }

    @MainActor func testAnUnexplainedFailureNamesTheCity() {
        let message = WeatherViewModel.userMessage(
            for: WeatherService.WeatherError.invalidLocation,
            city: City(id: UUID(), name: "Oslo", country: "Norway", countryCode: nil, latitude: 59.91, longitude: 10.75)
        )

        XCTAssertEqual(message, "Couldn't load weather for Oslo.")
    }

    /// WeatherKit does not say what time zone a place keeps, so a searched
    /// city keeps the one MapKit gave it.
    @MainActor func testASearchedCityKeepsItsTimeZone() {
        let viewModel = makeViewModel()

        viewModel.selectCity(makeTokyoResult())

        XCTAssertEqual(viewModel.entries.last?.city.timeZoneIdentifier, "Asia/Tokyo")
    }

    /// A city saved before time zones were kept learns its zone from its
    /// first fetch, so the lookup happens once rather than on every fetch.
    @MainActor func testACitySavedWithoutATimeZoneKeepsTheOneItsFirstFetchFound() async {
        var paris = City(id: UUID(), name: "Paris", country: "France", countryCode: "FR",
                         latitude: 48.8566, longitude: 2.3522)
        let service = StubWeatherService()
        let viewModel = makeViewModel(service: service)
        viewModel.selectCity(PlaceResult(name: "Paris", country: "France",
                                         countryCode: "FR", latitude: 48.8566, longitude: 2.3522))
        XCTAssertNil(viewModel.entries.last?.city.timeZoneIdentifier)

        paris.timeZoneIdentifier = "Europe/Paris"
        service.result = .success(CityWeather(city: paris, snapshot: makeSnapshot(temperature: 18)))
        await viewModel.refresh(cityKey: paris.key)

        XCTAssertEqual(viewModel.entries.last?.city.timeZoneIdentifier, "Europe/Paris")
    }

    /// One city failing must not blank out another city's page.
    @MainActor func testAFailureOnOneCityDoesNotAffectAnother() async throws {
        // Seeded through persistence rather than selectCity, which kicks off a
        // background refresh whose timing would race the assertions below.
        defaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")

        let service = StubWeatherService()
        let viewModel = makeViewModel(service: service)

        service.result = .success(makeCityWeather(temperature: 21))
        await viewModel.refresh(cityKey: viewModel.entries[0].id)

        service.result = .failure(WeatherService.WeatherError.offline)
        await viewModel.refresh(cityKey: viewModel.entries[1].id)

        XCTAssertNotNil(viewModel.entries[0].weather)
        XCTAssertNil(viewModel.entries[0].errorMessage)
        XCTAssertNil(viewModel.entries[1].weather)
        XCTAssertEqual(viewModel.entries[1].errorMessage, "No internet connection.")
    }

    /// A slow fetch that lost the race must not overwrite the newer one's result.
    @MainActor func testSupersededFetchDoesNotOverwriteNewerResult() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather(temperature: 1))
        service.delayNanoseconds = 200_000_000
        let viewModel = makeViewModel(service: service)
        let key = viewModel.entries[0].id

        let slowFetch = Task { await viewModel.refresh(cityKey: key) }

        try? await Task.sleep(nanoseconds: 20_000_000)
        service.result = .success(makeCityWeather(temperature: 30))
        service.delayNanoseconds = 0
        await viewModel.refresh(cityKey: key)

        await slowFetch.value

        XCTAssertEqual(viewModel.entries[0].weather?.temperature, 30, "Newest fetch should win")
    }

    /// The array can be mutated while a request is in flight, so the write-back
    /// must re-resolve its index rather than trusting the old one.
    @MainActor func testFetchCompletingAfterARemovalDoesNotCorruptOtherEntries() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather(temperature: 8))
        service.delayNanoseconds = 150_000_000
        let viewModel = makeViewModel(service: service)
        viewModel.selectCity(makeTokyoResult())

        let tokyoKey = viewModel.entries[1].id
        let inFlight = Task { await viewModel.refresh(cityKey: tokyoKey) }

        try? await Task.sleep(nanoseconds: 20_000_000)
        viewModel.removeCity(viewModel.entries[1])
        await inFlight.value

        XCTAssertEqual(viewModel.entries.count, 1)
        XCTAssertEqual(viewModel.entries[0].city.name, "Sydney")
        XCTAssertNil(viewModel.entries[0].weather, "Tokyo's result must not land on Sydney")
    }

    /// Every network fault used to collapse into one sentence that named
    /// nothing. These are genuinely different problems with different fixes.
    @MainActor func testDistinctNetworkFaultsGetDistinctMessages() {
        let city = City(id: UUID(), name: "Oslo", country: "Norway",
                        countryCode: "NO", latitude: 59.91, longitude: 10.75)

        func message(_ error: WeatherService.WeatherError) -> String {
            WeatherViewModel.userMessage(for: error, city: city)
        }

        XCTAssertEqual(message(.timedOut), "The request timed out.")
        XCTAssertEqual(message(.unreachable), "Couldn't reach the weather service.")
        XCTAssertEqual(message(.insecureConnection),
                       "Secure connection failed — check the date and time on your device.")
        XCTAssertEqual(message(.offline), "No internet connection.")

        XCTAssertNotEqual(message(.timedOut), message(.unreachable))
        XCTAssertNotEqual(message(.unreachable), message(.insecureConnection))
    }

    /// An unrecognised URLError still names its code, so a report identifies
    /// the fault even when the app has no friendly wording for it.
    @MainActor func testUnrecognisedURLErrorNamesItsCode() {
        let city = City(id: UUID(), name: "Oslo", country: "Norway",
                        countryCode: "NO", latitude: 59.91, longitude: 10.75)
        let underlying = URLError(.httpTooManyRedirects)

        let message = WeatherViewModel.userMessage(
            for: WeatherService.WeatherError.networkError(underlying), city: city
        )

        XCTAssertTrue(message.contains("-1007"),
                      "Expected an ungrouped code in: \(message)")
        XCTAssertFalse(message.contains(","),
                       "An error code must not be thousands-separated: \(message)")
    }

    /// `.refreshable` runs its closure in a task tied to the refresh control.
    /// The first thing a fetch does is set isLoading, which republishes
    /// `entries`, rebuilds the ForEach inside the TabView and tears that task
    /// down — cancelling the request it was awaiting, so pull-to-refresh
    /// always failed with URLError -999. The work must outlive its caller.
    @MainActor func testRefreshSurvivesCancellationOfTheCallingTask() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather(temperature: 30))
        service.delayNanoseconds = 200_000_000
        let viewModel = makeViewModel(service: service)
        let key = viewModel.entries[0].id

        let caller = Task { await viewModel.refresh(cityKey: key) }
        try? await Task.sleep(nanoseconds: 30_000_000)
        caller.cancel()
        await caller.value

        XCTAssertEqual(viewModel.entries[0].weather?.temperature, 30,
                       "The fetch must complete despite its caller being cancelled")
        XCTAssertNil(viewModel.entries[0].errorMessage,
                     "A cancelled caller must not surface as a failure to the user")
    }

    // MARK: - Caching

    @MainActor func testSuccessfulFetchIsWrittenToTheCache() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather())
        let viewModel = makeViewModel(service: service)
        let city = viewModel.entries[0].city

        await viewModel.refresh(cityKey: viewModel.entries[0].id)

        XCTAssertNotNil(cache.load(for: city))
    }

    /// A cold launch should show the last reading immediately rather than a
    /// spinner, even before any network call resolves.
    @MainActor func testCachedWeatherIsRestoredForEveryCityOnInit() throws {
        defaults.set(try JSONEncoder().encode([paris, tokyo]), forKey: "saved_cities")

        let fetchedAt = Date().addingTimeInterval(-3600)
        cache.save(city: paris, snapshot: makeSnapshot(temperature: 19), at: fetchedAt)
        cache.save(city: tokyo, snapshot: makeSnapshot(temperature: 8), at: fetchedAt)

        let viewModel = makeViewModel()

        XCTAssertEqual(viewModel.entries[0].weather?.temperature, 19)
        XCTAssertEqual(viewModel.entries[1].weather?.temperature, 8)
        XCTAssertEqual(viewModel.entries[0].lastUpdated, fetchedAt)
    }

    @MainActor func testCacheKeepsCitiesSeparate() {
        cache.save(city: paris, snapshot: makeSnapshot(temperature: 19))
        cache.save(city: tokyo, snapshot: makeSnapshot(temperature: 8))

        XCTAssertEqual(cache.load(for: paris)?.snapshot.current.temperature, 19)
        XCTAssertEqual(cache.load(for: tokyo)?.snapshot.current.temperature, 8)
        XCTAssertEqual(cache.loadAll().count, 2)
    }

    @MainActor func testSavingTheSameCityTwiceReplacesRatherThanAccumulates() {
        cache.save(city: paris, snapshot: makeSnapshot(temperature: 19))
        cache.save(city: paris, snapshot: makeSnapshot(temperature: 25))

        XCTAssertEqual(cache.loadAll().count, 1)
        XCTAssertEqual(cache.load(for: paris)?.snapshot.current.temperature, 25)
    }

    @MainActor func testCacheRoundTripsThroughDisk() {
        cache.save(city: paris, snapshot: makeSnapshot(temperature: 19))

        let reloaded = WeatherCache(directory: cacheDirectory).load(for: paris)

        XCTAssertEqual(reloaded?.city.name, "Paris")
        XCTAssertEqual(reloaded?.snapshot.current.temperature, 19)
    }

    @MainActor func testLoadReturnsNilWhenNothingHasBeenCached() {
        XCTAssertNil(cache.load(for: paris))
        XCTAssertTrue(cache.loadAll().isEmpty)
    }

    // MARK: - Units

    /// Units come from each city's own country, with no global setting.
    @MainActor func testEachCityUsesItsOwnCountrysUnits() {
        let viewModel = makeViewModel()
        viewModel.selectCity(makeDenverResult())

        let sydney = viewModel.entries[0].city
        let denver = viewModel.entries[1].city

        XCTAssertEqual(sydney.unitSystem, .metric)
        XCTAssertEqual(denver.unitSystem, .imperial)
    }

    @MainActor func testAddedCitiesRetainTheirCountryCode() {
        let viewModel = makeViewModel()
        viewModel.selectCity(makeDenverResult())

        XCTAssertEqual(viewModel.entries[1].city.countryCode, "US")
    }

    @MainActor func testCountryCodeSurvivesARelaunch() {
        let viewModel = makeViewModel()
        viewModel.selectCity(makeDenverResult())

        let reloaded = makeViewModel()
        XCTAssertEqual(reloaded.entries[1].city.countryCode, "US")
        XCTAssertEqual(reloaded.entries[1].city.unitSystem, .imperial)
    }

    /// The saved list is the authority on what the cache may hold, and every
    /// path that changes it goes through saveCities.
    @MainActor func testAddingACityPrunesCitiesThatAreNoLongerSaved() {
        // A cache left over from an earlier run, holding a city nobody saved.
        let ghost = City(id: UUID(), name: "Ghost", country: "Nowhere",
                         countryCode: "AU", latitude: 10, longitude: 10)
        cache.save(city: ghost, snapshot: makeSnapshot(temperature: 5))

        let viewModel = makeViewModel()
        viewModel.selectCity(makeTokyoResult())

        XCTAssertFalse(cache.loadAll().contains { $0.city.key == ghost.key },
                       "A city that is not saved has no business in the cache")
    }

    /// And an app upgrading from a build that only pruned on delete gets its
    /// accumulated cache cleaned up on the next launch.
    @MainActor func testLaunchingPrunesACacheLeftOversizedByAnEarlierBuild() {
        for i in 0..<5 {
            let stale = City(id: UUID(), name: "Stale \(i)", country: "Nowhere",
                             countryCode: "AU", latitude: Double(i) + 20, longitude: 5)
            cache.save(city: stale, snapshot: makeSnapshot(temperature: 5))
        }
        XCTAssertEqual(cache.loadAll().count, 5)

        let viewModel = makeViewModel()

        XCTAssertEqual(cache.loadAll().count, 0,
                       "Only the default city is saved, and it has no cached reading")
        XCTAssertEqual(viewModel.entries.count, 1)
    }

    // MARK: - Staying open

    /// Coming forward was the only thing that brought a page up to date, so
    /// an app left open kept its hours and rain timing as they were when the
    /// reading arrived, and never fetched again.
    @MainActor func testAnOpenAppIsBroughtUpToDateEachQuarterHour() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather())
        let viewModel = makeViewModel(service: service)
        await viewModel.refresh(cityKey: viewModel.selectedCityKey)
        let fetched = service.fetchCount

        let later = Date().addingTimeInterval(16 * 60)
        await viewModel.clockTicked(later)
        XCTAssertEqual(service.fetchCount, fetched + 1, "A quarter hour on, the reading is fetched again")

        await viewModel.clockTicked(later)
        XCTAssertEqual(service.fetchCount, fetched + 1, "Once per quarter hour, not once per tick")
    }

    // MARK: - Returning to the foreground

    /// The date-rollover defect. `CityWeather` resolves which day is "today"
    /// when it is built, so an app left open overnight keeps labelling
    /// yesterday "Today". Rebuilding from the same cached reading fixes it
    /// without a request.
    @MainActor func testReturningToTheForegroundRebuildsFromTheCache() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather())
        cache.save(city: WeatherViewModel.defaultCity,
                   snapshot: makeSnapshot(temperature: 17),
                   at: Date())

        let viewModel = makeViewModel(service: service)
        XCTAssertNotNil(viewModel.entries.first?.weather, "Restored at init")

        await viewModel.refreshOnForeground()

        XCTAssertEqual(viewModel.entries.first?.weather?.temperature, 17,
                       "Rebuilt from the cached reading, not invented")
    }

    @MainActor func testAFreshReadingIsNotRefetchedOnReturningToTheForeground() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather())
        cache.save(city: WeatherViewModel.defaultCity,
                   snapshot: makeSnapshot(temperature: 17),
                   at: Date())

        let viewModel = makeViewModel(service: service)
        let before = service.fetchCount

        await viewModel.refreshOnForeground()

        XCTAssertEqual(service.fetchCount, before,
                       "Switching back to the app should not cost a request every time")
    }

    @MainActor func testAnOldReadingIsRefetchedOnReturningToTheForeground() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather(temperature: 25))
        cache.save(city: WeatherViewModel.defaultCity,
                   snapshot: makeSnapshot(temperature: 17),
                   at: Date().addingTimeInterval(-WeatherViewModel.foregroundRefreshAfter - 60))

        let viewModel = makeViewModel(service: service)
        let before = service.fetchCount

        await viewModel.refreshOnForeground()

        XCTAssertGreaterThan(service.fetchCount, before)
        XCTAssertEqual(viewModel.entries.first?.weather?.temperature, 25)
    }

    // MARK: - Widget reloads

    /// The widget renders from the shared cache and cannot fetch on the app's
    /// behalf, so a reading the app has and the widget does not is a reading
    /// nobody asked WidgetKit to come and collect.
    @MainActor func testASuccessfulFetchAsksTheWidgetToReload() async {
        let service = StubWeatherService()
        service.result = .success(makeCityWeather())
        let reloader = CountingReloader()
        let viewModel = makeViewModel(service: service, reloader: reloader)
        reloader.count = 0

        await viewModel.refresh(cityKey: viewModel.entries[0].id)

        XCTAssertEqual(reloader.count, 1)
    }

    @MainActor func testAFailedFetchDoesNotAskTheWidgetToReload() async {
        let service = StubWeatherService()
        service.result = .failure(WeatherService.WeatherError.offline)
        let reloader = CountingReloader()
        let viewModel = makeViewModel(service: service, reloader: reloader)
        reloader.count = 0

        await viewModel.refresh(cityKey: viewModel.entries[0].id)

        XCTAssertEqual(reloader.count, 0, "Nothing was written for the widget to pick up")
    }

    /// An unconfigured widget shows whichever city is first, so the list
    /// changing can change what a widget displays with no reading involved.
    @MainActor func testAddingACityAsksTheWidgetToReload() {
        let reloader = CountingReloader()
        let viewModel = makeViewModel(reloader: reloader)
        reloader.count = 0

        viewModel.selectCity(makeTokyoResult())

        XCTAssertGreaterThan(reloader.count, 0)
    }

    @MainActor func testRemovingACityAsksTheWidgetToReload() {
        let reloader = CountingReloader()
        let viewModel = makeViewModel(reloader: reloader)
        viewModel.selectCity(makeTokyoResult())
        reloader.count = 0

        viewModel.removeCity(viewModel.entries[1])

        XCTAssertGreaterThan(reloader.count, 0)
    }

    // MARK: - Helpers

    private let paris = City(id: UUID(), name: "Paris", country: "France", countryCode: "FR", latitude: 48.8566, longitude: 2.3522)
    private let tokyo = City(id: UUID(), name: "Tokyo", country: "Japan", countryCode: "JP", latitude: 35.6762, longitude: 139.6503)
    private let berlin = City(id: UUID(), name: "Berlin", country: "Germany", countryCode: "DE", latitude: 52.52, longitude: 13.405)

    /// Read back through `SavedCities` rather than decoding the bytes: the
    /// stored shape is versioned now, and a test that hardcodes one version
    /// only pins the format, not the behaviour.
    @MainActor private func savedNames() throws -> [String] {
        XCTAssertNotNil(defaults.data(forKey: "saved_cities"), "Nothing was saved")
        return SavedCities.load(from: defaults, sources: .init(mirror: citiesMirror, backingFile: nil)).map(\.name)
    }

    @MainActor private func makeViewModel(service: WeatherFetching? = nil,
                               reloader: WidgetReloading? = nil) -> WeatherViewModel {
        // A stub that says no. Left to the real CoreLocation, returning to
        // the foreground would go looking for where the simulator is.
        let provider = StubLocationProvider()
        provider.authorizationStatus = .denied

        return WeatherViewModel(service: service ?? StubWeatherService(), defaults: defaults,
                                cache: cache, legacyDefaults: legacyDefaults,
                                reloader: reloader ?? CountingReloader(),
                                locationManager: LocationManager(manager: provider,
                                                                 geocoder: StubGeocoder()),
                                citiesSources: .init(mirror: citiesMirror, backingFile: nil))
    }

    // MARK: - Location helpers

    private var locationProvider: StubLocationProvider!
    private var geocoder: StubGeocoder!

    private let tokyoCoordinate = CLLocation(latitude: 35.6762, longitude: 139.6503)

    @MainActor private var berlinPlace: GeocodedPlace {
        GeocodedPlace(locality: "Berlin", name: "Berlin",
                      country: "Germany", isoCountryCode: "DE")
    }

    @MainActor private var tokyoPlace: GeocodedPlace {
        GeocodedPlace(locality: "Tokyo", name: "Tokyo",
                      country: "Japan", isoCountryCode: "JP")
    }

    /// Builds a view model whose CoreLocation is a stub. Without this the
    /// located-city paths cannot be reached at all under test — which is how
    /// `upsertCurrentLocation` changed behaviour once with nothing to catch it.
    @MainActor private func makeViewModel(authorization: CLAuthorizationStatus = .authorizedWhenInUse,
                               locatedAt place: GeocodedPlace? = nil,
                               coordinate: CLLocation? = nil) -> WeatherViewModel {
        let provider = StubLocationProvider()
        provider.authorizationStatus = authorization
        provider.location = coordinate ?? CLLocation(latitude: 52.52, longitude: 13.405)
        locationProvider = provider

        let stubGeocoder = StubGeocoder()
        stubGeocoder.result = .success(place)
        geocoder = stubGeocoder

        return WeatherViewModel(service: StubWeatherService(), defaults: defaults,
                                cache: cache, legacyDefaults: legacyDefaults,
                                reloader: CountingReloader(),
                                locationManager: LocationManager(manager: provider,
                                                                 geocoder: stubGeocoder),
                                citiesSources: .init(mirror: citiesMirror, backingFile: nil))
    }

    @MainActor private func makeTokyoResult() -> PlaceResult {
        PlaceResult(name: "Tokyo", country: "Japan", countryCode: "JP",
                    latitude: 35.6762, longitude: 139.6503, timeZoneIdentifier: "Asia/Tokyo")
    }

    @MainActor private func makeDenverResult() -> PlaceResult {
        PlaceResult(name: "Denver", country: "United States", countryCode: "US",
                    latitude: 39.7392, longitude: -104.9847, timeZoneIdentifier: "America/Denver")
    }

    @MainActor private func makeCityWeather(cityName: String = "Sydney", temperature: Double = 22.5) -> CityWeather {
        let city = City(id: UUID(), name: cityName, country: "Australia", latitude: -33.8688, longitude: 151.2093)
        return CityWeather(city: city, snapshot: makeSnapshot(temperature: temperature))
    }

    @MainActor private func makeSnapshot(temperature: Double) -> WeatherSnapshot {
        WeatherSnapshot(
            timeZone: "Australia/Sydney",
            current: WeatherSnapshot.Current(
                temperature: temperature,
                feelsLike: temperature - 1,
                condition: .sunny,
                isDaylight: true,
                humidity: 60,
                dewPoint: 10,
                windSpeed: 12,
                windGusts: 14,
                visibility: 10_000
            ),
            hours: [],
            days: []
        )
    }
}

// MARK: - Stub

private final class StubWeatherService: WeatherFetching {
    var result: Result<CityWeather, Error>?
    var searchResults: [PlaceSuggestion] = []
    var searchError: Error?
    var delayNanoseconds: UInt64 = 0
    private(set) var fetchCount = 0

    func fetchWeather(for city: City) async throws -> CityWeather {
        if delayNanoseconds > 0 {
            // Not `try?`: URLSession throws URLError.cancelled when its task
            // is cancelled, and a stub that swallows cancellation cannot
            // reproduce the bug this models.
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        try Task.checkCancellation()
        fetchCount += 1

        switch result {
        case .success(let weather):
            return weather
        case .failure(let error):
            throw error
        case nil:
            throw WeatherService.WeatherError.noResultConfigured
        }
    }

    func searchCities(query: String) async throws -> [PlaceSuggestion] {
        if let searchError { throw searchError }
        return searchResults
    }

    func place(for suggestion: PlaceSuggestion) async throws -> PlaceResult {
        PlaceResult(name: suggestion.name, country: suggestion.detail, countryCode: nil,
                    latitude: 1, longitude: 2)
    }
}

private extension WeatherService.WeatherError {
    static var noResultConfigured: WeatherService.WeatherError {
        .networkError(NSError(domain: "StubWeatherService", code: -1))
    }
}

/// The widget reads saved cities through this same type, so a disagreement
/// here is a disagreement between the app and its widget.
nonisolated final class SavedCitiesTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var mirrors: [URL] = []

    override func setUp() {
        super.setUp()
        suiteName = "climyteTests.SavedCities"
        defaults = TestDefaults.suite(suiteName)
    }

    override func tearDown() {
        mirrors.forEach { try? FileManager.default.removeItem(at: $0) }
        mirrors = []
        TestDefaults.discard(suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private let paris = City(id: UUID(), name: "Paris", country: "France",
                             countryCode: "FR", latitude: 48.8566, longitude: 2.3522)
    private let tokyo = City(id: UUID(), name: "Tokyo", country: "Japan",
                             countryCode: "JP", latitude: 35.6762, longitude: 139.6503)
    private let berlin = City(id: UUID(), name: "Berlin", country: "Germany",
                              countryCode: "DE", latitude: 52.52, longitude: 13.405)

    @MainActor func testEmptyStorageReturnsNoCitiesRatherThanADefault() {
        XCTAssertTrue(SavedCities.load(from: defaults, sources: .none).isEmpty,
                      "Substituting a default here would make an unconfigured widget lie")
    }

    @MainActor func testRoundTrip() {
        SavedCities.save([paris], to: defaults, sources: .none)
        XCTAssertEqual(SavedCities.load(from: defaults, sources: .none).map(\.name), ["Paris"])
    }

    @MainActor func testReadsTheLegacySingleCityKey() throws {
        defaults.set(try JSONEncoder().encode(paris), forKey: SavedCities.legacySingleCityKey)
        XCTAssertEqual(SavedCities.load(from: defaults, sources: .none).map(\.name), ["Paris"])
    }

    @MainActor func testCorruptDataDoesNotCrash() {
        defaults.set(Data("not json".utf8), forKey: SavedCities.key)
        XCTAssertTrue(SavedCities.load(from: defaults, sources: .none).isEmpty)
    }

    // MARK: - Versioned store

    /// The shape that shipped first. Anyone upgrading has this on disk, and
    /// reading it is the only thing standing between them and a reset to a
    /// default city.
    @MainActor func testReadsTheUnversionedArrayThatShippedFirst() throws {
        defaults.set(try JSONEncoder().encode([paris]), forKey: SavedCities.key)
        XCTAssertEqual(SavedCities.load(from: defaults, sources: .none).map(\.name), ["Paris"])
    }

    @MainActor func testSavingUpgradesTheStoreToTheCurrentVersion() throws {
        defaults.set(try JSONEncoder().encode([paris]), forKey: SavedCities.key)

        SavedCities.save(SavedCities.load(from: defaults, sources: .none), to: defaults, sources: .none)

        let data = try XCTUnwrap(defaults.data(forKey: SavedCities.key))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["version"] as? Int, SavedCities.version)
        XCTAssertEqual(SavedCities.load(from: defaults, sources: .none).map(\.name), ["Paris"])
    }

    /// The failure this guards is silent and total: the reader is dropped back
    /// to a default city, that default is saved, and their list is gone. The
    /// bytes are kept so the loss is recoverable.
    @MainActor func testAStoreThisBuildCannotReadIsKeptRatherThanLost() {
        let unreadable = Data(#"{"version":99,"shape":"from a later build"}"#.utf8)
        defaults.set(unreadable, forKey: SavedCities.key)

        XCTAssertTrue(SavedCities.load(from: defaults, sources: .none).isEmpty)
        XCTAssertEqual(defaults.data(forKey: SavedCities.unreadableKey), unreadable)

        // What the app does next: falls back to a default and saves it.
        SavedCities.save([paris], to: defaults, sources: .none)
        XCTAssertEqual(defaults.data(forKey: SavedCities.unreadableKey), unreadable,
                       "The overwrite must not reach the quarantined copy")
    }

    @MainActor func testTheFirstUnreadableStoreIsTheOneKept() {
        let original = Data("the reader's actual list".utf8)
        defaults.set(original, forKey: SavedCities.key)
        _ = SavedCities.load(from: defaults, sources: .none)

        defaults.set(Data("a later, worse attempt".utf8), forKey: SavedCities.key)
        _ = SavedCities.load(from: defaults, sources: .none)

        XCTAssertEqual(defaults.data(forKey: SavedCities.unreadableKey), original)
    }

    // MARK: - Two copies that disagree

    /// The bug, exactly as it happened: UserDefaults comes back empty, the
    /// mirror is OLDER than the preference domain's own backing file, and
    /// recovery took the mirror because it looked there first. The reader got
    /// back a city they had deleted, and a save then wrote it over the good
    /// copy.
    @MainActor func testTheNewestCopyWinsWhenTheStoresDisagree() throws {
        let mirror = temporaryMirror()
        let backing = temporaryBackingFile()

        // Older: still has Tokyo. Written only to the mirror.
        SavedCities.save([paris, tokyo], to: defaults,
                         sources: .init(mirror: mirror, backingFile: nil))

        // Newer: Tokyo deleted. Ends up only in the backing file.
        SavedCities.save([paris], to: defaults, sources: .init(mirror: nil, backingFile: nil))
        let newer = try XCTUnwrap(defaults.data(forKey: SavedCities.key))
        try NSDictionary(dictionary: [SavedCities.key: newer]).write(to: backing)

        // cfprefsd loses the key. Both files remain, disagreeing.
        defaults.removeObject(forKey: SavedCities.key)

        let loaded = SavedCities.loadIfReadable(from: defaults,
                                                sources: .init(mirror: mirror, backingFile: backing))

        XCTAssertEqual(loaded?.map(\.name), ["Paris"],
                       "The deleted city must not come back from the older copy")
    }

    /// And the other way round: a stale mirror must not overwrite a newer
    /// UserDefaults.
    @MainActor func testAStaleMirrorDoesNotOverrideTheNewerStore() throws {
        let mirror = temporaryMirror()
        let isolated = SavedCities.Sources(mirror: mirror, backingFile: nil)

        SavedCities.save([paris, tokyo], to: defaults, sources: isolated)
        // A stale copy of the mirror, from before Tokyo was added.
        SavedCities.save([paris], to: defaults, sources: .init(mirror: mirror, backingFile: nil))
        let stale = try Data(contentsOf: mirror)
        SavedCities.save([paris, tokyo, berlin], to: defaults, sources: .init(mirror: nil, backingFile: nil))
        try stale.write(to: mirror)

        XCTAssertEqual(SavedCities.loadIfReadable(from: defaults, sources: isolated)?.map(\.name),
                       ["Paris", "Tokyo", "Berlin"])
    }

    /// The unversioned shape that shipped first carries no revision, so it
    /// must lose to any copy that does.
    @MainActor func testTheUnversionedShapeLosesToAStampedOne() throws {
        let mirror = temporaryMirror()
        let isolated = SavedCities.Sources(mirror: mirror, backingFile: nil)

        SavedCities.save([paris, berlin], to: defaults, sources: isolated)
        // An old bare array left in UserDefaults by a build that predates this.
        defaults.set(try JSONEncoder().encode([paris, tokyo, berlin]), forKey: SavedCities.key)

        XCTAssertEqual(SavedCities.loadIfReadable(from: defaults, sources: isolated)?.map(\.name),
                       ["Paris", "Berlin"])
    }

    // MARK: - The mirror

    /// UserDefaults is served by cfprefsd, whose view of the App Group domain
    /// was observed to lose this key while the domain's own backing file
    /// still held it — in the app and the widget at once. The mirror is the
    /// copy nothing serves.
    @MainActor func testSavingWritesTheMirrorBesideTheDefaults() throws {
        let mirror = temporaryMirror()

        SavedCities.save([paris], to: defaults, sources: .init(mirror: mirror, backingFile: nil))

        XCTAssertTrue(FileManager.default.fileExists(atPath: mirror.path))
    }

    @MainActor func testTheListIsRecoveredFromTheMirrorWhenDefaultsComeBackEmpty() throws {
        let mirror = temporaryMirror()
        SavedCities.save([paris], to: defaults, sources: .init(mirror: mirror, backingFile: nil))

        // What cfprefsd did: the key is simply gone.
        defaults.removeObject(forKey: SavedCities.key)

        XCTAssertEqual(SavedCities.loadIfReadable(from: defaults, sources: .init(mirror: mirror, backingFile: nil))?.map(\.name),
                       ["Paris"])
    }

    /// Recovering also puts the list back where it belongs, so the next read
    /// does not have to go to disk again.
    @MainActor func testRecoveryHealsTheDefaults() throws {
        let mirror = temporaryMirror()
        SavedCities.save([paris], to: defaults, sources: .init(mirror: mirror, backingFile: nil))
        defaults.removeObject(forKey: SavedCities.key)

        _ = SavedCities.loadIfReadable(from: defaults, sources: .init(mirror: mirror, backingFile: nil))

        XCTAssertNotNil(defaults.data(forKey: SavedCities.key))
    }

    /// The ordinary launch: all three copies hold the same list. Healing then
    /// rewrote them anyway and logged a recovery, on almost every launch, which
    /// buried the real recoveries — the one signal wanted if a city vanishes.
    /// The copies are stored in an equivalent but different encoding, so a
    /// rewrite shows up as the encoder's own bytes coming back.
    @MainActor func testCopiesThatAgreeAreNotRewritten() throws {
        let mirror = temporaryMirror()
        let backing = temporaryBackingFile()
        let sources = SavedCities.Sources(mirror: mirror, backingFile: backing)

        SavedCities.save([paris, tokyo], to: defaults, sources: sources)
        let written = try XCTUnwrap(defaults.data(forKey: SavedCities.key))
        let reshaped = try JSONSerialization.data(
            withJSONObject: JSONSerialization.jsonObject(with: written),
            options: [.prettyPrinted, .sortedKeys])
        XCTAssertNotEqual(reshaped, written)

        defaults.set(reshaped, forKey: SavedCities.key)
        try reshaped.write(to: mirror)
        try NSDictionary(dictionary: [SavedCities.key: reshaped]).write(to: backing)

        XCTAssertEqual(SavedCities.loadIfReadable(from: defaults, sources: sources)?.map(\.name),
                       ["Paris", "Tokyo"])
        XCTAssertEqual(defaults.data(forKey: SavedCities.key), reshaped,
                       "Agreeing copies must not be rewritten")
        XCTAssertEqual(try Data(contentsOf: mirror), reshaped,
                       "Agreeing copies must not be rewritten")
    }

    /// Two saves racing can leave copies at the same revision holding
    /// different lists. That is still a disagreement: the tie keeps the
    /// earlier source, and the other copy is brought into line with it.
    @MainActor func testCopiesAtTheSameRevisionThatDisagreeAreStillHealed() throws {
        let mirror = temporaryMirror()
        let withMirror = SavedCities.Sources(mirror: mirror, backingFile: nil)

        SavedCities.save([paris, tokyo], to: defaults, sources: withMirror, revision: 1)
        SavedCities.save([paris], to: defaults, sources: .none, revision: 1)

        XCTAssertEqual(SavedCities.loadIfReadable(from: defaults, sources: withMirror)?.map(\.name),
                       ["Paris"])

        defaults.removeObject(forKey: SavedCities.key)
        XCTAssertEqual(SavedCities.loadIfReadable(from: defaults, sources: withMirror)?.map(\.name),
                       ["Paris"], "The mirror should have been healed to the winning copy")
    }

    @MainActor func testAnUnreadableStoreReportsUnreadableRatherThanEmpty() {
        defaults.set(Data("not json".utf8), forKey: SavedCities.key)

        XCTAssertNil(SavedCities.loadIfReadable(from: defaults, sources: .init(mirror: temporaryMirror(), backingFile: nil)),
                     "Unreadable and empty are different answers")
    }

    @MainActor func testNothingAnywhereIsAnEmptyListNotAFailure() {
        XCTAssertEqual(SavedCities.loadIfReadable(from: defaults, sources: .init(mirror: temporaryMirror(), backingFile: nil)), [])
    }

    @MainActor private func temporaryBackingFile() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("prefs-\(UUID().uuidString).plist")
        mirrors.append(url)
        return url
    }

    @MainActor private func temporaryMirror() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("saved-cities-\(UUID().uuidString).json")
        mirrors.append(url)
        return url
    }

    /// A store that reads cleanly and holds nothing is not a fault, and must
    /// not be quarantined — the bare-array format could not tell the two apart.
    @MainActor func testAnEmptyStoreIsNotTreatedAsUnreadable() throws {
        defaults.set(try JSONEncoder().encode([City]()), forKey: SavedCities.key)

        XCTAssertTrue(SavedCities.load(from: defaults, sources: .none).isEmpty)
        XCTAssertNil(defaults.data(forKey: SavedCities.unreadableKey))
    }
}

/// Records reload requests instead of talking to WidgetKit, which does
/// nothing observable under test.
private final class CountingReloader: WidgetReloading {
    var count = 0
    func reload() { count += 1 }
}


/// CoreLocation stand-in. Resumes the manager's continuation the way the real
/// delegate would, so the async call actually returns.
@MainActor
private final class StubLocationProvider: LocationProviding {
    var authorizationStatus: CLAuthorizationStatus = .authorizedWhenInUse
    var desiredAccuracy: CLLocationAccuracy = 0
    weak var locationDelegate: CLLocationManagerDelegate?

    var location = CLLocation(latitude: 0, longitude: 0)

    func requestWhenInUseAuthorization() {
        (locationDelegate as? LocationManager)?.handleAuthorizationChange()
    }

    func requestLocation() {
        guard let delegate = locationDelegate as? LocationManager else { return }
        delegate.locationManager(CLLocationManager(), didUpdateLocations: [location])
    }
}

private final class StubGeocoder: Geocoding, @unchecked Sendable {
    var result: Result<GeocodedPlace?, Error> = .success(nil)

    func firstPlacemark(for location: CLLocation) async throws -> GeocodedPlace? {
        try result.get()
    }
}
