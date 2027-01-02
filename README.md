# Maga Maps for Android

A Flutter walking and driving route planner for Android. On launch the app requests foreground location, centres on a recent precise GPS fix and keeps search available. If GPS is unavailable, the map opens in Colombo and you can choose a starting point manually. Dragging the map stops automatic centring.

For GPS, turn on Android Location and give Maga Maps precise location access while using the app. If the initial lookup failed, return to the map after changing settings or tap **My location**. The app tries an alternate Android provider when a reading is stale, inaccurate or unavailable. It also attempts to reconnect after a tracking error. Navigation still requires a fresh fix within 25 metres.

Choose Car, Bike or Walk. Search with **Directions** or the microphone. Android handles speech recognition and may process audio online. Tap Home or Work to save a shortcut and hold to change it. Recent destinations are stored locally when trip history is enabled. Clear them separately from **Me**. The profile icon opens **Me** with vehicle settings, current month estimates, parking, trip history and app updates.

Open **Saved places → Save current location** to name a fresh GPS position. Review its accuracy before saving. This does not change your route or parking spot. Under **Me → Navigation settings**, choose a map theme and guidance preferences, then tap **Save navigation settings**.

## Maga Maps 3.0

- Tap **Discover** or move the map and tap **Search this area**. Browse up to 40 catalogue results within 4 km of the map centre, filter by category and tap a result to open its details.
- Under **Me → My vehicles**, enter your vehicle efficiency, tank capacity and current fuel. Expand **Route details** for estimated arrival fuel or the shortfall in litres and LKR. **Find fuel** lists stations along the road. Select one to request a detour estimate and compare fuel to the first stop. The estimate excludes a safety reserve and depends on manual tank updates. There is no vehicle sensor connection.
- **Route details → Road conditions** estimates the percentages of main roads, narrow sections and paved or unpaved surfaces. It also counts sharp direction changes and mapped lights and railway crossings nearby. Unknown includes unmatched or conflicting data. These estimates are not live road inspections.
- Enable **Me → Navigation settings → Destination suggestions** with trip history enabled to get a suggestion after at least two separate days of similar trips. The app checks the travel mode, weekday or weekend, start time within 90 minutes, starting area and recorded arrival. Estimates are historical averages, processed on the phone. Tap to review routes or dismiss the suggestion.
- Guidance uses rotating car, motorcycle and walking markers, a colour change near turns, more prominent remaining time and a moving journey indicator.

The Sri Lanka road and crossing files are derived from [Geofabrik](https://download.geofabrik.de/asia/sri-lanka.html), © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Regenerate them with `python tool/prepare_roads.py sri-lanka-latest.osm.pbf` using osmium 4.4.0. These files ship with the APK, separately from the weekly places catalogue. The index matches route vertices rounded to five decimal places and classifies a section only when both endpoint tags agree. Narrow means explicitly tagged or under 4 m. Mapped crossings within 15 m can belong to adjacent roads. Sharp changes use bends of at least 60 degrees with adjacent segments of at least 3 m and 25 m separation.

## Discover places in 2.1

Zoom to level 14 or closer on the main OpenStreetMap screen while exploring. Tap a coloured pin or the info icon on a result for place details. Distances are straight-line from the map centre. Hours and phone numbers are supplied by contributors when available. Verify them with the venue. Tap Directions to choose the place, then select a route and Start. Place icons are hidden during navigation.

Type at least two characters for suggestions after a short pause. Try “kolamba”, “කොළඹ”, “mahargama”, “Keells” or “petrol shed near me”. Nearby results use the map centre, so re-centre first for results near your phone. Matching includes selected Sinhala and Singlish aliases and limited single-edit typo tolerance. Search submits the query to online providers. Typing alone uses the index, recent destinations and saved places.

**Place catalogue** © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), distributed under the [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). The [downloadable database](assets/pois.gz) is a filtered, reformatted selection of points and approximate way centres from [Geofabrik Sri Lanka](https://download.geofabrik.de/asia/sri-lanka.html). It excludes relations, private features and many unnamed records. Coverage, entrances and contact information may be incomplete. This dataset stays separate from the GeoNames index.

Generate with Python 3.13 and osmium 4.4.0 using `python tool/prepare_pois.py sri-lanka-latest.osm.pbf assets`. The scheduled GitHub workflow rebuilds the catalogue each week and commits changed data only. On launch the Android app checks a small manifest on GitHub at most daily after a successful check, without transmitting search terms or coordinates. If changed, it downloads the compressed snapshot, verifies its size, SHA-256, schema and rows, then switches to it on next launch. A failed fetch leaves the previous copy usable.

The weekly build also incorporates the [Colombo supplement](data/colombo/README.md), based on Overture Maps and OpenStreetMap. The supplement is a fixed snapshot. Matching current OpenStreetMap records take priority.

## Choosing a road

The OpenStreetMap build starts with Smart Route for vehicles or Fastest for walking. Tap a road or time bubble or swipe sideways on the summary. The selected route appears in blue. Badges identify the categories it wins and estimates compare it to your previous selection. All category winners are kept and distinct alternatives are added when available. Time bubbles can be hidden when space is limited. Swipe down to collapse the summary. Swipe up or tap the arrow for all roads, route preferences, stops, preview and directions. Share route opens the Android share sheet with endpoint and stop coordinates, a road name and estimates. Other apps may recalculate a different path.

When two routes share an approach and then clearly diverge, Route splits shows the distance to the fork and the estimated time and fuel cost differences for the full routes. Tap a branch while planning to select it. During guidance, a check mark identifies the selected route. The reminder never switches routes automatically. Toggle it in Me → Smart Drive Assist → Route splits. Ambiguous forks may be omitted.

## Live alternatives in 3.1

During foreground OpenStreetMap guidance, Maga checks for a clearly distinct, reachable branch ahead. A teal path and tappable badge show the estimated remaining ETA and distance difference (for example, Similar ETA · −0.3 km). Faster options take priority; a shorter option may be shown with a modest extra ETA, displayed explicitly. Tap Use route or the badge when safe; the current route remains active unless you choose the alternative. Completed stops and trip history are preserved. The feature uses the same vehicle profile and road preferences; walking and motorcycle restrictions remain unchanged.

Planning alternatives can appear from the first usable fix. The app checks the same routing service from the current position after about 30 seconds and 180 m, then no more often than every two minutes and 400 m. It never requests routes in the background, in preview or during off-route recovery. Disable Live alternative routes in Navigation settings if desired. Estimates are not live-traffic data in this keyless build, and possible alternatives depend on the routing service. The optional Google Navigation SDK flow remains unchanged.

## Smart Drive Assist in 2.0

Open **Me → Smart Drive Assist** to customize reminders. During foreground OpenStreetMap guidance, use the bottom handle for along-route search or Eco View. Eco View switches to 2D, simplifies markers and reduces animations. The controls and guidance features here describe the default keyless Android build.

- The headlight reminder uses sustained low ambient light for 18 seconds on a car or motorcycle trip. A local solar estimate is used when there is no light sensor. A covered sensor can trigger false reminders. The phone cannot tell whether the lights are already on.
- Break reminders count observed driving time and reset after a ten-minute stop. Fuel range uses the active vehicle profile and remaining fuel estimate. Update it after filling up.
- Battery and thermal prompts depend on the device. Android thermal readings require API 29 or later. Battery prompts are suppressed when charging.
- GPS recovery, route changes, bends and mapped lights use foreground fixes and route data. Alerts can be delayed or skipped near turns. Bend geometry and mapped signals can be inaccurate and do not indicate safe speeds or signal state.
- Rain awareness is off by default. When enabled, the app sends one approximate point on the route ahead, rounded to two decimals, to [Open-Meteo](https://open-meteo.com/en/docs) up to once per 15 minutes per session. The current rain or shower estimate at that point may differ from conditions at arrival. Check [free non-commercial terms](https://open-meteo.com/en/terms) before distribution. Sensors and weather checks stop when guidance is paused. The Android build does not need API keys for these features.

For ordinary car journeys of at least 4 km straight-line distance with no intermediate stops, a sparse OSRM result can trigger one supplementary request to Valhalla. This sends the same start and destination coordinates to the second service. A failed supplementary request leaves the original routes available. Bike routing retains its highway and toll checks. To require a specific town on the way, use **Add stop**.

The default OpenStreetMap tiles use a local day/night colour treatment on both maps. Custom tile URLs retain their own design. Road geometry, names and routing data are unchanged by the colour treatment.

## Install and update

[Download the latest Android APK](https://github.com/jiatachira/maga-maps/releases/latest) from the release assets. Install version 0.6.0 or later once by hand. This testing build uses OpenStreetMap without Google API keys or live traffic. Compare Fastest, Shortest, Fuel Saver and Smart Route, select a road and tap Start for foreground navigation. Two or more cards may show the same road.

Open **Me → App updates → Check for updates** while parked. The app checks GitHub on launch, resume and hourly while open outside guidance. Successful results are cached for one hour. Tap the home screen update notice to review a release, or dismiss it for this session. A badge remains on the profile icon. The check sends no routes, search terms or location to GitHub.

Tap **Download and install** to fetch the APK. If Android asks, allow installs from Maga Maps, return to the app and tap **Install update**. Android asks you to confirm installation. Only enable this permission for apps you trust. You can disable it again after installation.

### Publishing the next version

1. Increase both parts of the version in `pubspec.yaml`, for example `0.6.1+7`. Test and build a universal APK using the original signing key. Keep the keystore private and backed up.
2. Push the source, then create a GitHub release on that commit with tag `v0.6.1`. Attach the APK as `Maga-Maps-0.6.1.apk` and publish as the latest stable release. Adjust both names to match the chosen version.
3. Check that the [latest release API](https://api.github.com/repos/jiatachira/maga-maps/releases/latest) shows the APK as uploaded with a SHA-256 digest. Test the upgrade on a phone with the previous version. The app checks the download size, digest, package ID, version, increasing build number and signing certificate. Independently signed forks cannot install these updates.

## Optional Google Maps and routes

Configure two separate Android-restricted keys to use the Google Maps SDK on the planner and search results map and the [Routes API](https://developers.google.com/maps/documentation/routes/reference/rest/v2/TopLevel/computeRoutes) for directions. Existing text search still uses Photon and the on-device index. Choose a destination and either select a start or use your phone's location. The app keeps GPS optional.

1. Enable Maps SDK for Android, Navigation SDK and Routes API in a Google Cloud project with billing. Review usage and set quotas. Navigation destinations and Routes API calculations are billed separately.
2. Allow the Maps key to call Maps SDK for Android and Navigation SDK. Allow the Routes key to call only Routes API. Restrict both to Android package `lk.maga.maga` and the SHA-1 of the signing certificate. Run `cd android && ./gradlew :app:signingReport` to find the fingerprint.
3. Set `MAPS_API_KEY` and `ROUTES_API_KEY` as environment variables or add one property per line to the existing, ignored `android/local.properties`. Keep the existing SDK paths. Never commit credentials. Rebuild the APK when changing keys.
4. Check the Google logo, both map screens, long-press pins, route preferences, warnings and GPS on a Google Play Services device. A configured Maps key with a missing Routes key shows a setup error. Failed Google requests never switch to another routing provider.

Keys shipped in a mobile app can be extracted. The Routes client sends the package and actual signing certificate digest in the Android restriction headers. Before distributing the app, verify that incorrectly signed requests are rejected. Follow [Google's security guidance](https://developers.google.com/maps/api-security-best-practices) and use a protected backend for the web service if required. Do not distribute a build with an unrestricted key.

### Costs and setup checks

See [global Google Maps Platform prices](https://developers.google.com/maps/billing-and-pricing/pricing), [Routes billing](https://developers.google.com/maps/documentation/routes/usage-and-billing) and [Navigation SDK billing](https://developers.google.com/maps/documentation/navigation/android-sdk/pricing). Standard monthly caps and the first paid tier in USD when this build was prepared are below. Check the price and quotas for your billing account before use.

| Feature | Monthly no-cost allowance | First paid tier per 1,000 |
| --- | ---: | ---: |
| Car traffic-aware planning, Compute Routes Pro | 5,000 requests | $10 |
| Bike planning, Compute Routes Enterprise | 1,000 requests | $15 |
| Navigation SDK | 1,000 destinations | $25 |

The SDK does not bill for starting guidance or its own reroutes for a destination already fetched. Fresh Routes API requests, including replanning and separate candidate requests, count independently. The keyless APK does not call Google Routes or start a Google Navigation session.

### Foreground navigation

- Choose a road, then tap **Start**. Navigation settings under Me control **Auto-start** and **Voice guidance**. Auto-start defaults off. Enabling it requires location permission and, on a configured Google build, acceptance of the SDK terms. The highlighted route is the active selection. Ending a trip disarms auto-start until another selection or a new trip.
- Auto-start uses timestamped foreground GPS fixes. The speed must stay strictly above 10 km/h for five seconds. Inaccurate, stale, implausibly distant or poorly timed readings cannot count as a continuous run. The displacement check rejects high speed readings while stationary. An initial location away from the selected path requires a new plan.
- A configured build uses [google_navigation_flutter](https://pub.dev/packages/google_navigation_flutter) for map-matched heading, camera, manoeuvre display, native speech, ETA and rerouting. Each winning Drive retains its own [route token](https://developers.google.com/maps/documentation/routes/route_token). No token is stored in preferences. The selected token goes to setDestinationsWithToken. Without a token, the SDK gets the destination and matching vehicle profile. A rejected token never triggers a silent default route. Before guidance, ordered samples of the SDK path must match the planned road from the current position, within about 35 m. This check is approximate on parallel roads. Google may change the road later for traffic or deviation. Recalculate an expired or unmatched route before starting.
- Without Google credentials, existing OSRM or Valhalla directions provide the route and Android TextToSpeech provides English guidance. The test build snaps the marker to the nearest route segment, rotates it by course and falls back to the segment bearing. A gap over 65 m persisting for three seconds requests new candidates for the same vehicle and reselects the same category. Retry attempts are spaced at least 15 seconds apart. Check local signs and use an installed English voice.
- During guidance, pan or zoom to stop following and press **Re-center** to return. The app uses Android's [keep-screen-on flag](https://developer.android.com/develop/background-work/background-tasks/awake/screen-on) only during visible guidance. It clears the flag on pause, arrival, End and shutdown. It does not unlock a manually locked phone.
- Auto-start stops monitoring when the app loses foreground status. The keyless trip pauses and resumes. The Google guidance session ends when the app goes to the background. This build explicitly removes the transitive background location permission. Supporting navigation while the screen is off would require a [location foreground service](https://developer.android.com/develop/background-work/services/fgs/service-types) with a visible ongoing notification, lifecycle handling, notification controls, tested audio behaviour and battery testing. Start it while the app is visible. Starting location monitoring from the background separately has additional Android restrictions and may require background location approval. Review Google Play policy before distribution.

### Route comparison

The app sends one two-point `TRAFFIC_AWARE` request with [alternatives](https://developers.google.com/maps/documentation/routes/alternative-routes) and the experimental [shorter-distance reference](https://developers.google.com/maps/documentation/routes/shorter-distance-routes). There are no intermediate stops or waypoint optimization. If Google rejects this combination explicitly, the app sends two separate queries and merges them. A missing alternative or reference label never creates an extra route.

- **FASTEST** in blue minimizes traffic duration.
- **SHORTEST** in green minimizes distance across the returned candidates. This may involve small or unpaved roads.
- **FUEL SAVER** in orange minimizes unrounded estimated litres. The app calculates this locally.

The default build draws each distinct route once. Category badges and the details panel allow choosing a preferred ranking even where several categories share a route.

Select **Car** or **Bike** to change between DRIVE and TWO_WHEELER. The vehicle choice and each vehicle's mileage and idle rate are saved separately. For older saves the city mileage becomes the initial km/L. Both vehicles use the same price per litre.

Bike requests ask Google to avoid highways and tolls. [These are preferences](https://developers.google.com/maps/documentation/routes/reference/rest/v2/RouteModifiers). The app also rejects identified expressways, toll roads and non-motorcycle steps. Coverage and detection can be incomplete. Always follow local restrictions.

### Test build without Maps credentials

With no Maps key the test build identifies itself on the planner and uses the existing OpenStreetMap, OSRM and Valhalla services. It never draws Google results on the alternative map. It has no traffic delay or Google shorter-distance candidate. The three cards still rank the returned paths. Fuel depends on distance alone in this build, so SHORTEST and FUEL SAVER share a winner. Use `flutter test test/google_routes_test.dart` to exercise traffic, combined and split responses, shared paths, errors, settings and three distinct winners without billing.

- Car uses OSRM driving. If that fails, the app tries Valhalla auto. Both can return expressways.
- Bike uses Valhalla motorcycle with highway and toll preferences set to zero. The [RDA expressway guide](https://exway.rda.gov.lk/exway/index.php?page=userguide) prohibits motorcycles. [Valhalla preferences](https://valhalla.github.io/valhalla/api/route/api-reference/) alone cannot guarantee exclusion. The app requires explicit highway and toll clearance in each trip and leg summary, checks maneuver type, flags and street names, and discards unsuitable alternatives. No car fallback is permitted for Bike. This conservative filter may also omit some usable routes. Always check current access signs.
- Try **Fort Railway Station** to **LNBTI Japanese IT University**. The [main campus address](https://lnbti.lk/contact-details/) is 278 High Level Road, Maharagama. The [approximate campus coordinates](https://lk.near-place.com/lnbti-lanka-nippon-biztech-institute-no-278-high-level-road-maharagama) are 6.8453124, 79.9364607. The entrance has not been field-checked. Typing LNBTI, its longer name, or the name with Maharagama gives an on-device match even if Photon has no record. Other offline names can include their district.
- Pins remain visible while routing and after errors. If an endpoint is more than 75 m from its pin, review the distance warning and choose a closer entrance if necessary.

## Finding places

- Move the map to an area, then tap Fuel or swipe the categories for restaurants, supermarkets, pharmacies and more. Nearby searches use a 4 km radius around the map centre. The distance shown alongside a place is straight-line distance from that centre.
- Type a name and submit it to search Sri Lanka. Select Worldwide in the top right for a global online search. Tap Map above the results to compare numbered pins, then choose a pin or use the arrows to select a destination or start.
- Text search uses up to 30 Photon results plus up to 24 Sri Lankan GeoNames matches, with close duplicates removed. The bundled lookup can find names and some alternate spellings without an internet connection. Full map tiles, routing and live provider results need a connection. The data can be incomplete or out of date.

## Try a trip

1. Choose a vehicle and open **Me → Fuel settings**. Set km/L, idle litres per hour and LKR per litre. The example defaults are 10 km/L and 0.8 L/h for Car, 35 km/L and 0.2 L/h for Bike, and LKR 300/L.
2. Search for your destination and submit the query. You can also hold the map to drop a pin, or use the pin button to position the map under a fixed marker.
3. Select a start or use your current location. Try Fort Railway Station and Galle Face Green without granting GPS access.
4. Tap a road to select it. Expand the panel and choose Steps for directions if the router provided turn information.
5. Start from a point on the chosen road. Keep the app open. Check voice, remaining distance, ETA and the turn banner. Tap End to return to route selection.

This prototype has no background navigation, offline routing or independent verification of road restrictions. Check the route before driving. GPS matching uses the closest segment and can be wrong near parallel roads and intersections. Map pins can be some distance from the nearest routable road.

## How estimates work

The calculation uses trip totals in metres and seconds. Google estimates are a snapshot at planning time. Invalid candidates with missing duration data are discarded.

```
delay_hours = max(0, duration - staticDuration) / 3600
litres = (distanceMeters / 1000) / kmpl + delay_hours * idle_litres_per_hour
cost_lkr = litres * price_per_litre
```

For 10 km at 10 km/L with a 30-minute traffic delay and 0.8 L/h idle consumption, the estimate is 1.40 L or LKR 420 at LKR 300/L. The estimate treats all traffic delay as idling and excludes terrain, driving style, vehicle load and toll charges. The result is a minimum among returned eligible routes.

## Build

Use Flutter 3.47.9 with Dart 3.13.7, JDK 21 and Android SDK 36. The project targets Android only.

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

The local test APK is at `build/app/outputs/flutter-apk/app-release.apk`. The release configuration currently signs with the local Android debug key for testing. Configure an application ID and production signing before distribution.

## Services and privacy

The app stores bookmarked coordinates, names and vehicle settings in Android preferences. Place queries and an approximate map centre go to Photon. A category search may also send the category and approximate map centre to Overpass if Photon fails or returns no matching results. In a Google build the map uses Google Maps SDK and route endpoints, including GPS if selected, go to Google Routes. In a keyless test build endpoints go to OSRM for Car and Valhalla for Bike. A failed Car request sends the endpoints to Valhalla as well. The test build requests tiles from OpenStreetMap for the viewed area. Google guidance uses the Google Navigation SDK and device location. The keyless build matches positions on the phone and uses the Android speech engine. Replanning sends new endpoints.

For personal testing only. Public demo services may throttle or fail. Before distribution, provision suitable services and review applicable attribution, privacy and usage requirements. Use Flutter build arguments `--dart-define=SEARCH_HOST=...`, `--dart-define=ROUTE_HOST=...`, `--dart-define=DIRECTIONS_HOST=...` for Valhalla (HTTPS hostnames only) and `--dart-define=NEARBY_HOST=...` for the Overpass endpoint. Set `--dart-define=TILES=...` (HTTPS URL template with {z}, {x} and {y}). Adjust attribution if the provider changes.

- [OpenStreetMap contributors and data licence](https://www.openstreetmap.org/copyright)
- [OpenStreetMap tile usage](https://operations.osmfoundation.org/policies/tiles/)
- [Photon place search](https://github.com/komoot/photon)
- [OSRM routing](https://project-osrm.org/)
- [Valhalla routing and demo server policy](https://github.com/valhalla/valhalla#demo-server) · The app includes its client ID. Contact the operators before public distribution if using the demo server.


## Sri Lanka place data

The bundled index is a filtered, reformatted extract from [GeoNames Sri Lanka](https://download.geonames.org/export/dump/LK.zip), © GeoNames, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). It includes 54,430 records in this build. Entries include geographic features and administrative areas. They do not all represent separate businesses. Rebuild it with `python3 tool/prepare_places.py path/to/LK.zip`. The OpenStreetMap results are queried separately through Photon and [Overpass](https://wiki.openstreetmap.org/wiki/Overpass_API).

## Route conditions in 0.7.0

On the OpenStreetMap build, choose a route and tap the mapped light count to see junctions in travel order. Tap an entry to zoom in. Matching uses the selected geometry and an offline snapshot. Points within 15 metres of the path are candidates. Stop lines within 40 metres along the path are grouped. Locations are approximate, including on parallel roads and overpasses. Missing points do not imply a clear road. These markers show neither signal phase nor traffic speed and do not influence route ranking.

The signal coordinates in `lib/signal_points.dart` are © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), distributed under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/). To refresh, export the following Overpass query as JSON and run `python3 tool/prepare_signals.py signals.json`. Update the snapshot month displayed in the route sheet.

```
[out:json][timeout:30];
node["highway"="traffic_signals"](5.8,79.5,9.95,82.0);
out skel qt;
```

Google-configured builds instead use the Maps traffic layer where available. Tap the traffic row to toggle the layer. The estimated delay compares the selected route's traffic-aware and static durations at planning time.

## Driving options in 0.8.0

- **Smart Route** is the default vehicle recommendation. It selects the lowest score among actual candidates. Each minute adds 30 points, each kilometre adds 25, each estimated litre adds 250, each turn adds 10 and each nearby mapped signal group adds 25. These are comparison weights only. They do not change the displayed travel time or fuel. Signal coverage is incomplete.
- **Navigation settings → Avoid narrow roads** is off by default on the OpenStreetMap build. Enabling it recalculates through [Valhalla](https://valhalla.github.io/valhalla/api/route/api-reference/) with extra cost for service roads, low preference for living streets and tracks, and 2.2 metres of requested width clearance for cars. Bike expressway and toll checks stay active. Missing road data means a wide route cannot be guaranteed. Google builds omit this option.
- **Digital speedometer** displays km/h during foreground navigation. In OpenStreetMap mode, it clears unreliable readings and readings older than five seconds. Google guidance uses its built-in speedometer where supported.
- **Theme** in Navigation settings offers Light, Dark, System default and Auto. Auto estimates daylight when coordinates are available, with an ambient light override during guidance. It falls back to local time without coordinates. Google guidance uses the SDK's automatic night mode.
- **Turn markers** show the next manoeuvre at the junction during OpenStreetMap guidance and preview. Roundabouts use the driving side for entry and preserve the supplied exit number. An arrow is a manoeuvre cue, not a lane assignment.
- **Trip progress** compares distance along the selected route with the planned distance from the navigation start. Replanning includes distance recorded before the new route.
- **Trip summary** opens after End or arrival during live OpenStreetMap guidance. Distance is estimated from GPS speeds, with readings below 0.55 m/s treated as stopped. Missing or unreliable readings, gaps over five seconds and time away from the app are excluded from the moving and stopped totals. Save trip history is on by default. Turn it off in Settings to stop recording future trips.

## Navigation and preview in 1.0.0

These controls apply to the OpenStreetMap Android build. Google-configured builds retain their separate SDK guidance screen.

1. Choose a destination and start. The default selection is Smart Route. Expand Route details and use **Add stop** to search for an intermediate place or drop a pin. Stops are visited in list order. Use the up arrow to move a stop earlier or the cross to remove it. Swapping the endpoints also reverses the stop order.
2. Check the numbered pins and selected road. Changing stops recalculates the trip using the current vehicle and road preferences. OSRM or Valhalla receives all requested coordinates. Alternatives may be limited for multi-stop trips. Motorcycle restrictions are checked on each leg. The ETA excludes time spent parked.
3. Tap **Preview** to simulate the selected road without live GPS tracking, speech or rerouting. Pause, drag the slider, play again or tap **Exit** to return to the comparison. Playback is accelerated and pauses in the background. Loading routes and uncached map tiles still needs internet access.
4. Tap **Start** for live guidance. The vehicle follows the road between GPS updates. The map faces the travel direction, zooms out at speed and zooms in near a turn. The compass switches between heading up and north up. Drag or pinch to inspect the map. Following resumes after ten seconds without gestures or when you tap **Re-center**.
5. The grey line shows the completed part of the current route. On a reroute the line starts again at the new origin and only outstanding stops are requested. Keep it open for live GPS guidance.

## Walking and parking in 1.4.0

Choose **Walk** next to Car and Bike on the OpenStreetMap build. Choose any destination, compare Fastest and Shortest, then tap Start. Valhalla receives the start, stops and destination for pedestrian routing. There is no driving fallback. Alternatives depend on available paths. Walking uses manual start, foreground GPS, voice cues, route recalculation and separate trip history without fuel estimates. Check local crossings, access and signs.

After a live car or motorcycle trip, choose **Save location** in the summary or **Not now**. Saving stores one parking point locally. Check the GPS accuracy and add an optional floor, slot, note or gallery photo. Replacing a saved location also replaces its details. The floating parking card appears on the home map at launch and when returning to the planner after backgrounding. **Walk to vehicle** requests a pedestrian route to the saved point. The direct distance and compass point toward the vehicle, regardless of obstacles. The arrow requires a usable rotation sensor. GPS and compass readings may be unreliable indoors. Use **Keep looking** to stay in navigation or **I've found it** to clear parking.

While parking is saved and the app is open, foreground GPS can detect a possible pickup. This uses additional battery. The app looks for a slow fix within 30 m, then over 15 km/h for 15 continuous seconds with displacement. It waits for a stopped reading before asking to clear the location. Nothing is deleted automatically. Clearing parking does not remove separately recorded trip history. Delete those trips in Trip history if needed.

## Trip tools

Use the profile icon beside the travel modes in the OpenStreetMap build.

- **My vehicles** saves named profiles. Fuel use, remaining range and cost are estimates. Correct remaining fuel after refuelling.
- **Trip history** stores completed session details and sampled GPS tracks locally. Filter trips by date or vehicle, delete entries or plan another trip from your current position. Previews are excluded.
- **Save location** in the trip summary saves a location, optional notes and a copy of a chosen photo locally. **Walk** on the parking card requests walking directions from Valhalla using current and parking coordinates. Delete the saved parking entry to remove its stored copy.
- Search along your route for stops. Overpass receives route area queries. Checking a detour sends the proposed stop to the routing provider.
- While navigating, Overpass receives approximate position queries for nearby posted speed data. Speed alerts and lane arrows depend on map coverage. Always follow posted signs. The roundabout diagram requires known approach and exit directions.
- **3D** requests styles and map tiles for the displayed area from OpenFreeMap. Building detail varies by area. Switch to 2D if the style cannot load. Both views use the same selected route.
