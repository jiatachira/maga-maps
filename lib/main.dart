import 'dart:async';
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
  Profile? get profile =>
      profiles.where((p) => p.id == profileId && p.bike == isBike).firstOrNull;
  bool speedAlerts = true;
  bool saveHistory = true;
  bool show3d = false;
  bool addingDetour = false;
  int? limit;
  LatLng? speedArea;
  List speedWays = [];
  DateTime? lastSpeedQuery;
  SpeedAlerts speedGuard = SpeedAlerts();
  void roadSpeed(Progress match) {
    if (!widget.tiles ||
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
        Offstage(offstage: useVector, child: mapView()),
        if (useVector)
          CityMap(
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

  Future<void> parking([LatLng? point]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ParkingPage(book, () => position(), point: point),
      ),
    );
    if (mounted) setState(() {});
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
      travel = t.bike ? TravelMode.motorcycle : TravelMode.car;
      start = Place('My location', here);
      end = t.end;
      stops
        ..clear()
        ..addAll(t.stops);
    });
    await plan();
  }

  Future<void> alongRoad() async {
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

  Widget toolsMenu() => PopupMenuButton<String>(
    tooltip: 'Trip tools',
    icon: const Icon(Icons.apps_rounded),
    onSelected: (item) {
      if (item == 'city') exploreCity();
      if (item == 'garage') garage();
      if (item == 'history') history();
      if (item == 'parking') parking();
    },
    itemBuilder: (_) => [
      for (final row in [
        if (!api.google) ('city', Icons.location_city, 'Explore in 3D'),
        ('garage', Icons.directions_car, profile?.name ?? 'My vehicles'),
        ('history', Icons.history, 'Trip history'),
        ('parking', Icons.local_parking, 'Find my vehicle'),
      ])
        PopupMenuItem(
          value: row.$1,
          child: Row(
            children: [
              Icon(row.$2),
              const SizedBox(width: 12),
              Flexible(child: Text(row.$3)),
            ],
          ),
        ),
    ],
  );

  final stops = <Place>[];
  int legIndex = 0;
  bool addingStop = false, preview = false, headingUp = true;
  Timer? recenter;
  late final glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );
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
    journey = Journey(route);
    legIndex = 0;
    travelled = journey!.project(p);
    vehiclePoint = p.snapped;
    heading = p.heading;
    cameraZoom = followZoom(speed, p.toTurn);
  }

  void animateFix(Progress match, LatLng point, double bearing) {
    glide.stop();
    fromMetres = travelled;
    toMetres = match.offRoute ? travelled : journey!.project(match);
    glideStart = vehiclePoint;
    glideEnd = point;
    fromHeading = heading;
    toHeading = bearing;
    fromZoom = cameraZoom;
    toZoom = followZoom(speed, match.offRoute ? 500 : match.toTurn);
    snapGlide =
        !match.offRoute &&
        metresBetween(journey!.at(travelled).point, vehiclePoint!) < 10;
    if ((fromMetres - toMetres).abs() > 150 ||
        metresBetween(vehiclePoint!, point) > 150) {
      glide.value = 1;
    } else {
      glide.forward(from: 0);
    }
  }

  void glideFrame() {
    if (!mounted || !navigating || preview || glideEnd == null) return;
    final t = glide.value;
    setState(() {
      travelled = fromMetres + (toMetres - fromMetres) * t;
      vehiclePoint = snapGlide
          ? journey!.at(travelled).point
          : interpolate(glideStart!, glideEnd!, t);
      heading = blendAngle(fromHeading, toHeading, t);
      cameraZoom = fromZoom + (toZoom - fromZoom) * t;
    });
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
      cameraZoom = followZoom(45, p.toTurn);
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
  bool avoidNarrow = false;
  Appearance appearance = Appearance.auto;
  bool night = nightAt(clock.now());
  Timer? nightTimer, speedTimeout;
  int? speed;

  void refreshNight() {
    final dark = switch (appearance) {
      Appearance.auto => nightAt(clock.now()),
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
  String get routeName => chosenRoad?.name ?? mode.label;

  void pickRoad(RoadLine line, {Preference? category, bool fitMap = false}) {
    if (starting || navigating || comparison?.lines.contains(line) != true) {
      return;
    }
    setState(() {
      chosenRoad = line.categories.isEmpty ? line : null;
      mode =
          category ??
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
        profileId = j['profile'];
        profiles = [for (final row in j['garage'] ?? []) Profile.read(row)];
        speedAlerts = j['speedAlerts'] != false;
        saveHistory = j['saveHistory'] != false;
        carMileage = vehicle;
        bikeMileage = Vehicle(
          kmpl: value('bikeKmpl', value('bikeCity', 35)),
          idle: value('bikeIdle', 0.2),
          price: price,
        );
        if (j['mode'] == TravelMode.motorcycle.name) {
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
        WidgetsBinding.instance.addPostFrameCallback((_) => centerOnLaunch());
      }
    }
  }

  Future<void> save() async {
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
          'speedAlerts': speedAlerts,
          'saved': saved.map((p) => p.toJson()).toList(),
        }),
      );
    } catch (_) {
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
    WidgetsBinding.instance.removeObserver(this);
    haltTracking();
    GuidanceDevice.awake(false);
    GuidanceDevice.silence();
    recenter?.cancel();
    glide.dispose();
    playback.dispose();
    nightTimer?.cancel();
    updates.dispose();
    roadHits.dispose();
    refreshTiles.close();
    api.client.close();
    map.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) refreshNight();
    if (preview) {
      if (!foreground) playback.stop();
      if (foreground) cameraFrame();
      setState(() {});
      return;
    }
    if (!foreground) {
      glide.stop();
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
    haltTracking();
    held = false;
    generation++;
    routes = [];
    comparison = null;
    chosenRoad = null;
    mode = Preference.smart;
    loading = false;
    error = null;
    picking = null;
  }

  Future<void> choose(
    bool origin, {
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
          (MediaQuery.paddingOf(context).top + 155).clamp(
            0,
            map.camera.nonRotatedSize.height * .48,
          ),
          86,
          40,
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
        mode = preference;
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

  Future<Position> acquireFix(bool navigation) async {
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
            age > const Duration(minutes: 2) ||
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
      autoStart &&
      !held &&
      !starting &&
      !locating &&
      !navigating &&
      comparison != null &&
      (api.google || drive.steps.isNotEmpty) &&
      picking == null;

  void haltTracking() {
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
        (!navigating && !watchAuto)) {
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
            (ModalRoute.of(context)?.isCurrent != true || !watchAuto)) {
          motion.reset();
          return;
        }
        if (!motion.accept(p, clock.now())) return;
        retryUsed = false;
        if (navigating) {
          onMotion(p);
        } else if (motion.ready) {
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
      final match = selected.steps.isEmpty ? null : selected.matchLeg(p, 0);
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
      if (match == null || (match.arrived && stops.isEmpty)) {
        notice('Already at the end of this route.');
        haltTracking();
        return;
      }
      deviation = Deviation();
      cues = VoiceCues();
      setState(() {
        final initial = fix ?? startFix;
        trip = TripRecord(clock.now());
        tripStops = List.of(stops);
        if (initial != null) trip!.record(initial);
        tripTotal = match.left;
        routeDone = 0;
        readSpeed(initial);
        gps = match.snapped;
        progress = match;
        navigating = true;
        follow = true;
        resetJourney(selected, match);
      });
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
        if (!navigating && !watchAuto) haltTracking();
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
    final actual = pointOf(fix);
    var match = drive.matchLeg(actual, legIndex);
    final reachedStop =
        legIndex < stops.length && drive.legs[legIndex].locate(actual).arrived;
    if (reachedStop) {
      final reached = stops[legIndex++];
      rerouteEpoch++;
      rerouting = false;
      cues = VoiceCues();
      deviation = Deviation();
      match = drive.matchLeg(actual, legIndex);
      final msg = 'Stop $legIndex · ${reached.name}';
      notice(msg);
      if (voice) GuidanceDevice.say(msg);
    }
    final point = match.offRoute ? actual : match.snapped;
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
      animateFix(match, point, bearing);
    });
    if (legIndex == stops.length && match.arrived) {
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
  }

  Future<void> replan(LatLng point, {Place? extra}) async {
    final epoch = ++rerouteEpoch;
    final id = generation;
    bool valid() =>
        mounted &&
        foreground &&
        navigating &&
        id == generation &&
        epoch == rerouteEpoch;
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
      final match = replacement.matchLeg(gps!, 0);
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
        gps = match.snapped;
        cues = VoiceCues();
        deviation = Deviation();
      });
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
        profile?.name ?? (isBike ? 'Bike' : 'Car'),
        vehicle,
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
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => TripSummary(
          completed,
          finished,
          destination.name,
          park: last == null
              ? null
              : () {
                  Navigator.pop(ctx);
                  parking(last);
                },
        ),
      );
    }
    WidgetsBinding.instance.endOfFrame.then((_) {
      if (mounted && !navigating) fit();
    });
  }

  Future<void> navigationSettings() async {
    motion.reset();
    bool auto = autoStart, sound = voice, narrow = avoidNarrow;
    var alerts = speedAlerts, historyOn = saveHistory;
    var themeChoice = appearance;
    final options = await showModalBottomSheet<(bool, bool, bool, Appearance)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, update) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Navigation settings', style: title),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-start'),
                    subtitle: const Text(
                      'With a selected route, start after 5 seconds above 10 km/h. Keep the app open.',
                    ),
                    value: auto,
                    onChanged: (value) => update(() => auto = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Voice guidance'),
                    value: sound,
                    onChanged: (value) => update(() => sound = value),
                  ),
                  if (!api.google)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Avoid narrow roads'),
                      subtitle: const Text(
                        'Prefer wider roads. Width data is incomplete and narrow sections may remain.',
                      ),
                      value: narrow,
                      onChanged: (value) => update(() => narrow = value),
                    ),
                  SwitchListTile(
                    title: const Text('Speed warnings'),
                    subtitle: const Text(
                      'Use mapped limits when available. Follow road signs.',
                    ),
                    value: alerts,
                    onChanged: (v) => update(() => alerts = v),
                  ),
                  SwitchListTile(
                    title: const Text('Save trip history'),
                    subtitle: const Text(
                      'Record trips on this device. Delete entries in Trip history.',
                    ),
                    value: historyOn,
                    onChanged: (v) => update(() => historyOn = v),
                  ),
                  DropdownButtonFormField<Appearance>(
                    initialValue: themeChoice,
                    decoration: const InputDecoration(labelText: 'Theme'),
                    items: [
                      for (final a in Appearance.values)
                        DropdownMenuItem(value: a, child: Text(a.label)),
                    ],
                    onChanged: (a) =>
                        update(() => themeChoice = a ?? themeChoice),
                  ),
                  const SizedBox(height: 8),
                  if (themeChoice == Appearance.auto)
                    const Text('Auto uses dark mode from 6 pm to 6 am.'),
                  const Text(
                    'The display stays awake only during guidance. Pan or zoom to explore, then tap Re-center.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () =>
                        Navigator.pop(ctx, (auto, sound, narrow, themeChoice)),
                    child: const Text('Save navigation settings'),
                  ),
                  const Divider(height: 28),
                  UpdatePanel(updates),
                  if (api.google)
                    TextButton(
                      onPressed: () => showLicensePage(
                        context: context,
                        applicationName: 'Maga Maps',
                      ),
                      child: const Text('Licences'),
                    ),
                ],
              ),
            ),
          ),
        );
      },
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
      saveHistory = historyOn;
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
                            ? tripHeader()
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  searchBar(),
                                  const SizedBox(height: 8),
                                  Categories(
                                    onTap: (c) => choose(false, category: c),
                                  ),
                                ],
                              ),
                      ),
                    ),
                    Positioned(bottom: 26, right: 14, child: controls()),
                    if (navigating && !preview)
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
              DecoratedBox(
                decoration: BoxDecoration(
                  color: night ? ink : Colors.white,
                  boxShadow: const [
                    BoxShadow(color: Color(0x23132543), blurRadius: 20),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight:
                          height *
                          (routes.isEmpty
                              ? 0.45
                              : height < 640
                              ? 0.59
                              : 0.53),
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
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      child: picking != null
                          ? pinPanel()
                          : navigating
                          ? (preview ? previewControls() : navigationPanel())
                          : routes.isNotEmpty
                          ? compare()
                          : planning(),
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
        if (display.isNotEmpty && !(preview && playback.value >= 1))
          PolylineLayer<Object>(
            hitNotifier: navigating ? null : roadHits,
            minimumHitbox: 13,
            polylines: [
              for (final r in display)
                Polyline<Object>(
                  hitValue: r,
                  points: split != null
                      ? [split.point, ...journey!.points.skip(split.edge)]
                      : r.drive.path,
                  strokeWidth: r.selected(mode, chosenRoad) ? 8 : 4,
                  color: r.color(mode, chosenRoad),
                  borderStrokeWidth: r.selected(mode, chosenRoad) ? 1.5 : 0,
                  borderColor: Colors.white,
                ),
            ],
          ),
        MarkerLayer(
          markers: [
            if (picking == null)
              for (final signal in lights)
                Marker(
                  point: signal.point,
                  width: 25,
                  height: 25,
                  child: Tooltip(
                    message:
                        'Mapped light near route · ${distanceLabel(signal.along)} from start',
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(color: Colors.black26, blurRadius: 4),
                        ],
                      ),
                      child: Icon(Icons.traffic_rounded, color: ink, size: 20),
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
            if (markerPoint != null)
              Marker(
                point: markerPoint!,
                width: 42,
                height: 42,
                child: navigating
                    ? Transform.rotate(
                        angle: heading * 3.141592653589793 / 180,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            const Icon(
                              Icons.navigation_rounded,
                              size: 42,
                              color: Colors.white,
                              shadows: [
                                Shadow(color: Colors.black54, blurRadius: 8),
                              ],
                            ),
                            Icon(
                              Icons.navigation_rounded,
                              key: const ValueKey('vehicle-heading'),
                              size: 33,
                              color: chosenRoad?.accent ?? mode.color,
                            ),
                          ],
                        ),
                      )
                    : Container(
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
          ],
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
        if (widget.tiles) ...[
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
      else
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
              padding: EdgeInsets.fromLTRB(14, 14, 0, 14),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 17,
                    backgroundColor: blue,
                    child: Icon(
                      Icons.navigation_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Search Maga Maps',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 17),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Saved places',
          icon: const Icon(Icons.bookmark_border_rounded),
          onPressed: () => choose(false, bookmarks: true),
        ),
        const SizedBox(width: 5),
      ],
    ),
    radius: 32,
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
    if (next == travel || navigating || picking != null) return;
    final preference = mode;
    setState(() {
      travel = next;
      resetRoutes();
    });
    save();
    if (start != null && end != null) plan(preference: preference);
  }

  Widget vehicleBar() => Row(
    children: [
      Expanded(
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(15),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                for (final m in TravelMode.values)
                  Expanded(
                    child: Semantics(
                      selected: m == travel,
                      child: Material(
                        color: m == travel ? blue : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => switchVehicle(m),
                          child: SizedBox(
                            height: 42,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  m == TravelMode.car
                                      ? Icons.directions_car_rounded
                                      : Icons.two_wheeler_rounded,
                                  color: m == travel ? Colors.white : null,
                                  size: 21,
                                ),
                                const SizedBox(width: 3),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      m == TravelMode.car ? 'Car' : 'Bike',
                                      style: TextStyle(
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
                  ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(width: 10),
      fuelButton(),
      toolsMenu(),
      IconButton(
        tooltip: 'Navigation settings',
        onPressed: starting ? null : navigationSettings,
        icon: ListenableBuilder(
          listenable: updates,
          builder: (_, icon) =>
              Badge(isLabelVisible: updates.available != null, child: icon),
          child: Icon(
            autoStart ? Icons.auto_mode : Icons.settings_outlined,
            color: autoStart ? green : null,
          ),
        ),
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
    final home = start == null && end == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        vehicleBar(),
        if (profile != null)
          TextButton.icon(
            onPressed: garage,
            icon: const Icon(Icons.speed),
            label: Text(
              '${profile!.name} · ~${profile!.range.round()} km left',
            ),
          ),
        const SizedBox(height: 10),
        if (!api.google && home)
          const Text(
            'Test build · OpenStreetMap · No live traffic',
            style: TextStyle(fontSize: 12),
          ),
        if (loading)
          Text(
            isBike ? 'Finding bike routes…' : 'Finding car routes…',
            style: title,
          )
        else if (isBike)
          const Text(
            'Bike · Avoid expressways and toll roads',
            style: TextStyle(fontWeight: FontWeight.w600),
          )
        else if (home)
          Text(locating ? 'Finding your location…' : 'Where to?', style: title),
        if (!home && !loading) const SizedBox(height: 6),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: LinearProgressIndicator(),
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
          if (home) ...[
            if (!isBike || locationHint != null)
              Text(locationHint ?? 'Compare time, distance and fuel cost.'),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => choose(false),
                    icon: const Icon(Icons.directions_rounded),
                    label: const Text('Directions'),
                  ),
                ),
                const SizedBox(width: 10),
                IconButton.filledTonal(
                  tooltip: 'Pick destination on map',
                  onPressed: () => setState(() => picking = false),
                  style: IconButton.styleFrom(
                    fixedSize: const Size(50, 50),
                    backgroundColor: pale,
                    foregroundColor: blue,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: const Icon(Icons.pin_drop_outlined),
                ),
              ],
            ),
          ] else if (end == null)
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

  Widget compare() {
    final result = comparison!;
    final compact = MediaQuery.sizeOf(context).height < 640;
    Widget card(Preference category) => RouteCard(
      key: ValueKey(category),
      category: category,
      selected: chosenRoad == null && mode == category,
      drive: result.winners[category]!.drive,
      vehicle: vehicle,
      onTap: () =>
          pickRoad(result.winners[category]!, category: category, fitMap: true),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...[vehicleBar(), const SizedBox(height: 8)],
        RoadPicker(result.lines, activeRoad, pickRoad),
        const SizedBox(height: 8),
        for (final pair in const [
          [Preference.smart, Preference.quick],
          [Preference.short, Preference.eco],
        ]) ...[
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: card(pair.first)),
                const SizedBox(width: 8),
                Expanded(child: card(pair.last)),
              ],
            ),
          ),
          const SizedBox(height: 6),
        ],
        if (compact) vehicleBar(),
        if (!api.google) ...[
          if (stops.isNotEmpty) stopList(),
          OutlinedButton.icon(
            onPressed: starting ? null : alongRoad,
            icon: const Icon(Icons.local_gas_station),
            label: const Text('Along your route'),
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: starting ? null : () => choose(false, via: true),
                icon: const Icon(Icons.add_location_alt_outlined),
                label: const Text('Add stop'),
              ),
              TextButton.icon(
                onPressed: starting || drive.steps.isEmpty
                    ? null
                    : startPreview,
                icon: const Icon(Icons.play_circle_outline),
                label: const Text('Preview'),
              ),
            ],
          ),
        ],
        routeConditions(),
        if (avoidNarrow)
          const Text(
            'Wider roads preferred · Check local road widths',
            style: TextStyle(fontSize: 12),
          ),
        for (final line in result.lines)
          if (line.categories.length > 1)
            Text(
              'Same road · ${line.labels}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
            ),
        const SizedBox(height: 6),
        if (chosenRoad != null)
          Text(
            '${activeRoad.name} · ${drive.fuel(vehicle).toStringAsFixed(2)} L · LKR ${(drive.fuel(vehicle) * vehicle.price).round()}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          )
        else if (mode == Preference.smart)
          Text(
            'Smart balances time, distance and fuel with ${drive.turns} turns and ${routeSignals.forPath(drive.path).length} mapped lights.',
            style: const TextStyle(fontSize: 13),
          ),
        const Text(
          'Shortest may use small or unpaved roads.',
          style: TextStyle(
            color: Colors.deepOrangeAccent,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
        if (isBike && api.google)
          const Text(
            'Motorcycle routes are in beta and may miss sidewalks, pedestrian paths or cycling paths. Follow local restrictions.',
            style: TextStyle(fontSize: 12),
          ),
        for (final warning
            in result.lines.expand((line) => line.drive.warnings).toSet())
          Text(warning, style: const TextStyle(fontSize: 12)),
        if (destinationGap > 75)
          Text(
            'Route ends ${distanceLabel(destinationGap)} from the destination pin. Check the entrance.',
            style: const TextStyle(color: Colors.deepOrangeAccent),
          ),
        if (metresBetween(start!.point, drive.path.first) > 75)
          Text(
            'Route begins ${distanceLabel(metresBetween(start!.point, drive.path.first))} from the start pin.',
            style: const TextStyle(color: Colors.deepOrangeAccent),
          ),
        const SizedBox(height: 6),
        if (autoStart && !held)
          const Text(
            'Auto-start on · Above 10 km/h for 5 seconds',
            style: TextStyle(fontSize: 12),
          ),
        if (drive.steps.isNotEmpty || api.google)
          Row(
            children: [
              if (drive.steps.isNotEmpty)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 50),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => StepsPage(drive)),
                  ),
                  icon: const Icon(Icons.format_list_numbered_rounded),
                  label: const Text('Steps'),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: locating || starting ? null : () => begin(),
                  icon: const Icon(Icons.navigation_rounded),
                  label: Text(
                    locating
                        ? 'Locating…'
                        : starting
                        ? 'Starting…'
                        : 'Start',
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget instruction() {
    final p = progress;
    final status = p == null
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
    return Material(
      color: night ? const Color(0xff162744) : const Color(0xff113957),
      elevation: 7,
      shadowColor: Colors.black38,
      borderRadius: BorderRadius.circular(24),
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
              Icon(
                p == null || p.offRoute
                    ? Icons.gps_off
                    : p.arrived
                    ? Icons.flag
                    : turnIcon(p.next),
                color: Colors.white,
                size: 35,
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    p == null
                        ? 'Finding GPS…'
                        : p.offRoute
                        ? (rerouting ? 'Rerouting…' : 'Checking route…')
                        : '${(p.left / 1000).toStringAsFixed(1)} km · ${durationLabel(p.seconds)} · ETA ${eta(p.seconds)}',
                    style: title.copyWith(
                      fontSize: 17,
                      color: night ? Colors.white : ink,
                    ),
                  ),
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
              tooltip: 'Along your route',
              onPressed: rerouting ? null : alongRoad,
              icon: const Icon(Icons.add_location_alt_outlined),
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
