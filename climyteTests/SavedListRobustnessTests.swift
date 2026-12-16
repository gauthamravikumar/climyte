//
//  SavedListRobustnessTests.swift
//  climyteTests
//

import XCTest
@testable import climyte

/// What the app does with a stored list of cities that isn't ideal.
nonisolated final class SavedListRobustnessTests: XCTestCase {

    /// `CityEntry.id` is `city.key` and the pager is a `ForEach` over those
    /// ids, so duplicates are undefined behaviour rather than a repeated row.
    @MainActor func testDuplicateCitiesAreCollapsedOnTheWayInAndOut() throws {
        let suite = "climyteTests.SavedListRobustness"
        let defaults = TestDefaults.suite(suite)
        defer { TestDefaults.discard(suite) }

        // Two names, one location — City.key is built from the coordinates.
        let paris = City(id: UUID(), name: "Paris", country: "France",
                         countryCode: "FR", latitude: 48.8566, longitude: 2.3522)
        let alias = City(id: UUID(), name: "Paris, Île-de-France", country: "France",
                         countryCode: "FR", latitude: 48.8566, longitude: 2.3522)

        // Written directly, bypassing save's own guard, as a corrupted or
        // hand-edited store would be.
        defaults.set(try JSONEncoder().encode([paris, alias]), forKey: SavedCities.key)

        let loaded = SavedCities.load(from: defaults, sources: .none)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.name, "Paris", "The first occurrence wins")
    }

    @MainActor func testSavingDropsDuplicatesToo() {
        let suite = "climyteTests.SavedListRobustness"
        let defaults = TestDefaults.suite(suite)
        defer { TestDefaults.discard(suite) }

        let tokyo = City(id: UUID(), name: "Tokyo", country: "Japan",
                         countryCode: "JP", latitude: 35.6762, longitude: 139.6503)

        SavedCities.save([tokyo, tokyo, tokyo], to: defaults, sources: .none)

        XCTAssertEqual(SavedCities.load(from: defaults, sources: .none).count, 1)
    }
}
