//
//  RainOutlookView.swift
//  climyte
//

import SwiftUI

/// The next hour of rain, as one bar per five minutes.
///
/// Sits under the Rain row in the details block rather than standing as its own
/// section: the row already says "Rain", and two headings for one subject read
/// as two subjects.
///
/// Bars rather than a curve because a bar *is* five minutes: the hour comes as
/// twelve of them, and a line drawn through them would imply a continuity the
/// forecast does not claim.
///
/// Shown only for a wet outlook. A dry one has nothing worth a line.
struct RainOutlookView: View {
    let outlook: RainOutlook
    let timeZone: TimeZone
    let theme: WeatherTheme

    /// True when the row above already carries the hour's amount, so the line
    /// here need only say when.
    let amountIsAlreadyShown: Bool

    @Environment(\.unitSystem) private var units
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Tall enough that a bar reads as a bar. At 46, eight of them were wider
    /// than they were high and read as blocks.
    @ScaledMetric(relativeTo: .caption) private var chartHeight: CGFloat = 68

    /// At accessibility sizes twelve bars stop being readable and the sentence
    /// carries it alone — the same trade `DailyForecastView` makes with its
    /// columns.
    private var isCompactLayout: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            summary
                .font(.detailRowCaption)
                .foregroundStyle(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if !isCompactLayout {
                bars
                axis
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenSummary)
    }

    // MARK: - The sentence

    private var summary: Text {
        let timing = timingPhrase
        guard !amountIsAlreadyShown, !totalRoundsToNothing else { return Text(timing) }

        let total = units.precipitation(outlook.total)
        return Text("\(timing) · \(total) in the next hour")
    }

    /// An hour of light rain can come to less than the figure shows, and
    /// "0.00 in in the next hour" reads as no rain beside bars that say
    /// otherwise. The bars carry the amount then.
    private var totalRoundsToNothing: Bool {
        units.precipitation(outlook.total) == units.precipitation(0)
    }

    /// The first bucket is the five minutes in progress, so rain in it is
    /// falling now rather than on its way.
    private var timingPhrase: String {
        guard let arrival = outlook.arrival else { return String(localized: "Expected") }
        guard arrival.time != outlook.steps.first?.time else {
            return String(localized: "Falling now")
        }

        let clock = arrival.time
            .formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
            .lowercased()
        return String(localized: "Starts \(clock)")
    }

    /// The bars carry nothing to a reader who cannot see them, so the spoken
    /// form says the shape in words.
    private var spokenSummary: Text {
        let rate = units.precipitation(outlook.peakRatePerHour)
        guard !totalRoundsToNothing else { return Text("\(timingPhrase), up to \(rate) an hour.") }
        let total = units.precipitation(outlook.total)
        return Text("\(timingPhrase). \(total) in the next hour, up to \(rate) an hour.")
    }

    // MARK: - The bars

    private var bars: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(outlook.steps.enumerated()), id: \.offset) { _, step in
                let fraction = min(step.millimetres / outlook.scale, 1)

                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    // Height already carries the amount; the weight reinforces
                    // it, so a heavy five minutes reads before it is measured.
                    .fill(theme.primaryText.opacity(0.3 + 0.7 * fraction))
                    // A dry step keeps a stub rather than vanishing, so the row
                    // reads as a timeline with gaps in it rather than as bars
                    // floating unanchored.
                    .frame(height: max(chartHeight * fraction, 3))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: chartHeight, alignment: .bottom)
        .accessibilityHidden(true)
    }

    private var axis: some View {
        HStack {
            Text("now")
            Spacer(minLength: 8)
            Text("+30m")
            Spacer(minLength: 8)
            Text("+1h")
        }
        .font(.hourLabel)
        .foregroundStyle(theme.secondaryText)
        .accessibilityHidden(true)
    }
}
