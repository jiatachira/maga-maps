# Maga Maps for Android

A Flutter driving route planner with a Colombo starting view. It uses online maps, search and routing. GPS is optional for planning.

## Install and update

[Download the latest Android APK](https://github.com/jiatachira/maga-maps/releases/latest) from the release assets. Install version 0.6.0 or later once by hand. This testing build uses OpenStreetMap without Google API keys or live traffic. Compare Fastest, Shortest and Fuel Saver, select a card and tap Start for foreground navigation. Two or more cards may show the same road.

Open **Navigation settings → App updates → Check for updates** while parked. The app also checks GitHub on launch and caches successful results for 24 hours. A badge on the settings icon signals an update. The check sends no routes, search terms or location to GitHub.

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
4. Check the Google logo, both map screens, long-press pins, three route cards, warnings and GPS on a Google Play Services device. A configured Maps key with a missing Routes key shows a setup error. Failed Google requests never switch to another routing provider.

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

- Choose a card, then tap **Start**. Settings next to the fuel icon control **Auto-start** and **Voice guidance**. Auto-start defaults off. Enabling it requires location permission and, on a configured Google build, acceptance of the SDK terms. The highlighted route is the active selection. Ending a trip disarms auto-start until another selection or a new trip.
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

Only winning paths appear. Identical geometry, including repeated vertices and extra points on a straight edge, is drawn once. The shared road label lists its categories. The selected card sets its colour, thickness and drawing order. Changing fuel settings ranks the same candidates again without a network request.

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
- Text search uses up to 30 Photon results plus up to 24 Sri Lankan GeoNames matches, with close duplicates removed. The bundled lookup can find names and some alternate spellings without an internet connection. Full map tiles, routing and nearby businesses need a connection. The data can be incomplete or out of date.

## Try a trip

1. Choose a vehicle and tap the green fuel pump. Set km/L, idle litres per hour and LKR per litre. The example defaults are 10 km/L and 0.8 L/h for Car, 35 km/L and 0.2 L/h for Bike, and LKR 300/L.
2. Search for your destination and submit the query. You can also hold the map to drop a pin, or use the pin button to position the map under a fixed marker.
3. Select a start or use your current location. Try Fort Railway Station and Galle Face Green without granting GPS access.
4. Tap a card to select a route. Scroll the panel to Steps for directions if the router provided turn information.
5. Start from a point on the chosen road. Keep the app open. Check voice, remaining distance, ETA and the turn banner. Tap End to return to the three options.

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
