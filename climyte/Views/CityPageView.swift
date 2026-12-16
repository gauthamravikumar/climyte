//
//  CityPageView.swift
//  climyte
//

import SwiftUI
import WeatherKit

/// One city's worth of weather — a single page in the pager.
///
/// Owns its own ScrollView so each page scrolls and refreshes independently.
struct CityPageView: View {
    let entry: CityEntry
    let theme: WeatherTheme
    let onRefresh: () async -> Void

    @State private var position = ScrollPosition(edge: .top)

    /// Where the big temperature ends, measured down the page.
    @State private var readingBottom: CGFloat = .infinity

    /// Once the name and the reading have scrolled away, the page could be
    /// any city's. A small capsule then keeps both in view.
    @State private var showsCompactHeader = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.horizontalSizeClass) private var sizeClass

    /// What the system keeps clear above the page: the status bar on a phone
    /// held upright, next to nothing on an open iPhone Duo or a phone on its
    /// side, where the status bar moves out of the way.
    @State private var topInset: CGFloat = 0

    /// Apple's mark and legal link, once they have loaded.
    @State private var weatherAttribution: WeatherAttribution?

    /// The mark sits on the credit's line, so it grows with it.
    @ScaledMetric(relativeTo: .caption2) private var markHeight: CGFloat = 11

    /// The page's distance from the screen's edges. More on a wide screen,
    /// where a phone's margin left the page crowding the corners.
    private var margin: CGFloat { sizeClass == .regular ? 40 : 24 }

    /// The page started where the status bar ends, which is right at the
    /// screen's edge once the status bar has moved aside. This keeps it a
    /// margin away from that edge too.
    private var topRoom: CGFloat { max(0, margin - topInset) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                content
            }
            .padding(.horizontal, margin)
            .padding(.top, topRoom)
            .padding(.bottom, 24)
            .coordinateSpace(.named(Self.space))
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, inset in
            topInset = inset
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > readingBottom
        } action: { _, scrolledPast in
            withAnimation(reduceMotion ? nil : .snappy) { showsCompactHeader = scrolledPast }
        }
        .refreshable {
            await onRefresh()
        }
        // The page stopped in a hard line under the status bar, slicing
        // through whatever was scrolling past it, and at large text sizes
        // showed through the bottom bar behind the city names. It now eases
        // out at the top and dims as it passes under the bar.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 16)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 110)
            }
            .ignoresSafeArea(edges: .bottom)
        }
        // Outside the mask, so the fade at the top of the page leaves it whole.
        .overlay(alignment: .top) {
            if showsCompactHeader, let weather = entry.weather {
                compactHeader(weather)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Each page shows its own city's units, so this is set per page
        // rather than once for the whole app.
        .environment(\.unitSystem, entry.city.unitSystem)
    }

    @ViewBuilder
    private var content: some View {
        if entry.isLoading && entry.weather == nil {
            PageSkeleton(cityName: entry.city.name, theme: theme)
        } else if let weather = entry.weather {
            // A refresh can fail while cached data is still on screen, and a
            // saved forecast can be days old — say so, and say how old what
            // they're looking at is.
            if StaleDataNotice.isShown(errorMessage: entry.errorMessage,
                                       fetchedAt: entry.lastUpdated,
                                       isRefreshing: entry.isLoading) {
                StaleDataNotice(
                    message: entry.errorMessage ?? "",
                    fetchedAt: entry.lastUpdated,
                    theme: theme
                )
            }

            weatherLayout(weather)
                .transition(.opacity)
        } else if let message = entry.errorMessage {
            WeatherErrorView(message: message, theme: theme) {
                Task { await onRefresh() }
            }
        } else {
            NoWeatherDataView(theme: theme)
        }
    }

    /// Apple asks for its Weather mark and a link to its other data sources
    /// wherever its data is shown. At the foot of the page: you meet it if
    /// you read to the end, which is where a credit belongs, and it costs the
    /// forecast above it nothing.
    private var attribution: some View {
        // `tint` because a link left to itself renders in the system accent,
        // which is the only colour the app does not have.
        HStack(spacing: 6) {
            appleWeatherMark
            Text(verbatim: "·")
            Link("Other data sources",
                 destination: weatherAttribution?.legalPageURL ?? AppleWeather.legalPage)
        }
        .font(.credit)
        .foregroundStyle(theme.secondaryText)
        .tint(theme.secondaryText)
        .frame(minHeight: 44, alignment: .leading)
        .task { weatherAttribution = await AppleWeather.attribution() }
    }

    /// Apple's own artwork, in the version for the page's ground. Its name in
    /// text until the artwork arrives, or when it cannot.
    private var appleWeatherMark: some View {
        AsyncImage(url: theme.colorScheme == .dark
                   ? weatherAttribution?.combinedMarkDarkURL
                   : weatherAttribution?.combinedMarkLightURL) { image in
            image
                .resizable()
                .scaledToFit()
                .frame(height: markHeight)
        } placeholder: {
            Text(verbatim: "\u{F8FF} Weather")
        }
        .accessibilityElement()
        .accessibilityLabel("Apple Weather")
    }

    /// The page's own coordinates, so the reading can say where it ends.
    nonisolated static let space = "cityPage"

    /// The name and the reading, small, under the status bar. Tapping it
    /// goes back to the top, where both are full size again.
    private func compactHeader(_ weather: CityWeather) -> some View {
        let temperature = entry.city.unitSystem.temperature(weather.temperature)
        return Button {
            withAnimation(reduceMotion ? nil : .smooth) { position.scrollTo(edge: .top) }
        } label: {
            HStack(spacing: 8) {
                Text(entry.city.name)
                    .font(.compactCity)
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                Text(temperature)
                    .font(.compactTemperature)
                    .foregroundStyle(theme.barSecondaryText)
                    .fixedSize()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Capsule())
        .environment(\.colorScheme, theme.colorScheme)
        .padding(.horizontal, margin)
        .padding(.top, 4 + topRoom)
        .accessibilityLabel(Text("\(entry.city.name), \(temperature)"))
        .accessibilityHint(Text("Scrolls to the top"))
    }

    private func weatherLayout(_ weather: CityWeather) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            CurrentConditionsView(
                weather: weather,
                theme: theme,
                isUsingCurrentLocation: entry.isCurrentLocation,
                // The big temperature, not the whole header: on a short page
                // the condition line below it never leaves the screen, and
                // the capsule never came.
                onReadingBottom: { readingBottom = $0 }
            )

            // A saved forecast old enough for its hours and days to have
            // passed has nothing left for these to show. A heading over
            // nothing, or last Tuesday standing in for the week, is worse
            // than no section at all.
            if !weather.hourlyForecasts.isEmpty {
                HourlyForecastView(hours: weather.hourlyForecasts, theme: theme)
            }

            if weather.coversToday {
                SunArcView(weather: weather, theme: theme)
            }

            if !weather.dailyForecasts.isEmpty {
                DailyForecastView(forecasts: weather.dailyForecasts, theme: theme)
            }

            WeatherDetailsView(weather: weather, theme: theme)

            attribution
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Apple's attribution, fetched once and shared by every page.
@MainActor
private enum AppleWeather {
    /// Where the legal link goes before the attribution has loaded.
    static let legalPage = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!

    private static var loaded: WeatherAttribution?

    static func attribution() async -> WeatherAttribution? {
        if let loaded { return loaded }
        loaded = try? await WeatherKit.WeatherService.shared.attribution
        return loaded
    }
}
