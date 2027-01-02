import 'dart:async';
import 'dart:math' as math;

import 'assist.dart';
import 'travel_tools.dart';
import 'road_report.dart';
import 'catalog.dart';
import 'discover.dart';
import 'design.dart';
import 'route_split.dart';
import 'live_routes.dart';

import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:google_maps_flutter/google_maps_flutter.dart' as g;

import 'comparison.dart';
import 'street_tiles.dart';
import 'guidance.dart';
import 'motion.dart';
import 'panels.dart';
import 'trips.dart';
import 'updates.dart';
import 'signals.dart';
import 'journey.dart';
import 'garage.dart';
import 'logbook.dart';
import 'along.dart';
import 'city_map.dart';
import 'road_help.dart';
import 'trip_record.dart';
import 'trip_widgets.dart';
import 'parking.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const platform = MethodChannel('lk.maga.maga/google');
  final config = await platform.invokeMapMethod<String, dynamic>(
    'configuration',
  );
  final headers = config?['maps'] == true
      ? Map<String, String>.from(config!['headers'] as Map)
      : null;
  if (headers == null) await loadStreetStyle();
  runApp(Maga(googleHeaders: headers));
}

enum Appearance {
  auto('Auto'),
  light('Light'),
  dark('Dark'),
  system('System default');

  const Appearance(this.label);
  final String label;
}

class Maga extends StatefulWidget {
  const Maga({
    super.key,
    this.client,
    this.tiles = true,
    this.googleHeaders,
    this.fixes,
  });
  final http.Client? client;
  final Stream<Position>? fixes;
  final bool tiles;
  final Map<String, String>? googleHeaders;
  @override
  State<Maga> createState() => _MagaState();
}

class _MagaState extends State<Maga> {
  bool dark = nightAt(clock.now());

  @override
  Widget build(BuildContext context) => MaterialApp(
    themeAnimationDuration: const Duration(milliseconds: 1200),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    darkTheme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: blue,
        brightness: Brightness.dark,
      ).copyWith(surface: ink, primary: const Color(0xffa6caff)),
      scaffoldBackgroundColor: ink,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 50),
          textStyle: const TextStyle(
            fontFamily: "Roboto",
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
    ),
    debugShowCheckedModeBanner: false,
    title: 'Maga Maps',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: blue)
          .copyWith(primary: blue, surface: Colors.white, onSurface: ink),
      scaffoldBackgroundColor: Colors.white,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: pale,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 50),
          textStyle: const TextStyle(
            fontFamily: "Roboto",
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
      ),
    ),
    home: Planner(
      onDark: (value) {
        if (dark != value) setState(() => dark = value);
      },
      fixes: widget.fixes,
      client: widget.client,
      tiles: widget.tiles,
      googleHeaders: widget.googleHeaders,
    ),
  );
}

class Planner extends StatefulWidget {
  final ValueChanged<bool> onDark;
  const Planner({
    required this.onDark,
    super.key,
    required this.client,
    required this.tiles,
    this.googleHeaders,
    this.fixes,
  });
  final http.Client? client;
  final Stream<Position>? fixes;
  final bool tiles;
  final Map<String, String>? googleHeaders;
  @override
  State<Planner> createState() => _PlannerState();
}

class _PlannerState extends State<Planner>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late final book = Journal(storage);
  List<Profile> profiles = [];
  String? profileId;
  Profile? get profile => walking
      ? null
      : profiles
            .where((p) => p.id == profileId && p.bike == isBike)
            .firstOrNull;
  bool speedAlerts = true;
  bool liveAlternatives = true;
  bool saveHistory = true;
  bool suggestions = false, skippedSuggestion = false;
  final searchArea = ValueNotifier(false);
  Timer? areaTimer;

  Future<void> exploreArea() async {
    final data = catalog;
    if (data == null) return;
    final selected = await showModalBottomSheet<Place>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) =>
          AreaExplorer(data, centre, (c, p) => details(c, p, 'Directions')),
    );
    if (mounted && selected != null && !navigating) select(selected, false);
  }

  Widget suggestionCard() {
    if (!saveHistory ||
        !suggestions ||
        skippedSuggestion ||
        !freshOrigin ||
        (!hideParking && parked != null)) {
      return const SizedBox.shrink();
    }
    final choice = suggestDestination(book.trips, gps!, clock.now(), travel);
    if (choice == null) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.auto_awesome_rounded),
      title: Text(
        'Heading to ${choice.end.name}?',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        'Usually ${choice.km.toStringAsFixed(1)} km · ${durationLabel(choice.seconds)}${walking ? "" : " · LKR ${choice.cost.round()}"}',
      ),
      onTap: () {
        setState(() => skippedSuggestion = true);
        select(choice.end, false);
      },
      trailing: IconButton(
        tooltip: 'Dismiss suggestion',
        onPressed: () => setState(() => skippedSuggestion = true),
        icon: const Icon(Icons.close),
      ),
    );
  }

  bool show3d = false;
  bool addingDetour = false;
  int? limit;
  LatLng? speedArea;
  List speedWays = [];
  DateTime? lastSpeedQuery;
  SpeedAlerts speedGuard = SpeedAlerts();
  static const device = MethodChannel('lk.maga.maga/assist');
  Set<Aid> mutedAids = {Aid.rain};
  DriveAssist helper = DriveAssist();
  Timer? sampleTimer, tipTimer;
  Tip? tip;
  bool ecoView = false, sampling = false;
  DateTime? lastGood;
  LatLng? signalAhead;
  double? baselineCost;
  bool get assisting => mounted && navigating && !preview && foreground;
  void pauseAssist() {
    clearLiveRoutes(resetCadence: false);
    sampleTimer?.cancel();
    tipTimer?.cancel();
    tip = null;
    helper.last = null;
    helper.stopped = Duration.zero;
    helper.ambient.since = null;
    helper.ambient.dark = false;
    helper.queue.clear();
    device.invokeMethod<void>('stop').catchError((Object _) {});
  }

  void runAssist() {
    lastGood = clock.now();
    sampleTimer?.cancel();
    sampleTimer = Timer.periodic(const Duration(seconds: 2), (_) => sample());
    sample();
  }

  final _splitCache = Expando<List<RouteSplit>>();
  final _splitStages = <RouteSplit, int>{};
  RouteSplit? get nextSplit {
    if (api.google || comparison == null || comparison!.lines.length < 2) {
      return null;
    }
    final road = activeRoad;
    final forks = _splitCache[road] ??= ([
      for (final line in comparison!.lines)
        if (line != road) ?RouteSplit.compare(road, line),
    ]..sort((a, b) => a.metres.compareTo(b.metres)));
    return forks.where((f) => !navigating || f.metres > travelled).firstOrNull;
  }

  void considerSplit(bool turning) {
    helper.queue.removeWhere((t) => t.kind == Aid.split);
    if (turning ||
        rerouting ||
        mutedAids.contains(Aid.split) ||
        tip?.kind == Aid.split) {
      return;
    }
    final fork = nextSplit;
    if (fork == null) return;
    final left = fork.metres - travelled;
    if (left > 5000 || left < math.max(120, (speed ?? 0) * 3)) return;
    final stage = left <= 550 ? 2 : 1;
    if ((_splitStages[fork] ?? 0) >= stage) return;
    final amounts = fork.savings(vehicle, walking: walking);
    helper.add(
      Tip(
        Aid.split,
        fork.title(travelled),
        '✓ ${fork.direction} · ${amounts.$1}\n${fork.alternative} · ${amounts.$2}',
      ),
    );
  }

  void present() {
    if (!assisting) return;
    final now = clock.now();
    final p = progress;
    final turning =
        helper.low ||
        p == null ||
        p.offRoute ||
        p.toTurn < (walking ? 40 : math.max(110, (speed ?? 0) * 2.5));
    considerSplit(turning);
    final expiredSplit =
        tip?.kind == Aid.split &&
        (rerouting || nextSplit == null || nextSplit!.metres - travelled < 100);
    if ((turning || expiredSplit) && tip != null && !tip!.urgent) {
      tipTimer?.cancel();
      setState(() => tip = null);
    }
    if (tip != null &&
        !helper.queue.any(
          (e) => e.priority > tip!.priority || e.urgent && e.kind == tip!.kind,
        )) {
      return;
    }
    final t = helper.next(now, turning, mutedAids);
    if (t == null) return;
    if (t.kind == Aid.split) {
      final fork = nextSplit!;
      _splitStages[fork] = fork.metres - travelled <= 550 ? 2 : 1;
    }
    setState(() => tip = t);
    tipTimer?.cancel();
    tipTimer = Timer(
      Duration(
        seconds: t.success
            ? 2
            : t.urgent
            ? 3
            : t.kind == Aid.lamps
            ? 4
            : 5,
      ),
      () {
        if (mounted) {
          setState(() => tip = null);
          present();
        }
      },
    );
  }

  Future<void> sample() async {
    if (!assisting || sampling) return;
    final session = helper;
    sampling = true;
    Map data = {};
    try {
      data = await device.invokeMethod<Map>('sample') ?? {};
    } catch (_) {
      /* solar fallback */
    } finally {
      sampling = false;
    }
    if (!assisting || session != helper) return;
    final now = clock.now();
    final point = latestPosition == null ? gps : pointOf(latestPosition!);
    helper.sensors(data, now, solarNight(now, point), !walking, ecoView);
    refreshNight();
    if (lastGood != null &&
        now.difference(lastGood!).inSeconds >= 8 &&
        !helper.low) {
      helper.low = true;
      helper.add(
        const Tip(
          Aid.gps,
          'GPS signal weak',
          'Waiting for a reliable position',
        ),
      );
    }
    if (helper.low || progress == null || progress!.offRoute) {
      helper.queue.removeWhere(
        (e) => e.kind == Aid.signal || e.kind == Aid.bend,
      );
      if (signalAhead != null) setState(() => signalAhead = null);
    }
    if (!walking && !helper.low && progress != null && !progress!.offRoute) {
      final p = progress!;
      final tank = profile;
      if (tank != null && trip != null) {
        final used =
            trip!.metres / 1000 / vehicle.kmpl +
            trip!.stopped.inSeconds / 3600 * vehicle.idle;
        helper.range(
          p.left,
          math.max(0, tank.left - used) * vehicle.kmpl * 1000,
        );
      }
      helper.queue.removeWhere(
        (e) => e.kind == Aid.signal || e.kind == Aid.bend,
      );
      final bend = bendAhead(journey!, travelled, p.toTurn);
      if (bend != null && (speed ?? 0) > 10) helper.add(bend);
      final upcoming = lights
          .where((s) => s.along > travelled + 65 && s.along < travelled + 165)
          .firstOrNull;
      final pointAhead = mutedAids.contains(Aid.signal)
          ? null
          : upcoming?.point;
      if (signalAhead != pointAhead) setState(() => signalAhead = pointAhead);
      if (upcoming != null && (speed ?? 0) > 15) {
        helper.add(
          Tip(
            Aid.signal,
            'Mapped traffic light',
            'About ${distanceLabel(upcoming.along - travelled)} ahead',
          ),
        );
      }
    }
    present();
    if (!mutedAids.contains(Aid.rain) &&
        !helper.low &&
        journey != null &&
        (helper.weather == null ||
            now.difference(helper.weather!).inMinutes >= 15)) {
      helper.weather = now;
      final point = journey!.at(travelled + (walking ? 500 : 3000)).point;
      try {
        if (await rainAt(api.client, point) && assisting && helper == session) {
          helper.add(
            const Tip(
              Aid.rain,
              'Rain possible nearby',
              'Route area · Open-Meteo',
            ),
          );
          present();
        }
      } catch (_) {
        /* No weather estimate. */
      }
    }
  }

  void toggleEco() {
    setState(() {
      ecoView = !ecoView;
      if (ecoView) show3d = false;
      tip = null;
    });
    tipTimer?.cancel();
  }

  Widget smartAlert() {
    final t = tip;
    return AnimatedSwitcher(
      duration: Duration(milliseconds: ecoView ? 0 : 250),
      transitionBuilder: (w, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, .18),
            end: Offset.zero,
          ).animate(a),
          child: w,
        ),
      ),
      child: t == null
          ? const SizedBox.shrink()
          : AssistBanner(t, isBike, () {
              if (t.action == ActionLink.eco) {
                toggleEco();
                return;
              }
              setState(() => tip = null);
              tipTimer?.cancel();
              alongRoad(
                t.action == ActionLink.rest ? Nearby.food : Nearby.fuel,
              );
            }, key: ObjectKey(t)),
    );
  }

  Future<void> assistSettings() async {
    final choices = {...mutedAids};
    final apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * .78,
            child: Column(
              children: [
                const Text('Smart Drive Assist', style: title),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    children: [
                      const Text(
                        'Reminders use available phone sensors and map data. Check conditions and signs yourself.',
                      ),
                      for (final a in Aid.values)
                        SwitchListTile(
                          secondary: Icon(a.icon),
                          title: Text(a.label),
                          value: !choices.contains(a),
                          subtitle: a == Aid.rain
                              ? const Text(
                                  'Send approximate route area to Open-Meteo during navigation. Forecasts may be wrong.',
                                )
                              : a == Aid.fuel
                              ? const Text(
                                  'Needs remaining fuel in My vehicles.',
                                )
                              : null,
                          onChanged: (v) => update(() {
                            if (v) {
                              choices.remove(a);
                            } else {
                              choices.add(a);
                            }
                          }),
                        ),
                      TextButton(
                        onPressed: () =>
                            launchUrl(Uri.parse('https://open-meteo.com/')),
                        child: const Text('Weather data by Open-Meteo'),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Save preferences'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (apply == true && mounted) {
      setState(() => mutedAids = choices);
      save();
      refreshNight();
    }
  }

  void roadSpeed(Progress match) {
    if (walking ||
        !widget.tiles ||
        preview ||
        match.offRoute ||
        match.gap > 12 ||
        !foreground) {
      limit = null;
      return;
    }
    final point = match.snapped;
    limit = mappedLimit(speedWays, point, match.heading);
    final now = clock.now();
    if (speedAlerts && speedGuard.check(limit, speed, now) && voice) {
      GuidanceDevice.say('Slow down. Mapped limit $limit kilometres per hour.');
    }
    if (speedArea != null && metresBetween(speedArea!, point) < 750) return;
    if (lastSpeedQuery != null &&
        now.difference(lastSpeedQuery!).inSeconds < 45) {
      return;
    }
    lastSpeedQuery = now;
    final current = trip;
    api
        .limits(point)
        .then((ways) {
          if (!mounted ||
              !foreground ||
              current != trip ||
              !navigating ||
              preview) {
            return;
          }
          speedArea = point;
          speedWays = ways;
          final p = progress;
          if (p != null && p.gap <= 12) {
            setState(() => limit = mappedLimit(ways, p.snapped, p.heading));
          }
        })
        .catchError((Object _) {
          /* No sign if map data is unavailable. */
        });
  }

  void exploreCity() {
    final at = centre;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('Explore in 3D')),
          body: CityMap(
            point: at,
            route: null,
            bearing: 0,
            zoom: 17,
            speed: 0,
            follow: false,
            dark: night,
            fail: () {
              if (ctx.mounted && ModalRoute.of(ctx)?.isCurrent == true) {
                Navigator.pop(ctx);
                notice('3D map unavailable.');
              }
            },
          ),
        ),
      ),
    );
  }

  Widget layeredMap() {
    if (api.google) return mapView();
    final useVector =
        show3d && navigating && widget.tiles && vehiclePoint != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(ignoring: useVector, child: mapView()),
        if (useVector)
          ListenableBuilder(
            listenable: glide,
            builder: (_, _) => CityMap(
              mode: travel,
              key: ValueKey((drive, night)),
              point: vehiclePoint!,
              route: drive,
              bearing: headingUp ? heading : 0,
              heading: heading,
              zoom: cameraZoom,
              speed: preview ? 45 : speed ?? 0,
              follow: follow,
              dark: night,
              next: progress?.next.path.firstOrNull,
              fail: () {
                if (mounted) {
                  setState(() => show3d = false);
                  notice('3D map unavailable. Switched to 2D.');
                }
              },
            ),
          ),
      ],
    );
  }

  List<Place> tripStops = [];
  Future<void> garage() async {
    final value = await Navigator.push<(List<Profile>, String?)>(
      context,
      MaterialPageRoute(
        builder: (_) => Garage(
          profiles,
          profileId,
          Profile('', '', isBike, 'Petrol 92', isBike ? 12 : 40, 0, vehicle),
        ),
      ),
    );
    if (!mounted || value == null) return;
    final old = travel;
    setState(() {
      profiles = value.$1;
      profileId = value.$2;
      final chosen = profiles.where((p) => p.id == profileId).firstOrNull;
      if (chosen != null) {
        travel = chosen.bike ? TravelMode.motorcycle : TravelMode.car;
      }
      if (old != travel) {
        resetRoutes();
      } else if (routes.isNotEmpty) {
        comparison = Comparison(routes, vehicle);
        chosenRoad = null;
      }
    });
    save();
    if (old != travel && start != null && end != null) await plan();
  }

  Json? pendingPickup;
  PickupDetector pickup = PickupDetector();
  bool gpsAvailable = false,
      returnPrompt = false,
      nearOffered = false,
      cardOpen = false;
  Position? latestPosition;
  LatLng? get parked =>
      book.parking == null ? null : coordinate(book.parking!['xy']);
  bool get collecting => walking && parked != null && end?.point == parked;
  bool get watchPickup =>
      foreground &&
      !api.google &&
      gpsAvailable &&
      (!pickup.offered ||
          (pendingPickup != null && pendingPickup == book.parking)) &&
      parked != null &&
      !preview;

  Future<void> parking() async {
    final before = book.parking?['time'];
    final walk = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ParkingPage(book, () => position())),
    );
    if (!mounted) return;
    if (before != book.parking?['time']) {
      pickup = PickupDetector();
      pendingPickup = null;
    }
    setState(() {});
    syncPickup();
    if (walk == true) await walkBack();
  }

  void syncPickup() {
    if (!mounted || navigating || preview || starting) return;
    if (watchPickup || watchAuto) {
      track();
    } else if (stream != null) {
      haltTracking();
    }
  }

  Future<void> offerParking(
    Position? fix,
    Place destination,
    DateTime finished,
  ) async {
    if (fix == null ||
        finished.difference(fix.timestamp).abs().inSeconds > 15) {
      final here = await position();
      if (!mounted || here == null) return;
      fix = latestPosition;
      if (fix == null ||
          clock.now().difference(fix.timestamp).abs().inSeconds > 15) {
        notice('GPS position is stale. Try Park here using GPS.');
        return;
      }
      if (fix.accuracy > 15) {
        final ok = await confirmPark(
          'Low GPS accuracy',
          'Position may be off by ±${fix.accuracy.round()} m. Save anyway?',
          'Save anyway',
          'Cancel',
        );
        if (!mounted || !ok) return;
      }
    }
    final point = pointOf(fix);
    final label = metresBetween(point, destination.point) < 75
        ? 'Near ${destination.name}'
        : '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';
    try {
      await book.park({
        'xy': [point.longitude, point.latitude],
        'time': finished.toIso8601String(),
        'place': label,
        'accuracy': fix.accuracy,
      });
    } catch (_) {
      if (mounted) notice('Could not save parking. Try again in Trip tools.');
      return;
    }
    if (!mounted) return;
    pickup = PickupDetector();
    pendingPickup = null;
    gpsAvailable = true;
    syncPickup();
    clear();
    setState(() => hideParking = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Parking saved'),
        action: SnackBarAction(label: 'Add details', onPressed: parking),
      ),
    );
  }

  Future<bool> confirmPark(
    String title,
    String body,
    String yes,
    String no,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(no),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> clearParking() async {
    try {
      await book.park(null);
      pendingPickup = null;
    } catch (_) {
      if (mounted) notice('Could not clear parking.');
      return;
    }
    if (!mounted) return;
    setState(() {});
    syncPickup();
    notice('Parking cleared');
  }

  Future<void> checkPickup() async {
    if (cardOpen || ModalRoute.of(context)?.isCurrent != true) {
      pickup.offered = false;
      return;
    }
    final record = book.parking;
    final clear = await confirmPark(
      'Driving again?',
      'Clear your saved parking location?',
      'Clear',
      'Keep saved',
    );
    if (!mounted) return;
    if (clear && record == book.parking) await clearParking();
    syncPickup();
  }

  Future<void> showPark() async {
    final data = book.parking;
    if (data == null ||
        cardOpen ||
        !foreground ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    cardOpen = true;
    final fix = latestPosition;
    final here =
        fix != null &&
            clock.now().difference(fix.timestamp).abs().inSeconds < 30
        ? pointOf(fix)
        : null;
    final action = await showModalBottomSheet<ParkAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ParkCard(data, here, clock.now()),
    );
    cardOpen = false;
    if (!mounted || book.parking != data) return;
    if (action == ParkAction.clear) {
      final wasWalking = collecting && navigating;
      await clearParking();
      if (mounted && wasWalking && navigating && book.parking == null) stop();
    }
  }

  Future<void> walkBack() async {
    final target = parked;
    if (target == null || navigating || starting) return;
    final id = generation;
    final here = await position();
    if (!mounted ||
        id != generation ||
        target != parked ||
        here == null ||
        navigating) {
      return;
    }
    if (metresBetween(here, target) < 15 &&
        (latestPosition?.accuracy ?? 100) <= 20) {
      await showPark();
      if (!mounted || target != parked) return;
      if (metresBetween(here, target) < 2) {
        await parking();
        return;
      }
    }
    setState(() {
      resetRoutes();
      travel = TravelMode.walk;
      gps = here;
      stops.clear();
      start = Place('My location', here);
      end = Place('Parked vehicle', target);
    });
    await plan();
    if (mounted &&
        collecting &&
        comparison != null &&
        !navigating &&
        !starting &&
        foreground &&
        ModalRoute.of(context)?.isCurrent == true) {
      await begin();
    }
  }

  Future<void> onLaunch() async {
    await centerOnLaunch();
    if (!mounted || api.google || navigating || end != null) return;
    syncPickup();
    if (mounted) setState(() => hideParking = false);
  }

  Future<void> history() async {
    final t = await Navigator.push<TripLog>(
      context,
      MaterialPageRoute(builder: (_) => HistoryPage(book)),
    );
    if (!mounted || t == null) return;
    final here = await position();
    if (!mounted || here == null) return;
    setState(() {
      resetRoutes();
      travel = t.walking
          ? TravelMode.walk
          : t.bike
          ? TravelMode.motorcycle
          : TravelMode.car;
      start = Place('My location', here);
      end = t.end;
      stops
        ..clear()
        ..addAll(t.stops);
    });
    await plan();
  }

  double? get fuelLeft {
    final tank = profile;
    if (tank == null) return null;
    final t = trip;
    if (!navigating || t == null) return tank.left;
    return math.max(
      0,
      tank.left -
          t.metres / 1000 / vehicle.kmpl -
          t.stopped.inSeconds / 3600 * vehicle.idle,
    );
  }

  Future<void> alongRoad([Nearby? initial]) async {
    if (rerouting || starting || preview || routes.isEmpty) return;
    final selected = drive;
    final road = journey ?? Journey(selected);
    final here = progress ?? selected.matchLeg(selected.path.first, 0);
    if (here.offRoute) {
      notice('Wait for a route before adding a stop.');
      return;
    }
    final live = navigating;
    final place = await Navigator.push<Place>(
      context,
      MaterialPageRoute(
        builder: (_) => AlongPage(
          api,
          road,
          live ? travelled : 0,
          end!,
          stops.skip(legIndex).toList(),
          travel,
          avoidNarrow,
          mode,
          vehicle,
          here,
          initial: initial,
          catalog: catalog,
          remainingLitres: fuelLeft,
        ),
      ),
    );
    if (place == null ||
        !mounted ||
        routes.isEmpty ||
        selected != drive ||
        live != navigating) {
      return;
    }
    if (live) {
      if (gps != null) await replan(gps!, extra: place);
    } else {
      stops.insert(0, place);
      await plan(preference: mode);
    }
  }

  int level = 1;
  bool moreNav = false, hideParking = false;
  final shortcuts = <String, Place>{};
  final recent = <Place>[];
  RoadLine? previous;
  final anchors = Expando<List<LatLng>>();
  List<LatLng> get bubblePoints =>
      anchors[comparison!] ??= bubbleAnchors(comparison!.lines);
  void restorePlaces(Json data) {
    for (final e in (data['shortcuts'] as Map? ?? {}).entries) {
      shortcuts[e.key] = Place.fromJson(e.value);
    }
    for (final p in data['recent'] ?? []) {
      recent.add(Place.fromJson(p));
    }
  }

  Future<void> speak() async {
    try {
      final words = await device.invokeMethod<String>('speak');
      if (mounted && words != null && words.trim().isNotEmpty) {
        await choose(false, query: words);
      }
    } catch (_) {
      if (mounted) {
        notice('Voice input unavailable. Type your destination.');
        choose(false);
      }
    }
  }

  Future<void> share() async {
    final stopsText = [
      for (final p in [start!, ...stops, end!])
        '${p.name} · https://www.openstreetmap.org/?mlat=${p.point.latitude}&mlon=${p.point.longitude}',
    ].join('\n');
    try {
      await device.invokeMethod(
        'share',
        'Maga Maps · ${activeRoad.name} · ${distanceLabel(drive.metres)} · ${durationLabel(drive.seconds)}\n$stopsText',
      );
    } catch (_) {
      if (mounted) notice('Sharing unavailable.');
    }
  }

  Future<void> shortcut(String key, {bool change = false}) async {
    final item = shortcuts[key];
    if (item != null && !change) {
      select(item, false);
      return;
    }
    final p = await Navigator.push<Object>(
      context,
      MaterialPageRoute(
        builder: (_) => Finder(
          api: api,
          centre: centre,
          saved: saved,
          origin: false,
          tiles: widget.tiles,
          shortcut: key,
          catalog: catalog,
          details: (ctx, p) => details(ctx, p, 'Set $key'),
        ),
      ),
    );
    if (mounted && p is Place) {
      setState(() => shortcuts[key] = p);
      save();
      notice('$key saved. Hold to change.');
    }
  }

  Widget quickPlaces() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final k in ['Home', 'Work'])
          Padding(
            padding: const EdgeInsets.only(right: 7, bottom: 5),
            child: GestureDetector(
              onLongPress: () => shortcut(k, change: true),
              child: ActionChip(
                elevation: 2,
                side: BorderSide.none,
                backgroundColor: Theme.of(context).colorScheme.surface,
                avatar: Icon(
                  k == 'Home' ? Icons.home_rounded : Icons.work_outline,
                  size: 17,
                ),
                label: Text(k),
                onPressed: () => shortcut(k),
              ),
            ),
          ),
        if (catalog != null)
          Padding(
            padding: const EdgeInsets.only(right: 7, bottom: 5),
            child: ActionChip(
              avatar: const Icon(Icons.explore_rounded, size: 18),
              label: const Text('Discover'),
              onPressed: exploreArea,
            ),
          ),
        Categories(onTap: (c) => choose(false, category: c)),
      ],
    ),
  );
  Future<void> dashboard() async {
    final now = clock.now();
    final trips = book.trips.where(
      (t) => t.date.month == now.month && t.date.year == now.year,
    );
    double sum(String key) => trips.fold(0.0, (a, t) => a + t.data[key]);
    final pick = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'My dashboard',
                style: Theme.of(ctx).textTheme.headlineSmall,
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(19),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(
                    colors: [Color(0xff113366), Color(0xff175895)],
                  ),
                ),
                child: DefaultTextStyle(
                  style: const TextStyle(color: Colors.white),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile == null
                            ? (walking
                                  ? 'Walking'
                                  : isBike
                                  ? 'Motorcycle'
                                  : 'Car')
                            : '${profile!.name}   ·   ~${profile!.range.round()} km range',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 16),
                      FittedBox(
                        child: Text(
                          '${sum("km").toStringAsFixed(1)} km   ·   LKR ${sum("cost").round()}',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const Text(
                        'This month  ·  Distance and estimated fuel cost',
                      ),
                    ],
                  ),
                ),
              ),
              for (final row in [
                ('garage', Icons.directions_car_outlined, 'My vehicles'),
                if (!walking)
                  ('fuel', Icons.local_gas_station_outlined, 'Fuel settings'),
                ('history', Icons.route_outlined, 'Trip history'),
                ('parking', Icons.local_parking, 'Find my vehicle'),
                ('saved', Icons.bookmarks_outlined, 'Saved places'),
                if (!api.google) ('city', Icons.apartment, 'Explore in 3D'),
                ('assist', Icons.auto_awesome_outlined, 'Smart Drive Assist'),
                ('settings', Icons.tune, 'Navigation settings'),
                ('updates', Icons.system_update, 'App updates'),
                if (recent.isNotEmpty)
                  (
                    'clear',
                    Icons.history_toggle_off,
                    'Clear recent destinations',
                  ),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(row.$2),
                  title: Text(row.$3),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(ctx, row.$1),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (pick) {
      case 'city':
        exploreCity();
      case 'garage':
        garage();
      case 'settings':
        navigationSettings();
      case 'fuel':
        settings();
      case 'history':
        history();
      case 'parking':
        parking();
      case 'saved':
        choose(false, bookmarks: true);
      case 'assist':
        assistSettings();
      case 'clear':
        setState(recent.clear);
        save();
      case 'updates':
        showUpdates();
    }
  }

  void showUpdates() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: UpdatePanel(updates),
        ),
      ),
    );
  }

  Widget homeDock() => Row(
    children: [
      Expanded(child: modePicker()),
      const SizedBox(width: 6),
      IconButton(
        tooltip: 'Saved places',
        onPressed: () => choose(false, bookmarks: true),
        icon: const Icon(Icons.bookmark_border_rounded),
      ),
      ListenableBuilder(
        listenable: updates,
        builder: (_, _) => IconButton(
          tooltip: 'Me',
          onPressed: dashboard,
          icon: Badge(
            isLabelVisible: updates.available != null,
            child: const Icon(Icons.account_circle_outlined),
          ),
        ),
      ),
    ],
  );
  Widget modePicker() => SizedBox(
    height: 43,
    child: LayoutBuilder(
      builder: (ctx, c) {
        final modes = TravelMode.values
            .where((m) => !api.google || m != TravelMode.walk)
            .toList();
        final narrow = c.maxWidth / modes.length < 72;
        return Material(
          borderRadius: BorderRadius.circular(16),
          color: Theme.of(ctx).colorScheme.surfaceContainer,
          child: Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                top: 3,
                bottom: 3,
                width: c.maxWidth / modes.length - 6,
                left: 3 + c.maxWidth * modes.indexOf(travel) / modes.length,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: blue,
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final m in modes)
                    Expanded(
                      child: Semantics(
                        selected: m == travel,
                        button: true,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => switchVehicle(m),
                          child: SizedBox.expand(
                            child: Flex(
                              direction: narrow
                                  ? Axis.vertical
                                  : Axis.horizontal,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  m == TravelMode.walk
                                      ? Icons.directions_walk
                                      : m == TravelMode.car
                                      ? Icons.directions_car_rounded
                                      : Icons.two_wheeler_rounded,
                                  color: m == travel ? Colors.white : null,
                                  size: narrow ? 17 : 20,
                                ),
                                if (!narrow) const SizedBox(width: 4),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      m == TravelMode.walk
                                          ? 'Walk'
                                          : m == TravelMode.car
                                          ? 'Car'
                                          : 'Bike',
                                      style: TextStyle(
                                        fontSize: narrow ? 11 : 13,
                                        color: m == travel
                                            ? Colors.white
                                            : null,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
  Widget parkedCard() {
    final p = parked!;
    final here = latestPosition;
    final minutes = clock
        .now()
        .difference(
          DateTime.tryParse(book.parking!['time'] ?? '') ?? clock.now(),
        )
        .inMinutes
        .clamp(0, 999999);
    final age = minutes < 60
        ? '$minutes min'
        : '${minutes ~/ 60} h ${minutes % 60} min';
    return floating(
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 9, 3, 9),
        child: Row(
          children: [
            const CircleAvatar(
              radius: 18,
              backgroundColor: blue,
              child: Icon(Icons.local_parking, color: Colors.white),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: InkWell(
                onTap: parking,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Your parked vehicle',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      '${here == null || clock.now().difference(here.timestamp).abs().inSeconds > 60 ? "" : "${distanceLabel(metresBetween(p, pointOf(here)))} · "}$age ago',
                      style: const TextStyle(fontSize: 12),
                    ),
                    if (parkingInfo(book.parking!).isNotEmpty)
                      Text(
                        parkingInfo(book.parking!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ),
            Tooltip(
              message: 'Walk to vehicle',
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                ),
                onPressed: locating ? null : walkBack,
                icon: const Icon(Icons.directions_walk, size: 18),
                label: const Text('Walk'),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Parking options',
              onSelected: (v) {
                if (v == 'view') parking();
                if (v == 'clear') clearParking();
                if (v == 'hide') setState(() => hideParking = true);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'view',
                  child: Text('View or edit details'),
                ),
                PopupMenuItem(value: 'clear', child: Text("I've collected it")),
                PopupMenuItem(value: 'hide', child: Text('Not now')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  final stops = <Place>[];
  int legIndex = 0;
  bool addingStop = false, preview = false, headingUp = true;
  Timer? recenter;
  var cadence = FixCadence();
  late final glide = AnimationController(vsync: this);
  late final playback = AnimationController(vsync: this);
  Journey? journey;
  TripRecord? trip;
  Position? startFix;
  double tripTotal = 0, routeDone = 0;
  LatLng? vehiclePoint;
  double travelled = 0, cameraZoom = 17;
  double fromMetres = 0,
      toMetres = 0,
      fromHeading = 0,
      toHeading = 0,
      fromZoom = 17,
      toZoom = 17;
  LatLng? glideStart, glideEnd;
  bool snapGlide = false;
  bool get simulating => preview && playback.isAnimating;
  LatLng? get markerPoint => navigating ? vehiclePoint : gps;

  void freeCamera() {
    if (!navigating) return;
    if (follow) setState(() => follow = false);
    recenter?.cancel();
    recenter = Timer(const Duration(seconds: 10), restoreCamera);
  }

  void restoreCamera() {
    recenter?.cancel();
    if (!mounted || !navigating) return;
    setState(() => follow = true);
    cameraFrame();
  }

  void cameraFrame() {
    if (!foreground || !follow || !navigating || vehiclePoint == null) return;
    map.moveAndRotate(vehiclePoint!, cameraZoom, headingUp ? -heading : 0);
  }

  void resetJourney(Drive route, Progress p) {
    glide.stop();
    cadence = FixCadence();
    journey = Journey(route);
    legIndex = 0;
    travelled = journey!.project(p);
    vehiclePoint = walking && latestPosition != null
        ? pointOf(latestPosition!)
        : p.snapped;
    heading = p.heading;
    cameraZoom = followZoom(speed, p.toTurn);
  }

  void animateFix(Progress match, LatLng point, double bearing, Position fix) {
    glide.stop();
    glide.duration = cadence.next(fix.timestamp);
    final drift = metresBetween(vehiclePoint!, point);
    if (holdMarker(
      kmh: speedKmh(fix),
      drift: drift,
      accuracy: fix.accuracy,
      offRoute: match.offRoute,
    )) {
      return;
    }
    fromMetres = travelled;
    toMetres = match.offRoute ? travelled : journey!.project(match);
    glideStart = vehiclePoint;
    glideEnd = point;
    fromHeading = heading;
    final turn = ((bearing - heading + 180) % 360 - 180).abs();
    toHeading = turn < 2
        ? heading
        : blendAngle(heading, bearing, turn < 12 ? .65 : 1);
    fromZoom = cameraZoom;
    toZoom = followZoom(speed, match.offRoute ? 500 : match.toTurn);
    snapGlide =
        !walking &&
        !match.offRoute &&
        metresBetween(journey!.at(travelled).point, vehiclePoint!) < 10;
    if (ecoView || (fromMetres - toMetres).abs() > 150 || drift > 150) {
      glide.value = 1;
    } else {
      glide.forward(from: 0);
    }
  }

  void glideFrame() {
    if (!mounted || !navigating || preview || glideEnd == null) return;
    final t = glide.value;
    travelled = fromMetres + (toMetres - fromMetres) * t;
    vehiclePoint = snapGlide
        ? journey!.at(travelled).point
        : interpolate(glideStart!, glideEnd!, t);
    heading = blendAngle(fromHeading, toHeading, t);
    cameraZoom = fromZoom + (toZoom - fromZoom) * t;
    cameraFrame();
  }

  void startPreview() {
    if (starting || navigating || drive.steps.isEmpty) return;
    final road = Journey(drive);
    if (road.length <= 0) return;
    haltTracking();
    playback.duration = Duration(
      seconds: (road.length / 30).round().clamp(24, 150),
    );
    setState(() {
      held = true;
      preview = true;
      navigating = true;
      follow = true;
      journey = road;
      heading = road.at(0).bearing;
      legIndex = 0;
    });
    playback.forward(from: 0);
  }

  void previewFrame() {
    if (!mounted || !preview) return;
    final f = playback.value;
    final road = journey!;
    final p = road.simulate(f);
    setState(() {
      travelled = f * road.length;
      vehiclePoint = p.snapped;
      progress = p;
      final ahead = road.at(travelled + 12).point;
      heading = blendAngle(
        heading,
        travelled + 12 >= road.length
            ? p.heading
            : Journey.distance.bearing(p.snapped, ahead),
        .24,
      );
      final targetZoom = followZoom(45, p.toTurn);
      cameraZoom = f == 0
          ? targetZoom
          : cameraZoom + (targetZoom - cameraZoom) * .09;
      legIndex = 0;
      double done = 0;
      for (final leg in drive.legs.take(stops.length)) {
        done += leg.metres;
        if (done <= drive.metres * f) legIndex++;
      }
    });
    cameraFrame();
  }

  Widget previewControls() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          IconButton(
            tooltip: simulating
                ? 'Pause preview'
                : playback.value >= 1
                ? 'Replay preview'
                : 'Play preview',
            color: night ? Colors.white : ink,
            icon: Icon(
              simulating
                  ? Icons.pause_rounded
                  : playback.value >= 1
                  ? Icons.replay
                  : Icons.play_arrow_rounded,
            ),
            onPressed: () {
              if (simulating) {
                playback.stop();
              } else {
                playback.forward(
                  from: playback.value >= 1 ? 0 : playback.value,
                );
              }
              setState(() {});
            },
          ),
          Expanded(
            child: Text(
              'Preview · ${distanceLabel(progress!.left)} left',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: night ? Colors.white : ink,
              ),
            ),
          ),
          FilledButton(onPressed: stop, child: const Text('Exit')),
        ],
      ),
      Slider(
        value: playback.value,
        onChangeStart: (_) => playback.stop(),
        onChanged: (v) => playback.value = v,
      ),
    ],
  );

  Future<void> editStops(int index, {bool remove = false}) async {
    final category = mode;
    setState(() {
      if (remove) {
        stops.removeAt(index);
      } else {
        final item = stops.removeAt(index);
        stops.insert(index - 1, item);
      }
    });
    await plan(preference: category);
  }

  void insertStop(Place place) {
    addingStop = false;
    if ([
      start!,
      ...stops,
      end!,
    ].any((p) => metresBetween(p.point, place.point) < 30)) {
      setState(() => picking = null);
      notice('Choose a stop at least 30 m from other stops.');
      fit();
      return;
    }
    stops.add(place);
    plan(preference: mode);
  }

  Widget stopList() => Column(
    children: [
      for (int i = 0; i < stops.length; i++)
        Row(
          children: [
            CircleAvatar(
              radius: 12,
              backgroundColor: ink,
              foregroundColor: Colors.white,
              child: Text('${i + 1}', style: const TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                stops[i].name == 'Dropped pin'
                    ? stops[i].detail
                    : stops[i].name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (i > 0)
              IconButton(
                tooltip: 'Move stop ${i + 1} up',
                onPressed: starting ? null : () => editStops(i),
                icon: const Icon(Icons.arrow_upward),
              ),
            IconButton(
              tooltip: 'Remove stop ${i + 1}',
              onPressed: starting ? null : () => editStops(i, remove: true),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
    ],
  );

  final map = MapController();
  late final api = TripApi(
    widget.client ?? http.Client(),
    googleHeaders: widget.googleHeaders,
  );
  late final provider = NetworkTileProvider(
    headers: {'User-Agent': TripApi.agent},
  );
  final updates = AppUpdates();
  PlaceCatalog? catalog;
  Future<bool?> details(BuildContext ctx, Place p, String action) =>
      showPlaceDetails(
        ctx,
        p,
        centre,
        saved: saved.any((s) => s.point == p.point),
        store: storeBookmark,
        action: action,
      );
  Future<void> openPin(Place p) async {
    final go = await details(context, p, 'Directions');
    if (mounted && go == true && !navigating) select(p, false);
  }

  bool avoidNarrow = false;
  Appearance appearance = Appearance.auto;
  bool night = nightAt(clock.now());
  Timer? nightTimer, speedTimeout, releaseTimer;
  int? speed;

  void refreshNight() {
    final dark = switch (appearance) {
      Appearance.auto =>
        mutedAids.contains(Aid.night)
            ? nightAt(clock.now())
            : solarNight(clock.now(), gps) ||
                  (navigating && helper.ambient.dark),
      Appearance.light => false,
      Appearance.dark => true,
      Appearance.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark,
    };
    if (dark != night) setState(() => night = dark);
    widget.onDark(dark);
  }

  @override
  void didChangePlatformBrightness() {
    if (appearance == Appearance.system) refreshNight();
  }

  void readSpeed(Position? fix) {
    speedTimeout?.cancel();
    speed = speedKmh(fix);
    if (speed == null || fix == null) return;
    speedTimeout = Timer(
      const Duration(seconds: 5) - clock.now().difference(fix.timestamp),
      () {
        if (mounted && navigating) setState(() => speed = null);
      },
    );
  }

  bool trafficLayer = true;
  List<Signal> get lights => comparison == null || api.google
      ? const []
      : routeSignals.forPath(drive.path);
  final storage = SharedPreferencesAsync();
  final refreshTiles = StreamController<void>.broadcast();
  DateTime? lastTileError;
  final saved = <Place>[];
  Place? start, end;
  LatLng? gps;
  DateTime? lastFix;
  bool explored = false;
  String? locationHint;
  bool get freshOrigin =>
      gps != null &&
      lastFix != null &&
      clock.now().difference(lastFix!).abs() < const Duration(minutes: 2);

  // Keep the search screen open until a destination is chosen. A late GPS
  // response must never displace a manually picked origin or move a dragged map.
  Future<void> centerOnLaunch({bool prompt = true}) async {
    if (!mounted || !foreground || locating || start != null) return;
    final point = await position(automatic: true, prompt: prompt);
    if (!mounted || point == null || start != null || navigating) return;
    setState(() {
      gps = point;
      locationHint = null;
    });
    if (!foreground ||
        picking != null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (end != null && freshOrigin) {
      select(Place('My location', point), true);
    } else if (!explored && end == null) {
      move(point, 16);
    }
  }

  TravelMode travel = TravelMode.car;
  Vehicle carMileage = const Vehicle();
  Vehicle bikeMileage = const Vehicle(kmpl: 35, idle: 0.2);
  bool get walking => travel == TravelMode.walk;
  bool get isBike => travel == TravelMode.motorcycle;
  Vehicle get vehicle => profile?.engine ?? (isBike ? bikeMileage : carMileage);
  bool restoring = true;
  List<Drive> routes = [];
  int generation = 0;
  Preference mode = Preference.smart;
  Comparison? comparison;
  g.GoogleMapController? googleMap;
  LatLng googleCentre = const LatLng(6.9175, 79.863);
  LatLng get centre => api.google ? googleCentre : map.camera.center;
  void move(LatLng p, double zoom) {
    if (api.google) {
      googleCentre = p;
      googleMap?.moveCamera(g.CameraUpdate.newLatLngZoom(googlePoint(p), zoom));
    } else {
      map.move(p, zoom);
    }
  }

  bool? picking;
  bool loading = false, locating = false, navigating = false, follow = true;
  String? error;
  StreamSubscription<Position>? stream;
  Progress? progress;
  final roadHits = ValueNotifier<LayerHitResult<Object>?>(null);
  RoadLine? chosenRoad;
  RoadLine get activeRoad => chosenRoad ?? comparison!.winners[mode]!;
  Drive get drive => activeRoad.drive;
  String get routeName => walking ? 'Walk' : chosenRoad?.name ?? mode.label;

  void pickRoad(RoadLine line, {Preference? category, bool fitMap = false}) {
    if (starting || navigating || comparison?.lines.contains(line) != true) {
      return;
    }
    if (line != activeRoad) {
      previous = activeRoad;
      HapticFeedback.selectionClick();
    }
    setState(() {
      chosenRoad = walking && category == null || line.categories.isEmpty
          ? line
          : null;
      mode = walking
          ? category ?? Preference.quick
          : category ??
                (line.categories.contains(Preference.smart)
                    ? Preference.smart
                    : line.categories.firstOrNull ?? Preference.smart);
      held = false;
      motion.reset();
    });
    track();
    if (fitMap) {
      WidgetsBinding.instance.endOfFrame.then((_) {
        if (mounted) fit();
      });
    }
  }

  bool get bookmarked => saved.any((p) => p.point == end?.point);

  @override
  void initState() {
    super.initState();
    glide.addListener(glideFrame);
    playback.addListener(previewFrame);
    WidgetsBinding.instance.addObserver(this);
    nightTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => refreshNight(),
    );
    loadSettings();
    updates.initialize(storage);
    if (widget.tiles) {
      catalog = PlaceCatalog(api.client)..start();
    }
    releaseTimer = Timer.periodic(const Duration(hours: 1), (_) {
      if (foreground && !navigating) updates.check(automatic: true);
    });
  }

  Future<void> loadSettings() async {
    try {
      await book.read();
      final data = await storage.getString('prefs');
      if (!mounted || data == null) return;
      final Json j = jsonDecode(data);
      double value(String key, double fallback) =>
          (j[key] as num?)?.toDouble() ?? fallback;
      final price = value('price', 300);
      final vehicle = Vehicle(
        kmpl: value('kmpl', value('city', 10)),
        idle: value('idle', 0.8),
        price: price,
      );
      final places = [for (final p in j['saved']) Place.fromJson(p)];
      setState(() {
        if (j['mute'] is List) {
          mutedAids = Aid.values
              .where((a) => j['mute'].contains(a.name))
              .toSet();
        }
        restorePlaces(j);
        profileId = j['profile'];
        profiles = [for (final row in j['garage'] ?? []) Profile.read(row)];
        speedAlerts = j['speedAlerts'] != false;
        liveAlternatives = j['liveAlternatives'] != false;
        saveHistory = j['saveHistory'] != false;
        suggestions = saveHistory && j['suggestions'] == true;
        carMileage = vehicle;
        bikeMileage = Vehicle(
          kmpl: value('bikeKmpl', value('bikeCity', 35)),
          idle: value('bikeIdle', 0.2),
          price: price,
        );
        if (!api.google && j['mode'] == 'walk') {
          travel = TravelMode.walk;
        } else if (j['mode'] == TravelMode.motorcycle.name) {
          travel = TravelMode.motorcycle;
        }
        avoidNarrow = !api.google && j['avoidNarrow'] == true;
        autoStart = j['autoStart'] == true;
        voice = j['voice'] != false;
        saved.addAll(places);
        appearance =
            Appearance.values.where((a) => a.name == j['theme']).firstOrNull ??
            Appearance.auto;
      });
      refreshNight();
    } catch (_) {
      if (mounted) {
        notice(
          'Could not restore preferences. Check your vehicle and mileage.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => restoring = false);
        WidgetsBinding.instance.addPostFrameCallback((_) => onLaunch());
      }
    }
  }

  Future<void> save({bool reportFailure = false}) async {
    try {
      await storage.setString(
        'prefs',
        jsonEncode({
          'kmpl': carMileage.kmpl,
          'idle': carMileage.idle,
          'bikeKmpl': bikeMileage.kmpl,
          'bikeIdle': bikeMileage.idle,
          'mode': travel.name,
          'avoidNarrow': avoidNarrow,
          'autoStart': autoStart,
          'voice': voice,
          'theme': appearance.name,
          'price': carMileage.price,
          'profile': profileId,
          'garage': profiles.map((p) => p.toJson()).toList(),
          'saveHistory': saveHistory,
          'suggestions': suggestions,
          'mute': [for (final a in mutedAids) a.name],
          'shortcuts': {
            for (final e in shortcuts.entries) e.key: e.value.toJson(),
          },
          'recent': [for (final p in recent) p.toJson()],
          'speedAlerts': speedAlerts,
          'liveAlternatives': liveAlternatives,
          'saved': saved.map((p) => p.toJson()).toList(),
        }),
      );
    } catch (_) {
      if (reportFailure) rethrow;
      if (mounted) notice('Could not save changes to this device.');
    }
  }

  void notice(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void dispose() {
    pauseAssist();
    WidgetsBinding.instance.removeObserver(this);
    haltTracking();
    GuidanceDevice.awake(false);
    GuidanceDevice.silence();
    recenter?.cancel();
    glide.dispose();
    playback.dispose();
    nightTimer?.cancel();
    releaseTimer?.cancel();
    areaTimer?.cancel();
    searchArea.dispose();
    catalog?.dispose();
    updates.dispose();
    roadHits.dispose();
    refreshTiles.close();
    api.client.close();
    map.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused &&
        !navigating &&
        !locating &&
        !restoring &&
        !cardOpen &&
        book.parking != null &&
        ModalRoute.of(context)?.isCurrent == true) {
      returnPrompt = true;
    }
    foreground = state == AppLifecycleState.resumed;
    if (foreground && returnPrompt) {
      returnPrompt = false;
      if (!navigating) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !navigating) setState(() => hideParking = false);
        });
      }
    }
    if (foreground) {
      refreshNight();
      if (!navigating) updates.check(automatic: true);
    }
    if (preview) {
      if (!foreground) playback.stop();
      if (foreground) cameraFrame();
      setState(() {});
      return;
    }
    if (!foreground) {
      pauseAssist();
      glide.stop();
      cadence = FixCadence();
      haltTracking();
      rerouteEpoch++;
      rerouting = false;
      if (navigating) {
        GuidanceDevice.awake(false);
        GuidanceDevice.silence();
        setState(() => progress = null);
      }
    } else {
      if (navigating) {
        runAssist();
        GuidanceDevice.awake(true);
        cues = VoiceCues();
        deviation = Deviation();
      }
      if (retryLocation && !navigating && picking == null && start == null) {
        centerOnLaunch(prompt: false);
      }
      track();
    }
  }

  void resetRoutes() {
    clearLiveRoutes();
    haltTracking();
    if (watchPickup) {
      WidgetsBinding.instance.addPostFrameCallback((_) => syncPickup());
    }
    held = false;
    generation++;
    previous = null;
    routes = [];
    comparison = null;
    chosenRoad = null;
    mode = Preference.smart;
    loading = false;
    error = null;
    picking = null;
  }

  Future<(LatLng, double)> readBookmark() async {
    if (locating) {
      throw const TripError('GPS is starting. Try again in a moment.');
    }
    setState(() => locating = true);
    try {
      await locationAccess();
      final fix = await acquireFix(false, maxAge: const Duration(seconds: 15));
      return (pointOf(fix), fix.accuracy);
    } catch (e) {
      throw TripError(gpsMessage(e));
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  Future<void> storeBookmark(Place place) async {
    if (!mounted) return;
    setState(() => saved.insert(0, place));
    try {
      await save(reportFailure: true);
    } catch (_) {
      if (mounted) setState(() => saved.remove(place));
      throw const TripError('Could not save this location. Try again.');
    }
  }

  Future<void> choose(
    bool origin, {
    String? query,
    bool bookmarks = false,
    Nearby? category,
    bool via = false,
  }) async {
    final result = await Navigator.push<Object>(
      context,
      MaterialPageRoute(
        builder: (_) => Finder(
          api: api,
          centre: centre,
          saved: saved,
          origin: origin,
          savedOnly: bookmarks,
          catalog: catalog,
          details: (ctx, p) => details(
            ctx,
            p,
            origin
                ? 'Set as start'
                : via
                ? 'Add stop'
                : 'Directions',
          ),
          readCurrent: bookmarks ? readBookmark : null,
          storeCurrent: bookmarks ? storeBookmark : null,
          query: query,
          recent: origin ? const [] : recent,
          category: category,
          tiles: widget.tiles,
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result == Pick.gps) {
      await locate(asStart: true);
    } else if (result == Pick.pin) {
      addingStop = via;
      setState(() => picking = origin);
    } else if (result is Place) {
      if (via) {
        insertStop(result);
      } else {
        select(result, origin);
      }
    }
  }

  void select(Place p, bool origin) {
    setState(() {
      resetRoutes();
      if (origin) {
        start = p;
      } else {
        end = p;
        if (saveHistory && p.name != 'Parked vehicle') {
          recent.removeWhere((r) => r.point == p.point);
          recent.insert(0, p);
          if (recent.length > 5) recent.removeLast();
          save();
        }
        if (start == null && freshOrigin) start = Place('My location', gps!);
      }
    });
    if (!origin && start == null && lastFix != null && !locating) {
      centerOnLaunch();
    }
    if (start != null && end != null) {
      plan();
    } else {
      final id = generation;
      WidgetsBinding.instance.endOfFrame.then((_) {
        if (mounted && id == generation && picking == null) {
          move(p.point, 15);
        }
      });
    }
  }

  void fit() {
    if (start == null || end == null || navigating || picking != null) return;
    if (stops.isEmpty && start!.point == end!.point) {
      move(end!.point, 16);
      return;
    }
    final points = [
      if (comparison != null)
        for (final line in comparison!.lines) ...line.drive.path,
      start!.point,
      for (final stop in stops) stop.point,
      end!.point,
    ];
    if (api.google) {
      googleMap?.moveCamera(googleFit(points));
      return;
    }
    map.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(points),
        padding: EdgeInsets.fromLTRB(
          32,
          (MediaQuery.paddingOf(context).top + (level == 2 ? 156 : 207)).clamp(
            0,
            map.camera.nonRotatedSize.height * .68,
          ),
          level == 2 ? 40 : 86,
          53,
        ),
        maxZoom: 16,
      ),
    );
  }

  Future<void> plan({Preference preference = Preference.smart}) async {
    setState(() {
      resetRoutes();
      loading = true;
    });
    final id = generation;
    try {
      // Keep both selected pins visible during a slow or unsuccessful request.
      WidgetsBinding.instance.endOfFrame.then((_) {
        if (mounted && id == generation && loading) fit();
      });
      final data = await api.routes(
        start!,
        end!,
        mode: travel,
        avoidNarrow: avoidNarrow,
        stops: List.of(stops),
      );
      if (!mounted || id != generation) return;
      setState(() {
        routes = data;
        comparison = Comparison(data, vehicle);
        mode = walking && preference != Preference.short
            ? Preference.quick
            : preference;
        loading = false;
      });
      track();
      // The new route panel resizes the map. Wait for flutter_map to finish
      // publishing its previous viewport before requesting the fitted tiles.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && id == generation && !navigating) fit();
    } catch (e) {
      if (!mounted || id != generation) return;
      setState(() {
        loading = false;
        error = e is TripError
            ? e.message
            : isBike
            ? 'Bike routing unavailable. Check your connection and retry.'
            : 'Routing unavailable. Check your connection.';
      });
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && id == generation) fit();
    }
  }

  bool nativeGps = false;
  bool retryLocation = false;

  Future<bool> locationEnabled() async {
    try {
      final enabled = await const MethodChannel('lk.maga.maga/location')
          .invokeMethod<bool>('enabled');
      if (enabled != null) return enabled;
    } on MissingPluginException {
      // Other platforms use the plugin's own service check.
    }
    return Geolocator.isLocationServiceEnabled();
  }

  Future<void> locationAccess({bool prompt = true}) async {
    if (!await locationEnabled()) {
      throw const TripError('Turn on location services or choose a pin.');
    }
    var access = await Geolocator.checkPermission();
    if (prompt && access == LocationPermission.denied) {
      access = await Geolocator.requestPermission();
    }
    if (access == LocationPermission.deniedForever) {
      throw const TripError(
        'Allow location in Android app settings or choose a pin.',
      );
    }
    if (access == LocationPermission.denied) {
      throw const TripError(
        'Allow location while using the app or choose a pin.',
      );
    }
  }

  Future<Position> acquireFix(
    bool navigation, {
    Duration maxAge = const Duration(minutes: 2),
  }) async {
    // Try the other provider once if the first fix is stale, noisy or missing.
    final preferred = nativeGps;
    for (final native in [preferred, !preferred]) {
      // The Android permission dialog can return just before resumed.
      if (!mounted ||
          (!foreground &&
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.inactive)) {
        throw const TripError('Tap My location to retry.');
      }
      try {
        final p = await Geolocator.getCurrentPosition(
          locationSettings: AndroidSettings(
            forceLocationManager: native,
            accuracy: LocationAccuracy.high,
            intervalDuration: const Duration(seconds: 1),
            maxUpdateAge: Duration.zero,
            timeLimit: Duration(seconds: native ? 16 : 10),
          ),
        );
        final age = clock.now().difference(p.timestamp);
        if (!p.latitude.isFinite ||
            !p.longitude.isFinite ||
            p.latitude.abs() > 90 ||
            p.longitude.abs() > 180 ||
            age > maxAge ||
            age < const Duration(seconds: -1)) {
          throw const TripError(
            'Waiting for current GPS. Tap My location to retry.',
          );
        }
        if (!p.accuracy.isFinite ||
            p.accuracy <= 0 ||
            p.accuracy > 100 ||
            (navigation && !MotionFilter().accept(p, clock.now()))) {
          throw const TripError(
            'Enable precise location and retry in an open area.',
          );
        }
        nativeGps = native;
        return p;
      } on PermissionDeniedException {
        rethrow;
      } catch (_) {
        if (native != preferred) rethrow;
        if (!await locationEnabled()) {
          throw const LocationServiceDisabledException();
        }
      }
    }
    throw const TripError('Tap My location to retry.');
  }

  String gpsMessage(Object e) {
    if (e is TripError) return e.message;
    if (e is LocationServiceDisabledException) {
      return 'Turn on location services or choose a pin.';
    }
    if (e is PermissionDeniedException) {
      return 'Allow location in Android app settings or choose a pin.';
    }
    if (e is TimeoutException) {
      return 'GPS timed out. Try My location in an open area.';
    }
    return 'Check precise location access and tap My location to retry.';
  }

  Future<LatLng?> position({bool automatic = false, bool prompt = true}) async {
    if (locating) return null;
    setState(() => locating = true);
    try {
      await locationAccess(prompt: prompt);
      final p = await acquireFix(starting);
      latestPosition = p;
      gpsAvailable = true;
      if (starting) startFix = p;
      if (automatic) lastFix = p.timestamp;
      retryLocation = false;
      return LatLng(p.latitude, p.longitude);
    } catch (e) {
      final message = gpsMessage(e);
      retryLocation = true;
      if (mounted && automatic) {
        setState(() => locationHint = message);
      } else if (mounted) {
        notice(message);
      }
      return null;
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  Future<void> locate({bool asStart = false}) async {
    final id = generation;
    final point = await position();
    if (!mounted || point == null || id != generation || picking != null) {
      return;
    }
    lastFix = clock.now();
    setState(() {
      gps = point;
      locationHint = null;
    });
    if (asStart || start == null) {
      select(Place('My location', point), true);
    } else {
      move(point, 16);
    }
  }

  final motion = MotionFilter();
  Deviation deviation = Deviation();
  VoiceCues cues = VoiceCues();
  bool autoStart = false, voice = true, foreground = true, held = false;
  bool starting = false, rerouting = false;
  int trackingEpoch = 0, rerouteEpoch = 0;
  double heading = 0;
  bool get watchAuto =>
      !walking &&
      autoStart &&
      !held &&
      !starting &&
      !locating &&
      !navigating &&
      comparison != null &&
      (api.google || drive.steps.isNotEmpty) &&
      picking == null;

  void haltTracking() {
    pickup.pause();
    trip?.breakTracking();
    readSpeed(null);
    limit = null;
    trackingEpoch++;
    stream?.cancel();
    stream = null;
    motion.reset();
  }

  void track({bool reconnect = false}) {
    if (!mounted ||
        preview ||
        !foreground ||
        stream != null ||
        (!navigating && !watchAuto && !watchPickup)) {
      return;
    }
    final epoch = ++trackingEpoch;
    final source =
        widget.fixes ??
        Geolocator.getPositionStream(
          locationSettings: AndroidSettings(
            forceLocationManager: nativeGps,
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 1),
          ),
        );
    var retryUsed = reconnect;
    void lost([Object? error]) {
      if (!mounted || epoch != trackingEpoch) return;
      setState(haltTracking); // Clear the stale speed while reconnecting.
      if (!retryUsed && foreground && error is! PermissionDeniedException) {
        nativeGps = !nativeGps;
        final retryEpoch = trackingEpoch;
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted && retryEpoch == trackingEpoch) track(reconnect: true);
        });
        return;
      }
      if (navigating) stop();
      notice(gpsMessage(error ?? TimeoutException('GPS')));
    }

    stream = source.listen(
      (p) {
        if (!mounted || epoch != trackingEpoch || !foreground) return;
        if (!navigating &&
            !watchPickup &&
            (ModalRoute.of(context)?.isCurrent != true || !watchAuto)) {
          motion.reset();
          return;
        }
        if (!motion.accept(p, clock.now())) {
          pickup.pause();
          return;
        }
        latestPosition = p;
        if (watchPickup && pickup.observe(p, parked!)) {
          pendingPickup = book.parking;
        }
        // Do not cover navigation with a dialog while moving.
        if (pendingPickup != null &&
            pendingPickup == book.parking &&
            speedKmh(p) == 0 &&
            ModalRoute.of(context)?.isCurrent == true &&
            !cardOpen) {
          pendingPickup = null;
          checkPickup();
        }
        retryUsed = false;
        if (navigating) {
          onMotion(p);
        } else if (watchAuto &&
            motion.ready &&
            ModalRoute.of(context)?.isCurrent == true) {
          begin(fix: p);
        }
      },
      onError: lost,
      onDone: lost,
      cancelOnError: true,
    );
  }

  Future<void> begin({Position? fix}) async {
    if (starting || navigating || routes.isEmpty || !foreground) return;
    final id = generation;
    final selection = mode;
    final selected = drive;
    bool valid() =>
        mounted &&
        id == generation &&
        mode == selection &&
        picking == null &&
        foreground &&
        comparison != null &&
        drive == selected &&
        ModalRoute.of(context)?.isCurrent == true;
    setState(() => starting = true);
    try {
      final p = fix == null ? await position() : pointOf(fix);
      if (!mounted || !valid() || p == null) return;
      final match = selected.steps.isEmpty
          ? null
          : selected.matchLeg(p, 0, walking: walking);
      if (match?.offRoute == true) {
        if (fix != null) {
          held = true;
          haltTracking();
          notice(
            'Away from the selected route. Set your current location as start.',
          );
          return;
        }
        final again = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Away from this route'),
            content: const Text(
              'Calculate new options from your current position?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Replan'),
              ),
            ],
          ),
        );
        if (valid() && again == true) {
          gps = p;
          start = Place('My location', p);
          plan(preference: selection);
        }
        return;
      }
      held = true;
      if (api.google) {
        haltTracking();
        if (!await acceptNavigationTerms() || !mounted || !valid()) return;
        final message = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => SdkGuidance(
              route: selected,
              category: selection,
              travel: travel,
              end: end!,
              voice: voice,
            ),
          ),
        );
        if (mounted && message != null) notice(message);
        return;
      }
      if (match == null || (!collecting && match.arrived && stops.isEmpty)) {
        notice('Already at the end of this route.');
        haltTracking();
        return;
      }
      deviation = Deviation();
      cues = VoiceCues();
      setState(() {
        final initial = fix ?? startFix;
        nearOffered = false;
        trip = TripRecord(clock.now());
        tripStops = List.of(stops);
        if (initial != null) trip!.record(initial);
        tripTotal = match.left;
        routeDone = 0;
        readSpeed(initial);
        gps = walking ? p : match.snapped;
        progress = match;
        navigating = true;
        follow = true;
        resetJourney(selected, match);
      });
      _splitStages.clear();
      clearLiveRoutes();
      if (liveAlternatives && legIndex == 0) {
        livePool = List.of(routes);
        liveOrigin = start;
        liveRefresh.start(clock.now(), p);
      }
      helper = DriveAssist();
      signalAhead = null;
      ecoView = false;
      baselineCost = walking
          ? null
          : comparison!.winners[Preference.quick]!.drive.fuel(vehicle) *
                vehicle.price;
      runAssist();
      GuidanceDevice.awake(true);
      announce(match);
      roadSpeed(match);
      cameraFrame();
      track();
    } catch (_) {
      if (mounted) {
        notice('Could not start navigation. Check GPS and navigation access.');
      }
    } finally {
      if (mounted) {
        setState(() => starting = false);
        if (!navigating && !watchAuto && !watchPickup) haltTracking();
      }
    }
  }

  void announce(Progress p) {
    if (!voice) return;
    final message = cues.update(p);
    if (message != null) {
      final intermediate = p.next.type == 'arrive' && legIndex < stops.length;
      GuidanceDevice.say(
        intermediate
            ? message.replaceFirst(
                p.next.instruction,
                'reach stop ${legIndex + 1}, ${stops[legIndex].name}',
              )
            : message,
      );
    }
  }

  void onMotion(Position fix) {
    lastGood = clock.now();
    if (helper.low) {
      helper.low = false;
      helper.add(
        const Tip(Aid.gps, 'GPS restored', 'Position updated', success: true),
      );
    }
    if (!walking) helper.movement(fix.timestamp, speedKmh(fix));
    final actual = pointOf(fix);
    var match = drive.matchLeg(actual, legIndex, walking: walking);
    final reachedStop =
        legIndex < stops.length &&
        drive.legs[legIndex].locate(actual, walking: walking).arrived;
    if (reachedStop) {
      final reached = stops[legIndex++];
      clearLiveRoutes(resetCadence: false);
      rerouteEpoch++;
      rerouting = false;
      cues = VoiceCues();
      deviation = Deviation();
      match = drive.matchLeg(actual, legIndex, walking: walking);
      final msg = 'Stop $legIndex · ${reached.name}';
      notice(msg);
      if (voice) GuidanceDevice.say(msg);
    }
    final point = walking || match.offRoute ? actual : match.snapped;
    setState(() {
      trip?.record(fix);
      // Route progress follows the remaining path. The summary measures
      // movement independently, even when the driver takes a detour.
      if (!match.offRoute && speedKmh(fix) != 0) {
        routeDone = (tripTotal - match.left).clamp(0.0, tripTotal);
      }
      readSpeed(fix);
      gps = point;
      lastFix = fix.timestamp;
      progress = match;
      final bearing =
          fix.heading.isFinite &&
              fix.heading >= 0 &&
              fix.heading < 360 &&
              fix.speed > 1.5 &&
              fix.headingAccuracy >= 0 &&
              fix.headingAccuracy <= 45
          ? fix.heading
          : match.heading;
      animateFix(match, point, bearing, fix);
    });
    present();
    if (legIndex == stops.length && collecting) {
      final gap = metresBetween(actual, parked!);
      if (gap < 20 &&
          fix.accuracy <= 20 &&
          !nearOffered &&
          ModalRoute.of(context)?.isCurrent == true) {
        nearOffered = true;
        showPark();
      }
      if (gap < 35 || match.arrived) return;
    } else if (legIndex == stops.length && match.arrived) {
      stop();
      final message = destinationGap > 75
          ? 'End of route. Check the destination pin.'
          : 'You have arrived.';
      notice(message);
      if (voice) GuidanceDevice.say(message);
      return;
    }
    if (!match.offRoute && rerouting && !addingDetour) {
      rerouteEpoch++;
      setState(() => rerouting = false);
    }
    if (!rerouting && deviation.shouldReplan(match.offRoute, fix.timestamp)) {
      replan(actual);
    }
    if (!reachedStop) announce(match);
    roadSpeed(match);
    updateLiveRoutes(fix, match);
  }

  final liveAdvisor = LiveRouteAdvisor();
  final liveRefresh = LiveRouteRefresh();
  List<Drive> livePool = [];
  Place? liveOrigin;
  LiveRouteOffer? liveOffer;
  DateTime? liveDismissUntil;
  int liveEpoch = 0;
  bool liveBusy = false;

  bool get maySuggestLiveRoute =>
      mounted &&
      liveAlternatives &&
      !api.google &&
      foreground &&
      navigating &&
      !preview &&
      !collecting &&
      !rerouting &&
      !helper.low &&
      progress != null &&
      !progress!.offRoute &&
      !progress!.arrived;

  LiveRouteOffer? get visibleLiveOffer =>
      maySuggestLiveRoute ? liveOffer : null;

  void clearLiveRoutes({bool resetCadence = true}) {
    liveEpoch++;
    liveBusy = false;
    livePool = [];
    liveOrigin = null;
    liveOffer = null;
    liveDismissUntil = null;
    if (resetCadence) liveRefresh.reset();
  }

  LiveRouteOffer? compareLiveRoute(
    Drive candidate,
    Position fix,
    Progress match,
  ) {
    return liveAdvisor.compare(
      current: drive,
      progress: match,
      alternative: candidate,
      fix: pointOf(fix),
      pendingStops: stops.length - legIndex,
      speedKmh: speed ?? 0,
      walking: walking,
    );
  }

  void updateLiveOffer(Position fix, Progress match) {
    final dismissed =
        liveDismissUntil != null && clock.now().isBefore(liveDismissUntil!);
    final next = dismissed
        ? null
        : LiveRouteOffer.best([
            for (final candidate in livePool)
              ?compareLiveRoute(candidate, fix, match),
          ]);
    if (liveOffer != null || next != null) setState(() => liveOffer = next);
  }

  void updateLiveRoutes(Position fix, Progress match) {
    if (!maySuggestLiveRoute || fix.accuracy > 30 || match.left < 350) {
      if (liveOffer != null || livePool.isNotEmpty || liveBusy) {
        setState(() => clearLiveRoutes(resetCadence: false));
      }
      return;
    }
    updateLiveOffer(fix, match);
    final actual = pointOf(fix);
    if (!liveBusy && liveRefresh.take(clock.now(), actual)) {
      refreshLiveRoutes(actual);
    }
  }

  Future<void> refreshLiveRoutes(LatLng point) async {
    if (!maySuggestLiveRoute || liveBusy) return;
    final epoch = ++liveEpoch,
        id = generation,
        original = drive,
        leg = legIndex,
        destination = end!,
        profile = travel,
        narrow = avoidNarrow;
    final origin = Place('My location', point);
    final pending = stops.skip(leg).toList();
    liveBusy = true;
    bool valid() =>
        maySuggestLiveRoute &&
        epoch == liveEpoch &&
        id == generation &&
        leg == legIndex &&
        identical(original, drive) &&
        identical(end, destination) &&
        travel == profile &&
        avoidNarrow == narrow;
    try {
      final candidates = await api.routes(
        origin,
        destination,
        stops: pending,
        mode: profile,
        avoidNarrow: narrow,
        explore: false,
      );
      // A possibly late network response must never change a trip, and only
      // gets compared against the *latest* usable GPS fix on that same trip.
      final fix = latestPosition;
      if (!valid() ||
          fix == null ||
          fix.accuracy > 30 ||
          clock.now().difference(fix.timestamp) > const Duration(seconds: 8)) {
        return;
      }
      livePool = candidates;
      liveOrigin = origin;
      updateLiveOffer(fix, progress!);
    } catch (_) {
      // A failed suggestion check is silent. Active guidance is untouched.
    } finally {
      if (epoch == liveEpoch) liveBusy = false;
    }
  }

  void dismissLiveRoute() {
    setState(() {
      liveOffer = null;
      liveDismissUntil = clock.now().add(const Duration(minutes: 3));
    });
  }

  void useLiveRoute(LiveRouteOffer offer) {
    if (!maySuggestLiveRoute || !identical(offer, liveOffer)) return;
    final fix = latestPosition, origin = liveOrigin;
    if (fix == null ||
        origin == null ||
        fix.accuracy > 30 ||
        clock.now().difference(fix.timestamp) > const Duration(seconds: 8)) {
      return;
    }
    // Revalidate the branch at tap time. If the turn was passed or GPS moved
    // away from the candidate while the label was visible, retain guidance.
    final fresh = compareLiveRoute(offer.drive, fix, progress!);
    if (fresh == null) {
      setState(() => liveOffer = null);
      notice('Alternative no longer ahead. Keeping your route.');
      return;
    }
    final pending = stops.skip(legIndex).toList();
    final replacement = fresh.drive, match = fresh.match;
    final next = Comparison([replacement], vehicle);
    GuidanceDevice.silence();
    setState(() {
      clearLiveRoutes(resetCadence: false);
      start = origin;
      stops
        ..clear()
        ..addAll(pending);
      routes = [replacement];
      comparison = next;
      chosenRoad = null;
      previous = null;
      resetJourney(replacement, match);
      routeDone = trip!.metres;
      tripTotal = routeDone + match.left;
      progress = match;
      gps = walking ? pointOf(fix) : match.snapped;
      cues = VoiceCues();
      deviation = Deviation();
      baselineCost = null;
      _splitStages.clear();
      helper.queue.removeWhere((t) => t.kind == Aid.split);
      helper.shown.remove(Aid.split);
      if (tip?.kind == Aid.split) tip = null;
    });
    HapticFeedback.selectionClick();
    notice('Route selected · ${fresh.summary}');
    cameraFrame();
    announce(match);
  }

  Future<void> replan(LatLng point, {Place? extra}) async {
    clearLiveRoutes(resetCadence: false);
    final epoch = ++rerouteEpoch;
    final id = generation;
    bool valid() =>
        mounted &&
        foreground &&
        navigating &&
        id == generation &&
        epoch == rerouteEpoch;
    final before = progress;
    addingDetour = extra != null;
    setState(() => rerouting = true);
    GuidanceDevice.silence();
    if (voice) GuidanceDevice.say('Rerouting.');
    try {
      final origin = Place('My location', point);
      final pendingStops = [?extra, ...stops.skip(legIndex)];
      final candidates = await api.routes(
        origin,
        end!,
        stops: pendingStops,
        explore: false,
        mode: travel,
        avoidNarrow: avoidNarrow,
      );
      if (!valid()) return;
      final next = Comparison(candidates, vehicle);
      final replacement = next.winners[mode]!.drive;
      final match = replacement.matchLeg(gps!, 0, walking: walking);
      if (match.offRoute) {
        throw const TripError('No route close to your position.');
      }
      setState(() {
        start = origin;
        if (extra != null) {
          tripStops.insert(tripStops.length - (stops.length - legIndex), extra);
        }
        stops
          ..clear()
          ..addAll(pendingStops);
        resetJourney(replacement, match);
        routeDone = trip!.metres;
        tripTotal = routeDone + match.left;
        routes = candidates;
        comparison = next;
        chosenRoad = null;
        progress = match;
        if (!walking) gps = match.snapped;
        cues = VoiceCues();
        deviation = Deviation();
      });
      if (before != null) {
        final minutes = ((match.seconds - before.seconds) / 60).round();
        final gap = match.left - before.left;
        final change =
            '${minutes >= 0 ? "+" : ""}$minutes min · ${gap >= 0 ? "+" : "−"}${distanceLabel(gap.abs())}';
        helper.add(Tip(Aid.reroute, 'Route updated', change, success: true));
        present();
      }
      _splitStages.clear();
      helper.shown.remove(Aid.split);
      baselineCost = null;
      cameraFrame();
      announce(match);
    } catch (_) {
      if (valid()) {
        notice(
          extra == null
              ? 'Rerouting unavailable. Retrying when GPS and network allow.'
              : 'Could not add this stop. Keeping the current route.',
        );
      }
    } finally {
      if (valid()) setState(() => rerouting = false);
    }
  }

  void stop() {
    pauseAssist();
    _splitStages.clear();
    signalAhead = null;
    ecoView = false;
    moreNav = false;
    limit = null;
    speedGuard = SpeedAlerts();
    show3d = false;
    final completed = trip;
    trip = null;
    final finished = clock.now();
    glide.stop();
    playback.stop();
    recenter?.cancel();
    map.rotate(0);
    preview = false;
    legIndex = 0;
    vehiclePoint = null;
    journey = null;
    rerouteEpoch++;
    haltTracking();
    GuidanceDevice.awake(false);
    GuidanceDevice.silence();
    setState(() {
      held = true;
      navigating = false;
      rerouting = false;
      progress = null;
    });
    if (completed != null) {
      // If arrival happens while browsing stops, close only our own pages.
      final plannerRoute = ModalRoute.of(context);
      if (plannerRoute != null && !plannerRoute.isCurrent) {
        Navigator.of(context).popUntil((route) => route == plannerRoute);
      }
      final destination = end!;
      final last = completed.lastPoint;
      if (last != null && completed.trace.last != last) {
        completed.trace.add(last);
      }
      final entry = TripLog.capture(
        completed,
        finished,
        destination,
        tripStops,
        isBike,
        walking ? 'Walk' : profile?.name ?? (isBike ? 'Bike' : 'Car'),
        vehicle,
        walking: walking,
      );
      if (saveHistory) {
        book.trips.insert(0, entry);
        book.write().catchError((Object _) {
          if (mounted) notice('Could not save this trip.');
        });
      }
      final used = profile;
      if (used != null) {
        profiles[profiles.indexOf(used)] = used.update(
          used.engine,
          (used.left - (entry.data['fuel'] as double)).clamp(0.0, used.tank),
        );
        save();
      }
      final fix = completed.lastPosition;
      final stale =
          fix == null ||
          finished.difference(fix.timestamp).abs().inSeconds > 15;
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => TripSummary(
          completed,
          finished,
          destination.name,
          animate: !mutedAids.contains(Aid.arrival),
          cost: walking ? null : entry.data['cost'],
          fuel: walking ? null : entry.data['fuel'],
          savings:
              last != null &&
                  metresBetween(last, destination.point) < 60 &&
                  baselineCost != null
              ? baselineCost! - drive.fuel(vehicle) * vehicle.price
              : null,
          replace: book.parking != null,
          parkingHint: stale
              ? 'A new GPS fix is needed.'
              : 'GPS ±${fix.accuracy.round()} m${fix.accuracy > 15 ? " · Low accuracy" : ""} · ${stamp(finished)}',
          park: walking
              ? null
              : () {
                  Navigator.pop(ctx);
                  offerParking(fix, destination, finished);
                },
        ),
      );
    }
    WidgetsBinding.instance.endOfFrame.then((_) {
      if (mounted && !navigating) {
        fit();
        syncPickup();
      }
    });
  }

  Future<void> navigationSettings() async {
    motion.reset();
    bool auto = autoStart, sound = voice, narrow = avoidNarrow;
    bool alternativeRoutes = liveAlternatives;
    var alerts = speedAlerts, historyOn = saveHistory, suggest = suggestions;
    var themeChoice = appearance;
    final options = await showModalBottomSheet<(bool, bool, bool, Appearance)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final colors = Theme.of(ctx).colorScheme;
          Widget card(List<Widget> children) => Material(
            color: colors.surface,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, row) in children.indexed) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 64,
                      color: colors.outlineVariant.withValues(alpha: .45),
                    ),
                  row,
                ],
              ],
            ),
          );
          Widget heading(String label) => Padding(
            padding: const EdgeInsets.fromLTRB(6, 18, 0, 8),
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: colors.primary,
              ),
            ),
          );
          Widget symbol(IconData icon, Color tint) => CircleAvatar(
            radius: 18,
            backgroundColor: tint.withValues(alpha: .12),
            child: Icon(
              icon,
              color: night ? Color.lerp(tint, Colors.white, .45) : tint,
              size: 20,
            ),
          );
          Widget setting(
            String label,
            String detail,
            IconData icon,
            Color tint,
            bool value,
            ValueChanged<bool> change,
          ) => SwitchListTile.adaptive(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 3,
            ),
            secondary: symbol(icon, tint),
            title: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
            ),
            subtitle: Text(
              detail,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
            value: value,
            onChanged: (v) => update(() => change(v)),
          );
          Widget themeButton(Appearance a) {
            final selected = a == themeChoice;
            final icon = switch (a) {
              Appearance.light => Icons.light_mode_outlined,
              Appearance.dark => Icons.dark_mode_outlined,
              Appearance.auto => Icons.brightness_auto_outlined,
              Appearance.system => Icons.phone_android_rounded,
            };
            return Expanded(
              child: Semantics(
                selected: selected,
                button: true,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  decoration: BoxDecoration(
                    color: selected ? colors.primaryContainer : colors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: selected ? colors.primary : colors.outlineVariant,
                      width: selected ? 1.6 : 1,
                    ),
                  ),
                  child: TextButton(
                    onPressed: () => update(() => themeChoice = a),
                    style: TextButton.styleFrom(
                      foregroundColor: selected
                          ? colors.onPrimaryContainer
                          : colors.onSurface,
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 4,
                      ),
                    ),
                    child: Column(
                      children: [
                        Icon(icon, size: 22),
                        const SizedBox(height: 4),
                        Text(
                          a.label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontWeight: selected
                                ? FontWeight.bold
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }

          return FractionallySizedBox(
            heightFactor: .94,
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 10, 6),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text('Navigation settings', style: title),
                        ),
                        IconButton.filledTonal(
                          tooltip: 'Close',
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          heading('On the road'),
                          card([
                            setting(
                              'Auto-start',
                              'Above 10 km/h for 5 seconds with a route selected and the app open.',
                              Icons.play_arrow_rounded,
                              blue,
                              auto,
                              (v) => auto = v,
                            ),
                            setting(
                              'Voice guidance',
                              'Hear upcoming turns.',
                              Icons.volume_up_rounded,
                              green,
                              sound,
                              (v) => sound = v,
                            ),
                            if (!api.google)
                              setting(
                                'Avoid narrow roads',
                                'Prefer wider roads where width data is available.',
                                Icons.alt_route_rounded,
                                blue,
                                narrow,
                                (v) => narrow = v,
                              ),
                            if (!api.google)
                              setting(
                                'Live alternative routes',
                                'Check nearby faster or shorter routes during guidance. Uses the same routing service; never switches automatically.',
                                Icons.alt_route_rounded,
                                green,
                                alternativeRoutes,
                                (v) => alternativeRoutes = v,
                              ),
                            setting(
                              'Speed warnings',
                              'Use mapped limits when available. Follow road signs.',
                              Icons.speed_rounded,
                              const Color(0xffbb6500),
                              alerts,
                              (v) => alerts = v,
                            ),
                          ]),
                          heading('Map appearance'),
                          Row(
                            children: [
                              themeButton(Appearance.light),
                              const SizedBox(width: 8),
                              themeButton(Appearance.dark),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              themeButton(Appearance.system),
                              const SizedBox(width: 8),
                              themeButton(Appearance.auto),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
                            child: Text(
                              switch (themeChoice) {
                                Appearance.auto => 'Follows daylight and ambient light when available.',
                                Appearance.system =>
                                  'Matches your phone’s theme.',
                                Appearance.light => 'Always use the light map.',
                                Appearance.dark => 'Always use the dark map.',
                              },
                              style: TextStyle(
                                fontSize: 13,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          heading('Trips and alerts'),
                          card([
                            setting(
                              'Save trip history',
                              'Store trips on this device. Manage them in Trip history.',
                              Icons.history_rounded,
                              blue,
                              historyOn,
                              (v) => historyOn = v,
                            ),
                            if (historyOn)
                              setting(
                                'Destination suggestions',
                                'Suggest frequent trips around the same time from this device’s history.',
                                Icons.auto_awesome_outlined,
                                green,
                                suggest,
                                (v) => suggest = v,
                              ),
                            ListTile(
                              leading: symbol(Icons.auto_awesome, green),
                              title: const Text('Smart Drive Assist'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: assistSettings,
                            ),
                            ListTile(
                              leading: symbol(Icons.system_update, blue),
                              title: const Text('App updates'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: showUpdates,
                            ),
                            if (api.google)
                              ListTile(
                                title: const Text('Licences'),
                                onTap: () => showLicensePage(
                                  context: ctx,
                                  applicationName: 'Maga Maps',
                                ),
                              ),
                          ]),
                          const Padding(
                            padding: EdgeInsets.fromLTRB(6, 14, 6, 0),
                            child: Text(
                              'The screen stays awake during guidance. Pan or zoom, then tap Re-center to follow your vehicle.',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 52),
                        ),
                        onPressed: () => Navigator.pop(ctx, (
                          auto,
                          sound,
                          narrow,
                          themeChoice,
                        )),
                        icon: const Icon(Icons.check_rounded),
                        label: const Text('Save navigation settings'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || options == null) return;
    bool enable = options.$1;
    if (enable && !autoStart) {
      try {
        if (widget.fixes == null) await locationAccess();
        if (api.google && !await acceptNavigationTerms()) enable = false;
      } catch (e) {
        enable = false;
        if (mounted) {
          notice(
            e is TripError
                ? e.message
                : 'Cannot enable auto-start. Check permissions.',
          );
        }
      }
    }
    if (!mounted) return;
    final recalculate =
        avoidNarrow != options.$3 &&
        start != null &&
        end != null &&
        picking == null;
    setState(() {
      avoidNarrow = options.$3;
      autoStart = enable;
      voice = options.$2;
      speedAlerts = alerts;
      liveAlternatives = alternativeRoutes;
      if (!liveAlternatives) clearLiveRoutes(resetCadence: false);
      saveHistory = historyOn;
      suggestions = historyOn && suggest;
      appearance = options.$4;
      held = false;
    });
    refreshNight();
    haltTracking();
    save();
    if (recalculate) {
      await plan(preference: mode);
    } else {
      track();
    }
  }

  Future<void> settings() async {
    motion.reset();
    final v = await showModalBottomSheet<Vehicle>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => VehicleForm(vehicle, bike: isBike),
    );
    if (!mounted || v == null) return;
    setState(() {
      if (profile != null) {
        profiles[profiles.indexOf(profile!)] = profile!.update(v);
      } else if (isBike) {
        bikeMileage = v;
        carMileage = carMileage.withPrice(v.price);
      } else {
        carMileage = v;
        bikeMileage = bikeMileage.withPrice(v.price);
      }
      if (routes.isNotEmpty) {
        final chosen = chosenRoad?.drive;
        comparison = Comparison(routes, vehicle);
        chosenRoad = null;
        if (chosen != null) {
          final line = comparison!.lines
              .where((l) => l.drive == chosen)
              .firstOrNull;
          if (line != null) {
            if (line.categories.isEmpty) {
              chosenRoad = line;
            } else {
              mode = line.categories.first;
            }
          }
        }
      }
    });
    fit();
    save();
  }

  void bookmark() {
    setState(() {
      if (bookmarked) {
        saved.removeWhere((p) => p.point == end!.point);
      } else {
        saved.insert(0, end!);
      }
    });
    save();
    notice(bookmarked ? 'Place saved' : 'Place removed');
  }

  void clear() {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    level = 1;
    setState(() {
      resetRoutes();
      stops.clear();
      end = null;
      start = null;
    });
  }

  void back() {
    if (navigating) {
      stop();
    } else if (picking != null) {
      addingStop = false;
      setState(() => picking = null);
      fit();
    } else {
      clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (restoring) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final hasTrip = start != null || end != null;
    final height = MediaQuery.sizeOf(context).height;
    return PopScope(
      canPop: !hasTrip && picking == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) back();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: night ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Listener(
                        onPointerMove: (_) {
                          explored = true;
                          if (navigating) freeCamera();
                        },
                        child: layeredMap(),
                      ),
                    ),
                    SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                        child: picking != null
                            ? const SizedBox.shrink()
                            : navigating
                            ? instruction()
                            : hasTrip
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  tripHeader(),
                                  if (routes.isNotEmpty && level != 2) ...[
                                    const SizedBox(height: 6),
                                    floating(modePicker(), radius: 16),
                                  ],
                                ],
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  searchBar(),
                                  const SizedBox(height: 8),
                                  quickPlaces(),
                                  if (catalog != null && !api.google)
                                    ValueListenableBuilder<bool>(
                                      valueListenable: searchArea,
                                      builder: (_, moved, _) => moved
                                          ? FilledButton.tonalIcon(
                                              icon: const Icon(Icons.search),
                                              onPressed: () {
                                                searchArea.value = false;
                                                exploreArea();
                                              },
                                              label: const Text(
                                                'Search this area',
                                              ),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                ],
                              ),
                      ),
                    ),
                    if (!hasTrip &&
                        picking == null &&
                        !hideParking &&
                        parked != null &&
                        !api.google)
                      Positioned(
                        bottom: 25,
                        left: 12,
                        right: 12,
                        child: parkedCard(),
                      ),
                    if (navigating || routes.isEmpty || level != 2)
                      Positioned(
                        bottom:
                            !hasTrip &&
                                picking == null &&
                                !hideParking &&
                                parked != null &&
                                !api.google
                            ? 130
                            : 26,
                        right: 14,
                        child: controls(),
                      ),
                    if (navigating && !preview && !walking)
                      Positioned(
                        bottom: 30,
                        left: 14,
                        child: SpeedBadge(speed, limit, speedAlerts),
                      ),
                    if (!api.google && !show3d)
                      Positioned(
                        left: 6,
                        bottom: 4,
                        child: Material(
                          color: Colors.white.withValues(alpha: .93),
                          borderRadius: BorderRadius.circular(5),
                          child: InkWell(
                            onTap: () => launchUrl(
                              Uri.parse(
                                'https://www.openstreetmap.org/copyright',
                              ),
                            ),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              child: Text(
                                '© OpenStreetMap contributors',
                                style: TextStyle(fontSize: 11, color: ink),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (picking != null)
                      Center(
                        child: IgnorePointer(
                          child: Transform.translate(
                            offset: Offset(0, -22),
                            child: Icon(
                              Icons.location_pin,
                              color: blue,
                              size: 48,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (navigating && !preview)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: smartAlert(),
                ),
              AnimatedSize(
                onEnd: () {
                  if (mounted &&
                      routes.isNotEmpty &&
                      !navigating &&
                      !explored) {
                    fit();
                  }
                },
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(26),
                    ),
                    color: night ? ink : Colors.white,
                    boxShadow: const [
                      BoxShadow(color: Color(0x23132543), blurRadius: 20),
                    ],
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: SafeArea(
                      top: false,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              height *
                              (routes.isEmpty
                                  ? 0.45
                                  : !navigating && level == 2
                                  ? .58
                                  : height < 640
                                  ? .48
                                  : .44),
                        ),
                        child: SingleChildScrollView(
                          key: ValueKey((
                            travel,
                            loading,
                            routes.length,
                            error,
                            picking,
                            navigating,
                          )),
                          padding: const EdgeInsets.fromLTRB(16, 9, 16, 10),
                          child: picking != null
                              ? pinPanel()
                              : navigating
                              ? (preview
                                    ? previewControls()
                                    : navigationPanel())
                              : routes.isNotEmpty
                              ? compare()
                              : planning(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget mapView() {
    if (api.google) {
      if (!widget.tiles) return const ColoredBox(color: pale);
      g.Marker marker(String id, LatLng p, double hue) => g.Marker(
        markerId: g.MarkerId(id),
        position: googlePoint(p),
        icon: g.BitmapDescriptor.defaultMarkerWithHue(hue),
      );
      return LayoutBuilder(
        builder: (context, size) => g.GoogleMap(
          colorScheme: night ? g.MapColorScheme.dark : g.MapColorScheme.light,
          trafficEnabled: trafficLayer,
          initialCameraPosition: g.CameraPosition(
            target: googlePoint(googleCentre),
            zoom: 13.3,
          ),
          onMapCreated: (controller) {
            googleMap = controller;
            if (start != null && end != null) {
              fit();
            } else if (start != null || end != null) {
              move((end ?? start)!.point, 15);
            } else if (gps != null && !explored) {
              move(gps!, 16);
            }
          },
          onCameraMove: (camera) => googleCentre = LatLng(
            camera.target.latitude,
            camera.target.longitude,
          ),
          onLongPress: (p) {
            if (!navigating && picking == null) {
              select(Place.pin(LatLng(p.latitude, p.longitude)), false);
            }
          },
          padding: EdgeInsets.only(
            top: picking != null
                ? 0
                : (MediaQuery.paddingOf(context).top + 110).clamp(
                    0,
                    size.maxHeight * .43,
                  ),
            right: picking != null ? 0 : 44,
          ),
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
          mapToolbarEnabled: false,
          zoomControlsEnabled: false,
          myLocationButtonEnabled: false,
          polylines:
              comparison?.polylines(
                mode,
                chosen: chosenRoad,
                onSelect: pickRoad,
              ) ??
              {},
          markers: {
            if (start != null && !navigating)
              marker('start', start!.point, g.BitmapDescriptor.hueAzure),
            if (end != null)
              marker('end', end!.point, g.BitmapDescriptor.hueRed),
          },
          circles: {
            if (gps != null)
              g.Circle(
                circleId: const g.CircleId('gps'),
                center: googlePoint(gps!),
                radius: 12,
                fillColor: blue,
                strokeColor: Colors.white,
                strokeWidth: 3,
              ),
          },
        ),
      );
    }
    final next = progress?.next;
    final offer = visibleLiveOffer;
    final split = navigating && travelled > 0 ? journey?.at(travelled) : null;
    final display = navigating
        ? [activeRoad]
        : comparison?.ordered(mode, chosenRoad) ?? <RoadLine>[];
    return FlutterMap(
      mapController: map,
      options: MapOptions(
        initialCenter: const LatLng(6.9175, 79.863),
        initialZoom: 13.3,
        minZoom: 3,
        maxZoom: 19,
        backgroundColor: night
            ? const Color(0xff162031)
            : const Color(0xffe6eee9),
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onTap: (_, _) {
          final hit = roadHits.value?.hitValues.firstOrNull;
          if (hit is RoadLine && !navigating && picking == null) pickRoad(hit);
        },
        onLongPress: (_, p) {
          if (!navigating && picking == null) select(Place.pin(p), false);
        },
        onPositionChanged: (_, gesture) {
          if (gesture) explored = true;
          if (gesture &&
              !navigating &&
              start == null &&
              end == null &&
              catalog != null) {
            areaTimer?.cancel();
            areaTimer = Timer(const Duration(milliseconds: 400), () {
              if (mounted && start == null && end == null) {
                searchArea.value = true;
              }
            });
          }
          if (gesture && navigating) freeCamera();
        },
      ),
      children: [
        if (widget.tiles)
          TileLayer(
            tileDisplay: const TileDisplay.instantaneous(),
            tileBuilder: streetTile,
            urlTemplate: TripApi.tiles,
            maxNativeZoom: 19,
            userAgentPackageName: 'lk.maga.maga',
            tileProvider: provider,
            panBuffer: 0,
            reset: refreshTiles.stream,
            errorTileCallback: (_, error, _) {
              if (!mounted || error is http.RequestAbortedException) return;
              final now = DateTime.now();
              if (lastTileError != null &&
                  now.difference(lastTileError!).inSeconds < 45) {
                return;
              }
              lastTileError = now;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: const Text('Some map tiles could not load.'),
                    action: SnackBarAction(
                      label: 'Retry',
                      onPressed: () {
                        if (mounted) refreshTiles.add(null);
                      },
                    ),
                  ),
                );
              });
            },
          ),
        if (catalog != null &&
            !navigating &&
            !preview &&
            picking == null &&
            end == null)
          DiscoverLayer(catalog!, openPin),
        if (split != null)
          PolylineLayer(
            polylines: [
              Polyline(
                points: [...journey!.points.take(split.edge), split.point],
                color: const Color(0xff87939e),
                strokeWidth: 7,
                borderColor: Colors.white,
                borderStrokeWidth: 1,
              ),
            ],
          ),
        if (offer != null)
          PolylineLayer(
            polylines: [
              Polyline(
                points: offer.path,
                color: night
                    ? const Color(0xff53c9ae)
                    : const Color(0xff138c7b),
                strokeWidth: 6,
                borderStrokeWidth: 1,
                borderColor: Colors.white,
              ),
            ],
          ),
        if (display.isNotEmpty && !(preview && playback.value >= 1))
          TweenAnimationBuilder<double>(
            key: ObjectKey(drive),
            tween: Tween(begin: 0, end: 1),
            duration: Duration(milliseconds: ecoView || preview ? 0 : 380),
            curve: Curves.easeOutCubic,
            builder: (_, fraction, _) => PolylineLayer<Object>(
              hitNotifier: navigating ? null : roadHits,
              minimumHitbox: 13,
              polylines: [
                for (final r in display)
                  Polyline<Object>(
                    hitValue: r,
                    points: split != null
                        ? [split.point, ...journey!.points.skip(split.edge)]
                        : fraction == 1
                        ? r.drive.path
                        : r.drive.path
                              .take(
                                math.max(
                                  2,
                                  (fraction * r.drive.path.length).ceil(),
                                ),
                              )
                              .toList(),
                    strokeWidth: r.selected(mode, chosenRoad) ? 8 : 4,
                    color: r.selected(mode, chosenRoad)
                        ? (night
                              ? const Color(0xff5b9bff)
                              : const Color(0xff3478f6))
                        : (night
                              ? const Color(0xaa7189ad)
                              : const Color(0x995d789f)),
                    borderStrokeWidth: r.selected(mode, chosenRoad) ? 1.5 : 0,
                    borderColor: Colors.white,
                  ),
              ],
            ),
          ),
        MarkerLayer(
          markers: [
            if (offer != null)
              Marker(
                point: offer.labelPoint,
                rotate: true,
                width: 124,
                height: 46,
                child: RouteOfferBadge(offer, () => useLiveRoute(offer)),
              ),
            if (picking == null && !ecoView)
              for (final signal in lights.where(
                (s) => !navigating || s.point == signalAhead,
              ))
                Marker(
                  point: signal.point,
                  width: 25,
                  height: 25,
                  child: Tooltip(
                    message:
                        'Mapped light near route · ${distanceLabel(signal.along)} from start',
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: navigating ? Colors.amber : Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: const [
                          BoxShadow(color: Colors.black26, blurRadius: 4),
                        ],
                      ),
                      child: const Icon(
                        Icons.traffic_rounded,
                        color: ink,
                        size: 20,
                      ),
                    ),
                  ),
                ),
            if (!navigating && picking == null && nextSplit != null)
              Marker(
                point: nextSplit!.point,
                width: 27,
                height: 27,
                child: IgnorePointer(
                  child: Tooltip(
                    message: 'Route split',
                    child: CircleAvatar(
                      backgroundColor: Colors.white,
                      child: Icon(
                        Icons.alt_route_rounded,
                        size: 20,
                        color: blue,
                      ),
                    ),
                  ),
                ),
              ),
            if (start != null && !navigating)
              Marker(
                point: start!.point,
                child: const Center(
                  child: CircleAvatar(
                    radius: 11,
                    backgroundColor: Colors.white,
                    child: Icon(Icons.trip_origin, size: 23, color: blue),
                  ),
                ),
              ),
            if (end != null)
              Marker(
                point: end!.point,
                rotate: true,
                width: 46,
                height: 46,
                alignment: Alignment.topCenter,
                child: const Icon(
                  Icons.location_on_rounded,
                  color: Color(0xffed433b),
                  size: 46,
                  shadows: [Shadow(color: Colors.black26, blurRadius: 7)],
                ),
              ),
            for (int i = 0; i < stops.length; i++)
              Marker(
                point: stops[i].point,
                width: 30,
                height: 30,
                rotate: true,
                child: CircleAvatar(
                  backgroundColor: i < legIndex ? Colors.grey : ink,
                  foregroundColor: Colors.white,
                  child: Text('${i + 1}'),
                ),
              ),
            if (navigating &&
                next != null &&
                next.path.isNotEmpty &&
                !progress!.offRoute &&
                !progress!.arrived &&
                next.type != 'arrive' &&
                next.type != 'depart')
              Marker(
                point: next.path.first,
                rotate: true,
                alignment: Alignment.topCenter,
                width: 52,
                height: 66,
                child: IgnorePointer(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Material(
                        key: const ValueKey('next-turn-marker'),
                        color: ink,
                        shape: const CircleBorder(
                          side: BorderSide(color: Colors.white, width: 2),
                        ),
                        elevation: 4,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            turnIcon(next),
                            size: 24,
                            color: Colors.white,
                            semanticLabel: next.instruction,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3, width: 3),
                      Container(width: 3, height: 23, color: ink),
                    ],
                  ),
                ),
              ),
            if (!navigating && markerPoint != null)
              Marker(
                point: markerPoint!,
                width: 42,
                height: 42,
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(markerPoint),
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 950),
                  builder: (_, v, child) => DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: blue.withValues(alpha: (1 - v) * .65),
                        width: 1 + 6 * (1 - v),
                      ),
                    ),
                    child: child,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: blue.withValues(alpha: .18),
                    ),
                    child: Center(
                      child: Container(
                        width: 21,
                        height: 21,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: blue,
                          border: Border.all(color: Colors.white, width: 3),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (navigating && vehiclePoint != null)
          ListenableBuilder(
            listenable: glide,
            builder: (context, _) => MarkerLayer(
              markers: [
                Marker(
                  point: vehiclePoint!,
                  width: 72,
                  height: 72,
                  rotate: true,
                  child: TravelMarker(
                    travel,
                    key: const ValueKey('vehicle-heading'),
                    bearing: heading + MapCamera.of(context).rotation,
                  ),
                ),
              ],
            ),
          ),
        if (!navigating &&
            picking == null &&
            comparison != null &&
            display.length > 1)
          BubbleLayer(
            bubblePoints,
            comparison!.lines,
            activeRoad,
            pickRoad,
            top: MediaQuery.paddingOf(context).top + (level == 2 ? 110 : 160),
          ),
      ],
    );
  }

  Widget floating(Widget child, {double radius = 22}) => Material(
    color: Theme.of(context).colorScheme.surface,
    elevation: 6,
    shadowColor: const Color(0x55203e62),
    borderRadius: BorderRadius.circular(radius),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  Widget controls() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (start != null && end != null && !navigating && picking == null) ...[
        floating(
          IconButton(
            tooltip: 'Show full route',
            icon: const Icon(Icons.fit_screen_rounded),
            onPressed: fit,
          ),
          radius: 16,
        ),
        const SizedBox(height: 10),
      ],
      if (navigating) ...[
        if (widget.tiles && !ecoView && !api.google) ...[
          floating(
            TextButton(
              onPressed: () {
                setState(() => show3d = !show3d);
                restoreCamera();
              },
              child: Text(show3d ? '2D' : '3D'),
            ),
            radius: 16,
          ),
          const SizedBox(height: 8),
        ],
        floating(
          IconButton(
            tooltip: headingUp ? 'North up' : 'Heading up',
            onPressed: () {
              setState(() => headingUp = !headingUp);
              restoreCamera();
            },
            icon: Icon(
              headingUp ? Icons.explore : Icons.north,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          radius: 16,
        ),
        const SizedBox(height: 8),
      ],
      if (navigating && !follow)
        floating(
          TextButton.icon(
            onPressed: restoreCamera,
            icon: const Icon(Icons.my_location),
            label: const Text('Re-center'),
          ),
        )
      else if (!navigating)
        floating(
          IconButton(
            tooltip: navigating ? 'Re-center' : 'My location',
            onPressed: locating
                ? null
                : () {
                    if (navigating) {
                      restoreCamera();
                    } else if (picking != null) {
                      position().then((p) {
                        if (mounted && p != null && picking != null) {
                          move(p, 16);
                        }
                      });
                    } else {
                      locate();
                    }
                  },
            icon: locating
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    Icons.my_location_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
          ),
          radius: 16,
        ),
    ],
  );

  Widget searchBar() => floating(
    Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => choose(false),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 16),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, color: blue),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Directions',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 17,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Voice search',
          onPressed: speak,
          icon: const Icon(Icons.mic_none_rounded),
        ),
        IconButton(
          tooltip: 'Pick destination on map',
          onPressed: () => setState(() => picking = false),
          icon: const Icon(Icons.pin_drop_outlined),
        ),
      ],
    ),
    radius: 30,
  );
  Widget endpoint(bool origin) {
    final place = origin ? start : end;
    return InkWell(
      onTap: () => choose(origin),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            Icon(
              origin ? Icons.trip_origin : Icons.location_on_rounded,
              size: 19,
              color: origin ? blue : Colors.red,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                place == null
                    ? (origin ? 'Choose starting point' : 'Choose destination')
                    : place.name == 'Dropped pin'
                    ? place.detail
                    : place.name,
                style: TextStyle(
                  color: place == null ? Theme.of(context).hintColor : null,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget tripHeader() => floating(
    Row(
      children: [
        IconButton(
          tooltip: 'Clear route',
          onPressed: clear,
          icon: const Icon(Icons.close),
        ),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              endpoint(true),
              const Divider(height: 1, indent: 28),
              endpoint(false),
            ],
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Swap stops',
              onPressed: () {
                setState(() {
                  resetRoutes();
                  final reverse = stops.reversed.toList();
                  stops
                    ..clear()
                    ..addAll(reverse);
                  final oldStart = start;
                  start = end;
                  end = oldStart;
                });
                if (start != null && end != null) plan();
              },
              icon: const Icon(Icons.swap_vert_rounded),
            ),
            if (end != null)
              IconButton(
                tooltip: 'Save destination',
                onPressed: bookmark,
                icon: Icon(
                  bookmarked ? Icons.bookmark : Icons.bookmark_border,
                  color: blue,
                ),
              ),
          ],
        ),
      ],
    ),
  );

  void switchVehicle(TravelMode next) {
    if (starting || next == travel || navigating || picking != null) return;
    final preference = walking ? Preference.smart : mode;
    setState(() {
      travel = next;
      resetRoutes();
    });
    save();
    if (start != null && end != null) plan(preference: preference);
  }

  Widget vehicleBar() => Row(
    children: [
      Expanded(child: modePicker()),
      if (!walking) fuelButton(),
      IconButton(
        tooltip: 'Navigation settings',
        onPressed: navigationSettings,
        icon: const Icon(Icons.tune),
      ),
    ],
  );
  Widget fuelButton() => IconButton(
    tooltip: 'Fuel settings',
    onPressed: settings,
    style: IconButton.styleFrom(backgroundColor: const Color(0xffe0f7ee)),
    icon: const Icon(Icons.local_gas_station_rounded, color: green, size: 21),
  );

  Widget planning() {
    if (start == null && end == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (locationHint != null)
            Text(locationHint!, style: const TextStyle(fontSize: 12)),
          suggestionCard(),
          UpdateNotice(updates, showUpdates),
          homeDock(),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        vehicleBar(),
        const SizedBox(height: 10),
        if (loading)
          Text(
            walking
                ? 'Finding walking routes…'
                : isBike
                ? 'Finding bike routes…'
                : 'Finding car routes…',
            style: title,
          )
        else if (isBike)
          const Text(
            'Bike · Avoid expressways and toll roads',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        if (!loading) const SizedBox(height: 6),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: LoadingRoad(),
          ),
        if (!loading && stops.isNotEmpty) stopList(),
        if (error != null) ...[
          Text(error!, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: 10),
          FilledButton(onPressed: plan, child: const Text('Try again')),
          TextButton.icon(
            onPressed: () {
              final point = end!.point;
              setState(() => picking = false);
              move(point, 17);
            },
            icon: const Icon(Icons.pin_drop_outlined),
            label: const Text('Adjust destination pin'),
          ),
        ],
        if (!loading && error == null) ...[
          if (end == null)
            FilledButton(
              onPressed: () => choose(false),
              child: const Text('Choose destination'),
            )
          else ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: locating ? null : () => locate(asStart: true),
              icon: const Icon(Icons.my_location),
              label: Text(locating ? 'Locating…' : 'From my location'),
            ),
            TextButton(
              onPressed: () => choose(true),
              child: const Text('Choose another start'),
            ),
          ],
        ],
      ],
    );
  }

  Widget pinPanel() => Row(
    children: [
      IconButton(
        onPressed: back,
        tooltip: 'Cancel',
        icon: const Icon(Icons.close),
      ),
      Expanded(
        child: FilledButton(
          onPressed: () => addingStop
              ? insertStop(Place.pin(centre))
              : select(Place.pin(centre), picking!),
          child: Text(
            addingStop
                ? 'Add stop'
                : picking!
                ? 'Set starting point'
                : 'Set destination',
          ),
        ),
      ),
    ],
  );

  double get destinationGap => metresBetween(end!.point, drive.path.last);

  Future<void> inspectLights() async {
    final selected = drive;
    final points = lights;
    final point = await showModalBottomSheet<LatLng>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
          children: [
            Text('$routeName · Traffic lights', style: title),
            const SizedBox(height: 8),
            const Text(
              'Mapped lights within 15 m of this route. Nearby stop lines are grouped. A light may belong to another road, and some junctions may be missing. No live light status or congestion data.',
            ),
            const SizedBox(height: 8),
            const Text(
              '© OpenStreetMap contributors · Dec 2026',
              style: TextStyle(fontSize: 12),
            ),
            if (points.isEmpty)
              const ListTile(title: Text('No lights mapped near this route.')),
            for (int i = 0; i < points.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.traffic_rounded),
                title: Text('Light ${i + 1}'),
                subtitle: Text('${distanceLabel(points[i].along)} from start'),
                trailing: const Icon(Icons.zoom_in_rounded),
                onTap: () => Navigator.pop(ctx, points[i].point),
              ),
          ],
        ),
      ),
    );
    if (mounted &&
        !navigating &&
        comparison != null &&
        drive == selected &&
        point != null) {
      move(point, 17);
    }
  }

  Widget routeConditions() {
    final baseline = drive.staticSeconds;
    final extra = baseline == null
        ? null
        : ((drive.seconds - baseline).clamp(0, double.infinity) / 60).round();
    final count = lights.length;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: api.google
            ? () => setState(() => trafficLayer = !trafficLayer)
            : inspectLights,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(
                api.google ? Icons.layers_outlined : Icons.traffic_rounded,

                size: 21,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  api.google
                      ? 'Traffic layer ${trafficLayer ? "on" : "off"}${extra == null ? "" : " · +$extra min estimated"}'
                      : '${count == 0 ? "No mapped lights" : "$count mapped light${count == 1 ? "" : "s"}"} · No live traffic',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
              Icon(
                api.google
                    ? (trafficLayer ? Icons.visibility : Icons.visibility_off)
                    : Icons.chevron_right,

                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void changeLevel(int next) {
    setState(() => level = next.clamp(0, 2));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) fit();
    });
  }

  double swipeX = 0, swipeY = 0;
  Widget compare() {
    final result = comparison!, road = activeRoad;
    final lines = result.lines;
    final index = lines.indexOf(road);
    final large = level == 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => swipeX = 0,
          onHorizontalDragUpdate: (e) => swipeX += e.delta.dx,
          onHorizontalDragEnd: (e) {
            if (lines.length > 1 && swipeX.abs() > 32) {
              pickRoad(lines[(index + (swipeX < 0 ? 1 : -1)) % lines.length]);
            }
          },
          onVerticalDragStart: (_) => swipeY = 0,
          onVerticalDragUpdate: (e) => swipeY += e.delta.dy,
          onVerticalDragEnd: (e) {
            if (swipeY.abs() > 12) changeLevel(level + (swipeY < 0 ? 1 : -1));
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  height: 4,
                  width: 40,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 230),
                      child: Column(
                        key: ObjectKey(road),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${durationLabel(drive.seconds)}  ·  ${distanceLabel(drive.metres)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 22,
                              ),
                            ),
                          ),
                          Text(
                            'ETA ${eta(drive.seconds)}  ·  ${index + 1} of ${lines.length}',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: locating || starting ? null : () => begin(),
                    icon: Icon(
                      walking
                          ? Icons.directions_walk
                          : Icons.navigation_rounded,
                      size: 18,
                    ),
                    label: Text(starting ? 'Starting…' : 'Start'),
                  ),
                  IconButton(
                    tooltip: large ? 'Hide details' : 'Route details',
                    onPressed: () => changeLevel(large ? 1 : level + 1),
                    icon: Icon(large ? Icons.expand_more : Icons.expand_less),
                  ),
                ],
              ),
              if (level > 0) ...[
                const SizedBox(height: 8),
                RouteOverview(
                  lines,
                  road,
                  vehicle,
                  walking,
                  previous,
                  pickRoad,
                ),
                if (nextSplit case final split?)
                  SplitPanel(split, vehicle, walking, pickRoad),
                if (!walking && road.categories.contains(Preference.short))
                  const Text(
                    'Shortest may use small or unpaved roads.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.deepOrangeAccent,
                    ),
                  ),
                if (!walking && autoStart && !held)
                  const Text(
                    'Auto-start on · Above 10 km/h for 5 seconds',
                    style: TextStyle(fontSize: 12),
                  ),
                if (!large &&
                    !walking &&
                    profile != null &&
                    profile!.left < drive.fuel(vehicle) &&
                    !mutedAids.contains(Aid.fuel))
                  TextButton.icon(
                    onPressed: () => alongRoad(Nearby.fuel),
                    icon: const Icon(Icons.local_gas_station),
                    label: Text(
                      '~${profile!.range.round()} km range · Find fuel',
                    ),
                  ),
              ],
            ],
          ),
        ),
        if (large) ...[
          const Divider(height: 20),
          if (!walking && profile == null && !mutedAids.contains(Aid.fuel))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.local_gas_station_outlined),
              title: const Text('Estimate fuel range'),
              subtitle: const Text('Set your vehicle and tank level'),
              trailing: const Icon(Icons.chevron_right),
              onTap: garage,
            ),
          if (!walking && profile != null && !mutedAids.contains(Aid.fuel))
            FuelCard(
              FuelPlan(profile!, drive.fuel(vehicle)),
              () => alongRoad(Nearby.fuel),
              garage,
            ),
          if (lines.length > 1) RoadPicker(lines, road, pickRoad),
          Wrap(
            spacing: 6,
            children: [
              for (final category
                  in walking
                      ? const [Preference.quick, Preference.short]
                      : Preference.values)
                ChoiceChip(
                  key: ValueKey(category),
                  selected: chosenRoad == null && mode == category,
                  label: Text(
                    category.label,
                    style: const TextStyle(fontSize: 11),
                  ),
                  onSelected: (_) =>
                      pickRoad(result.winners[category]!, category: category),
                ),
            ],
          ),
          if (stops.isNotEmpty) stopList(),
          Wrap(
            spacing: 6,
            children: [
              if (!api.google) ...[
                TextButton.icon(
                  onPressed: () => choose(false, via: true),
                  icon: const Icon(Icons.add_location_alt_outlined),
                  label: const Text('Add stop'),
                ),
                TextButton.icon(
                  onPressed: drive.steps.isEmpty ? null : startPreview,
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text('Preview'),
                ),
                TextButton.icon(
                  onPressed: () => alongRoad(),
                  icon: const Icon(Icons.place_outlined),
                  label: const Text('Along your route'),
                ),
                if (!walking)
                  TextButton.icon(
                    onPressed: () => showRoadReport(context, drive),
                    icon: const Icon(Icons.add_road_rounded),
                    label: const Text('Road conditions'),
                  ),
              ],
              if (drive.steps.isNotEmpty)
                TextButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => StepsPage(drive)),
                  ),
                  icon: const Icon(Icons.format_list_numbered),
                  label: const Text('Steps'),
                ),
              TextButton.icon(
                onPressed: share,
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share route'),
              ),
              TextButton.icon(
                onPressed: navigationSettings,
                icon: const Icon(Icons.tune),
                label: const Text('Road preferences'),
              ),
              if (!walking) fuelButton(),
            ],
          ),
          if (!walking) routeConditions(),
          if (!walking && avoidNarrow)
            const Text('Wider roads preferred · Check local road widths'),
          if (!walking)
            Text(
              '${drive.turns} turns · Fuel estimates use your vehicle settings.',
            ),
          if (!walking && !road.categories.contains(Preference.short))
            const Text('Shortest may use small or unpaved roads.'),
        ],
        if (isBike && api.google)
          const Text(
            'Motorcycle routes are in beta. Follow local restrictions.',
          ),
        for (final warning in drive.warnings)
          Text(warning, style: const TextStyle(fontSize: 12)),
        if (destinationGap > 75)
          Text(
            'Route ends ${distanceLabel(destinationGap)} from the pin. Check the entrance.',
          ),
        if (metresBetween(start!.point, drive.path.first) > 75)
          Text(
            'Route starts ${distanceLabel(metresBetween(start!.point, drive.path.first))} from the start pin.',
          ),
      ],
    );
  }

  Widget instruction() {
    final p = progress;
    final status =
        collecting &&
            !preview &&
            (p?.arrived == true ||
                (nearOffered &&
                    latestPosition != null &&
                    metresBetween(pointOf(latestPosition!), parked!) < 35))
        ? "Check the parking pin"
        : p == null
        ? 'Finding GPS…'
        : p.offRoute
        ? (rerouting ? 'Rerouting…' : 'Off route')
        : preview && playback.value >= 1
        ? 'Preview complete'
        : !preview && p.arrived && legIndex == stops.length
        ? (destinationGap > 75
              ? 'Route ends · ${distanceLabel(destinationGap)} from pin'
              : 'Destination reached')
        : 'In ${distanceLabel(p.toTurn)}';
    final approaching =
        p != null && !p.offRoute && !p.arrived && p.toTurn < 150;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 320),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: approaching
              ? const [Color(0xff006354), Color(0xff004445)]
              : night
              ? const [Color(0xff192f51), Color(0xff101e33)]
              : const [Color(0xff154473), Color(0xff122948)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            if (p != null && !p.offRoute && !p.arrived && p.next.circleEntry)
              SizedBox.square(
                dimension: 62,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size.square(62),
                      painter: CircleGuide(drive, p.next),
                    ),
                    Icon(turnIcon(p.next), size: 18, color: Colors.white),
                  ],
                ),
              )
            else
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 230),
                child: Container(
                  key: ValueKey((p?.next, p?.offRoute, p?.arrived)),
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    p == null || p.offRoute
                        ? Icons.gps_off
                        : p.arrived
                        ? Icons.flag
                        : turnIcon(p.next),
                    color: Colors.white,
                    size: 32,
                  ),
                ),
              ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(status, style: title.copyWith(color: Colors.white)),
                  if (p != null && !p.arrived && !p.offRoute)
                    Text(
                      p.next.type == 'arrive' && legIndex < stops.length
                          ? 'Stop ${legIndex + 1} · ${stops[legIndex].name}'
                          : p.next.instruction,
                      maxLines: p.next.circleEntry ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  if (p != null) RoadHelp(p, drive),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget navigationPanel() {
    final p = progress;
    final offer = visibleLiveOffer;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => moreNav = !moreNav),
          onVerticalDragEnd: (e) =>
              setState(() => moreNav = (e.primaryVelocity ?? 0) < 0),
          child: Center(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 6),
              width: 46,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ),
        if (moreNav)
          Wrap(
            children: [
              TextButton.icon(
                onPressed: () => alongRoad(),
                icon: const Icon(Icons.add_location_alt_outlined),
                label: const Text('Along your route'),
              ),
              TextButton.icon(
                onPressed: toggleEco,
                icon: const Icon(Icons.energy_savings_leaf_outlined),
                label: Text(ecoView ? 'Disable Eco View' : 'Eco View'),
              ),
            ],
          ),
        if (offer != null)
          RouteOfferCard(offer, () => useLiveRoute(offer), dismissLiveRoute),
        if (collecting && !preview && latestPosition != null)
          VehicleBearing(pointOf(latestPosition!), parked!, () => showPark()),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (p == null || p.offRoute)
                    Text(
                      p == null
                          ? 'Finding GPS…'
                          : rerouting
                          ? 'Rerouting…'
                          : 'Checking route…',
                      style: title.copyWith(fontSize: 17),
                    )
                  else ...[
                    Text(
                      durationLabel(p.seconds),
                      style: TextStyle(
                        color: night ? const Color(0xff6ee8bf) : green,
                        fontWeight: FontWeight.w800,
                        fontSize: 22,
                        letterSpacing: -.6,
                      ),
                    ),
                    Text(
                      '${(p.left / 1000).toStringAsFixed(1)} km · ETA ${eta(p.seconds)}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  Text(
                    legIndex < stops.length
                        ? 'Stop ${legIndex + 1} · ${stops[legIndex].name}'
                        : '$routeName · ${end!.name}',
                    style: TextStyle(
                      color: night ? Colors.white70 : muted,
                      fontSize: 12,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),

            IconButton(
              color: night ? Colors.white : ink,
              tooltip: voice ? 'Mute' : 'Unmute',
              icon: Icon(voice ? Icons.volume_up : Icons.volume_off),
              onPressed: () {
                setState(() => voice = !voice);
                GuidanceDevice.silence();
                cues = VoiceCues();
                if (p != null) announce(p);
                save();
              },
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: const Color(0xffbc3232),
              ),
              onPressed: stop,
              child: const Text('End'),
            ),
          ],
        ),
        if (trip != null) TripProgress(routeDone, tripTotal),
      ],
    );
  }
}
