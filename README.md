# Climyte

A minimal iOS weather app. Monochrome, typography-led, and it inverts between a
light and dark treatment based on the real sunrise and sunset at the city you're
looking at — not the system appearance.

<!-- Screenshots: add light/dark captures here once you have a device build. -->

## What it does

- **Swipe between saved cities.** One page each; the theme follows the visible
  page, so swiping from a daytime city to a night-time one inverts the app. The
  page indicator is set in type rather than dots — it names what's either side
  of you, and you can tap a name to jump straight there. Names that run off
  either edge fade out rather than being cut mid-word. The names and the search
  button float on one capsule of Liquid Glass (a thin material before iOS 26),
  and the page scrolls on beneath it. Scroll past the big reading and the
  city's name and temperature settle under the status bar in a small glass
  capsule; tapping it goes back to the top. Opening search reshapes that capsule into
  the field, and the close button separates from it.
- **Current location** is resolved on launch but never blocks the first render —
  saved cities paint immediately from cache. A newly located city goes first; one
  you had already saved keeps its place. It is checked again each time you come
  back to the app, without turning the page you are on.
- **Search** finds any city by name. Places that share a name and a state — two
  Oslos in Minnesota — are told apart by county. Edit above the saved list
  shows a remove mark and a drag handle on each city, and swiping a city left
  offers the same Remove, in the page's own black or grey. The field opens at the bottom
  of the screen, above the keyboard, where the button that opened it was.
- **Works offline.** The last successful fetch for every saved city is cached,
  so a cold launch shows real data rather than a spinner. Once readings are more
  than a few hours old the page says how old they are, and a saved forecast
  whose days have passed shows only what is still true — the reading, not last
  week's forecast.
- **Each city in its own units**, derived from the city's ISO country code: a
  US city shows Fahrenheit, miles per hour and miles; a UK city Celsius with
  miles per hour and miles; everywhere else metric. There is no global setting
  and no toggle.
- **Stays current while open.** Every five minutes the page is rebuilt for the
  present moment and any reading over 15 minutes old is fetched again, so the
  hours, the rain timing and "Today" never describe a moment that has passed.
- **Hourly and 7-day forecasts**, a sun arc, and a details section that shows
  only what is worth saying: rain when it is likely, UV in daylight above the
  protection threshold, visibility when it is actually poor, gusts when they
  exceed the average. A wet afternoon shows more rows than a still, clear night.
  Words follow the city's own day: a clear sky after dark reads *Clear*, not
  *Sunny*. The 24-hour strip adds the chance of rain to any hour where it is
  20% or more, and before dawn the sun arc counts down to sunrise.
- **Rain, looking ahead.** The Rain row describes the next 24 hours, never rain
  that has already fallen — `92% · 3.7 mm from 7 am tomorrow`. A low chance
  still gets a mention when a millimetre or more is expected. When rain is due
  in the next hour, a strip of twelve five-minute bars sits beneath the row with
  when it starts and how much. Apple publishes that minute-by-minute forecast
  only in some regions; elsewhere the strip is simply absent.
- **Widgets.** A small Home Screen widget, its last line on a glass chip; a medium one, *Daylight*, the
  city's day from midnight to midnight as a glass tube under the reading, with
  a glass bead at now; and circular,
  rectangular and inline Lock Screen widgets. Each shows a saved city of your
  choice, and tapping one opens the app on that city's page. A widget whose
  city has since been removed names it and says to pick another, so it never
  shows a different city from the one its settings name. The inline one
  sits beside the date as a symbol and the temperature — `☾ 18°` — the only
  weather icon in the app.
- **Large text reflows** rather than truncates: the header stacks, the city strip
  keeps a whole name in view, and the rain bars give way to a sentence.
  VoiceOver hears every row in full words, and which city is your current
  location.

## Weather data

Forecasts come from Apple's [WeatherKit](https://developer.apple.com/weatherkit/),
credited at the foot of each city page with the Apple Weather mark and a link
to its other data sources. City search uses MapKit. Coordinates are sent to
fetch a forecast and nothing else — see [`climyte/PrivacyInfo.xcprivacy`](climyte/PrivacyInfo.xcprivacy) and
[`climyteWidget/PrivacyInfo.xcprivacy`](climyteWidget/PrivacyInfo.xcprivacy).

## Requirements

- iOS 18.0+
- Xcode 26+

## Getting started

```bash
git clone https://github.com/gauthamravikumar/climyte.git
cd climyte
open climyte.xcodeproj
```

Then pick an iPhone simulator and run. There's no API key, no package manager
step, and no configuration.

## Running the tests

From Xcode, ⌘U. From the command line:

```bash
xcodebuild test -project climyte.xcodeproj -scheme climyte -destination 'platform=iOS Simulator,name=iPhone 17'
```

CI runs the suite on every push and pull request, four times: in the default
region, under Thailand's Buddhist calendar (`-testRegion TH`) and under
Germany's decimal comma (`-testRegion DE`), which have both broken fixed-format
parsing or formatting before, and once more on iOS 18, the oldest system the
app supports. It resolves a simulator at runtime via
[`Tools/pick-simulator.py`](Tools/pick-simulator.py) rather than pinning a model
name, because runner images swap their bundled simulators without notice.
`main` requires the run to pass before a pull request can merge, and a pull
request set to auto-merge lands once it does.

To check a layout at a large text size in the simulator, pass
`-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`
as a launch argument. `simctl ui content_size` does not reach apps.

## Project layout

```
climyte/
  climyteApp.swift         App entry, and the one clock every page reads
  ContentView.swift        Paging shell, search overlay, theme selection
  WeatherViewModel.swift   Saved cities, per-city fetch state, search
  LocationManager.swift    Current location, resolved without blocking launch
  Views/                   One file per section of the screen
Shared/                    Compiled into both the app and the widget
  WeatherModel.swift       Domain models and the stored weather snapshot
  WeatherService.swift     WeatherKit and MapKit calls, and error mapping
  RainOutlook.swift        The next hour and the next 24 hours of rain
  WeatherDetail.swift      Which detail rows to show, and what they say
  SolarPosition.swift      The sun arc, and day or night once a forecast runs out
  LightClock.swift         The day from midnight to midnight, for the Daylight widget
  WeekRibbon.swift         The week's band geometry, kept apart for a future Week widget
  CityEntry.swift          Per-city state, and stable identity for a City
  SavedCities.swift        The saved list, shared with the widget
  WeatherCache.swift       On-disk cache of the last fetch per city
  FetchDecision.swift      When a widget timeline pass fetches or defers
  Design/                  Typography ramp and unit system
  Fonts/                   Manrope
climyteWidget/             Home Screen and Lock Screen widgets
climyteTests/              309 tests
Tools/
  RenderAppIcon.swift      Regenerates the app icon in its three appearances
  pick-simulator.py        Resolves a simulator destination for CI
```

### A few decisions worth knowing

- **`City.key`, not `City.id`.** `id` is a fresh UUID on every decode, so it
  can't key persistent state. Identity comes from coordinates, which is already
  what `City` equality means.
- **Per-city state is a value type** (`CityEntry`) held in an array on an
  `@Observable` view model, so a change to one city redraws that city's page
  without any manual plumbing.
- **Fetches are tokened per city**, and the write-back re-resolves its index
  after awaiting, because the array can be reordered or have a city removed
  while a request is in flight.
- **Units come from the city, not the device.** Each `City` stores an ISO
  country code and derives its own `UnitSystem`; the API is always asked for
  metric and conversion happens at display time. Cities saved before the code
  existed fall back to matching the country name.
- **Rain reads the next 24 hours, not the calendar day.** The day's own figures
  run midnight to midnight, so by the afternoon they described rain that had
  already fallen. The Rain row and the widgets read the hourly forecast instead.
- **An old forecast claims nothing about today.** A saved forecast's last day
  used to stand in for the whole week and for today's high. Now only the days
  and hours still ahead are shown, and once none of its sun times cover the
  moment, day and night come from the sun's own position at the city.
- **One clock for the page.** A `TimelineView` in `climyteApp` ticks on the
  minute and hands its instant down as `\.now`. The theme, the sun arc, the
  header clock, the condition words and the UV row all read it, so they turn
  together at sunset. Each keeping its own time let the page go dark while the
  arc still showed the sun up.
- **The located city is matched by place, not by coordinates.** A fix lands
  somewhere different in the same town each time. Keyed by where it fell, the
  located city was a new city on every launch; the same name within 50 km is
  treated as the city already saved.
- **The bar is an inset of the screen, not of the results.** One bar sits under
  reading and searching alike, so its glass can change shape between the two.
  As an inset of the search results it lost keystrokes when the results
  changed; attached to the screen, which never changes, it keeps them.
- **The bar's glass is on its content, inside one `GlassEffectContainer`.** The
  container is what lets the pieces change shape into each other, and it draws
  all its glass in one pass — over any content that is not itself the glass,
  which washed the city names out.
- **Test classes are `nonisolated`, their methods `@MainActor`.** The project
  isolates to the main actor by default and `XCTestCase` does not, which made
  every test class a Swift 6 error in waiting.
- **The saved list is mirrored to a file** in the App Group container. The
  shared defaults domain was seen to lose the key between the app and the
  widget; the file is the widget's fallback.
- **The widget's city is a `String`, not an `AppEntity`.** An entity never
  round-tripped through the widget's configuration, so a chosen city was lost.
- **A widget never stands in another city.** Its settings sheet can only show
  the name it stored, so `WidgetCity.resolve` shows that city, or says it was
  removed; falling back to the first saved city left Madurai on the widget
  under a sheet that said New York. A new widget stores the first saved city
  as its default, so the sheet names a city from the start.
- **Pages know where the bar is.** The pager runs past the bar so pages
  scroll beneath the glass, which hides the bar from them; each page adds its
  height to the end of its content, or the last line stays under the glass.
- **Font names are deliberately odd.** The bundled Manrope files report
  PostScript names like `ManropeExtraLight-Bold`; the type ramp in
  [`Shared/Design/Typography.swift`](Shared/Design/Typography.swift) matches the
  files, not the family. Re-downloading Manrope will break every lookup.

## Localization

User-facing strings live in two String Catalogs:
[`climyte/Localizable.xcstrings`](climyte/Localizable.xcstrings) and
[`climyteWidget/Localizable.xcstrings`](climyteWidget/Localizable.xcstrings).
Adding a language means adding it in Xcode's String Catalog editor and filling
in the translations — no code changes.

Only Xcode writes newly extracted strings back into a catalog, so after adding
strings from the command line, sync them with:

```bash
xcodebuild -exportLocalizations -project climyte.xcodeproj -localizationPath /tmp/loc -exportLanguage en
```

The plumbing was verified with a pseudolocale (every string bracketed and
accented) to confirm nothing bypasses the catalog. Numbers, times and weekday
names come from the formatters and follow the device locale on their own.

## Regenerating the app icon

```bash
swift Tools/RenderAppIcon.swift climyte/Assets.xcassets/AppIcon.appiconset
```

Writes all three appearances. Geometry and palettes are constants at the top of
the script.
