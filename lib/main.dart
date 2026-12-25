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
import 'guidance.dart';
import 'motion.dart';
import 'panels.dart';
import 'trips.dart';
import 'updates.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const platform = MethodChannel('lk.maga.maga/google');
  final config = await platform.invokeMapMethod<String, dynamic>(
    'configuration',
  );
  final headers = config?['maps'] == true
      ? Map<String, String>.from(config!['headers'] as Map)
      : null;
  runApp(Maga(googleHeaders: headers));
}

class Maga extends StatelessWidget {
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
  Widget build(BuildContext context) => MaterialApp(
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
      fixes: fixes,
      client: client,
      tiles: tiles,
      googleHeaders: googleHeaders,
    ),
  );
}

class Planner extends StatefulWidget {
  const Planner({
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

class _PlannerState extends State<Planner> with WidgetsBindingObserver {
  final map = MapController();
  late final api = TripApi(
    widget.client ?? http.Client(),
    googleHeaders: widget.googleHeaders,
  );
  late final provider = NetworkTileProvider(
    headers: {'User-Agent': TripApi.agent},
  );
  final updates = AppUpdates();
  final storage = SharedPreferencesAsync();
  final refreshTiles = StreamController<void>.broadcast();
  DateTime? lastTileError;
  final saved = <Place>[];
  Place? start, end;
  LatLng? gps;
  TravelMode travel = TravelMode.car;
  Vehicle carMileage = const Vehicle();
  Vehicle bikeMileage = const Vehicle(kmpl: 35, idle: 0.2);
  bool get isBike => travel == TravelMode.motorcycle;
  Vehicle get vehicle => isBike ? bikeMileage : carMileage;
  bool restoring = true;
  List<Drive> routes = [];
  int generation = 0;
  Preference mode = Preference.quick;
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
  Drive get drive => comparison!.winners[mode]!.drive;
  bool get bookmarked => saved.any((p) => p.point == end?.point);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    loadSettings();
    updates.initialize(storage);
  }

  Future<void> loadSettings() async {
    try {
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
        carMileage = vehicle;
        bikeMileage = Vehicle(
          kmpl: value('bikeKmpl', value('bikeCity', 35)),
          idle: value('bikeIdle', 0.2),
          price: price,
        );
        if (j['mode'] == TravelMode.motorcycle.name) {
          travel = TravelMode.motorcycle;
        }
        autoStart = j['autoStart'] == true;
        voice = j['voice'] != false;
        saved.addAll(places);
      });
    } catch (_) {
      if (mounted) {
        notice(
          'Could not restore preferences. Check your vehicle and mileage.',
        );
      }
    } finally {
      if (mounted) setState(() => restoring = false);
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
          'autoStart': autoStart,
          'voice': voice,
          'price': vehicle.price,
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
    updates.dispose();
    refreshTiles.close();
    api.client.close();
    map.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) {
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
      track();
    }
  }

  void resetRoutes() {
    haltTracking();
    held = false;
    generation++;
    routes = [];
    comparison = null;
    mode = Preference.quick;
    loading = false;
    error = null;
    picking = null;
  }

  Future<void> choose(
    bool origin, {
    bool bookmarks = false,
    Nearby? category,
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
      setState(() => picking = origin);
    } else if (result is Place) {
      select(result, origin);
    }
  }

  void select(Place p, bool origin) {
    setState(() {
      resetRoutes();
      if (origin) {
        start = p;
      } else {
        end = p;
      }
    });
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
    if (start!.point == end!.point) {
      move(end!.point, 16);
      return;
    }
    final points = [
      if (comparison != null)
        for (final line in comparison!.lines) ...line.drive.path,
      start!.point,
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

  Future<void> plan({Preference preference = Preference.quick}) async {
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
      final data = await api.routes(start!, end!, mode: travel);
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

  Future<void> locationAccess() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const TripError('Turn on location services or choose a pin.');
    }
    var access = await Geolocator.checkPermission();
    if (access == LocationPermission.denied) {
      access = await Geolocator.requestPermission();
    }
    if (access == LocationPermission.deniedForever) {
      throw const TripError(
        'Allow location in Android app settings or choose a pin.',
      );
    }
    if (access == LocationPermission.denied) {
      throw const TripError('You can choose a start on the map instead.');
    }
  }

  Future<LatLng?> position() async {
    if (locating) return null;
    setState(() => locating = true);
    try {
      await locationAccess();
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 18),
        ),
      );
      if (starting && !MotionFilter().accept(p, DateTime.now())) {
        throw const TripError(
          'Waiting for accurate GPS. Try again in an open area.',
        );
      }
      return LatLng(p.latitude, p.longitude);
    } catch (e) {
      if (mounted) {
        notice(
          e is TripError
              ? e.message
              : 'GPS unavailable. Try again outdoors or choose a pin.',
        );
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
    setState(() => gps = point);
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
    trackingEpoch++;
    stream?.cancel();
    stream = null;
    motion.reset();
  }

  void track() {
    if (!mounted ||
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
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 1),
          ),
        );
    void lost() {
      if (!mounted || epoch != trackingEpoch) return;
      haltTracking();
      if (navigating) stop();
      notice('GPS unavailable. Check location access and try again.');
    }

    stream = source.listen(
      (p) {
        if (!mounted || epoch != trackingEpoch || !foreground) return;
        if (ModalRoute.of(context)?.isCurrent != true ||
            (!navigating && !watchAuto)) {
          motion.reset();
          return;
        }
        if (!motion.accept(p, clock.now())) return;
        if (navigating) {
          onMotion(p);
        } else if (motion.ready) {
          begin(fix: p);
        }
      },
      onError: (_) => lost(),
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
      final match = selected.steps.isEmpty ? null : selected.locate(p);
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
      if (match == null || match.arrived) {
        notice('Already at the end of this route.');
        haltTracking();
        return;
      }
      deviation = Deviation();
      cues = VoiceCues();
      setState(() {
        gps = match.snapped;
        progress = match;
        navigating = true;
        follow = true;
        heading = match.heading;
      });
      GuidanceDevice.awake(true);
      announce(match);
      move(gps!, 17);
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
    if (message != null) GuidanceDevice.say(message);
  }

  void onMotion(Position fix) {
    final actual = pointOf(fix);
    final match = drive.locate(actual);
    final point = match.offRoute ? actual : match.snapped;
    setState(() {
      gps = point;
      progress = match;
      heading =
          fix.heading.isFinite &&
              fix.heading >= 0 &&
              fix.heading < 360 &&
              fix.speed > 1.5 &&
              fix.headingAccuracy >= 0 &&
              fix.headingAccuracy <= 45
          ? fix.heading
          : match.heading;
    });
    if (follow) move(point, map.camera.zoom);
    if (match.arrived) {
      stop();
      final message = destinationGap > 75
          ? 'End of route. Check the destination pin.'
          : 'You have arrived.';
      notice(message);
      if (voice) GuidanceDevice.say(message);
      return;
    }
    if (!match.offRoute && rerouting) {
      rerouteEpoch++;
      setState(() => rerouting = false);
    }
    if (!rerouting && deviation.shouldReplan(match.offRoute, fix.timestamp)) {
      replan(actual);
    }
    announce(match);
  }

  Future<void> replan(LatLng point) async {
    final epoch = ++rerouteEpoch;
    final id = generation;
    bool valid() =>
        mounted &&
        foreground &&
        navigating &&
        id == generation &&
        epoch == rerouteEpoch;
    setState(() => rerouting = true);
    GuidanceDevice.silence();
    if (voice) GuidanceDevice.say('Rerouting.');
    try {
      final origin = Place('My location', point);
      final candidates = await api.routes(origin, end!, mode: travel);
      if (!valid()) return;
      final next = Comparison(candidates, vehicle);
      final replacement = next.winners[mode]!.drive;
      final match = replacement.locate(gps!);
      if (match.offRoute) {
        throw const TripError('No route close to your position.');
      }
      setState(() {
        start = origin;
        routes = candidates;
        comparison = next;
        progress = match;
        gps = match.snapped;
        cues = VoiceCues();
        deviation = Deviation();
      });
      announce(match);
    } catch (_) {
      if (valid()) {
        notice('Rerouting unavailable. Retrying when GPS and network allow.');
      }
    } finally {
      if (valid()) setState(() => rerouting = false);
    }
  }

  void stop() {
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
    WidgetsBinding.instance.endOfFrame.then((_) {
      if (mounted && !navigating) fit();
    });
  }

  Future<void> navigationSettings() async {
    motion.reset();
    final options = await showModalBottomSheet<(bool, bool)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        bool auto = autoStart, sound = voice;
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
                  const Text(
                    'The display stays awake only during guidance. Pan or zoom to explore, then tap Re-center.',
                    style: TextStyle(color: muted),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, (auto, sound)),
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
    setState(() {
      autoStart = enable;
      voice = options.$2;
      held = false;
    });
    haltTracking();
    track();
    save();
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
      if (isBike) {
        bikeMileage = v;
        carMileage = carMileage.withPrice(v.price);
      } else {
        carMileage = v;
        bikeMileage = bikeMileage.withPrice(v.price);
      }
      if (routes.isNotEmpty) comparison = Comparison(routes, vehicle);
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
      end = null;
      start = null;
    });
  }

  void back() {
    if (navigating) {
      stop();
    } else if (picking != null) {
      setState(() => picking = null);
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
          value: SystemUiOverlayStyle.dark,
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Listener(
                        onPointerMove: (_) {
                          if (navigating && follow) {
                            setState(() => follow = false);
                          }
                        },
                        child: mapView(),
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
                    if (!api.google)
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
                decoration: const BoxDecoration(
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(color: Color(0x23132543), blurRadius: 20),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: height * (routes.isNotEmpty ? 0.53 : 0.45),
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
                          ? navigationPanel()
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
          polylines: comparison?.polylines(mode) ?? {},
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
    final display = navigating
        ? [comparison!.winners[mode]!]
        : comparison?.ordered(mode) ?? <RoadLine>[];
    return FlutterMap(
      mapController: map,
      options: MapOptions(
        initialCenter: const LatLng(6.9175, 79.863),
        initialZoom: 13.3,
        minZoom: 3,
        maxZoom: 19,
        backgroundColor: const Color(0xffe6eee9),
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onLongPress: (_, p) {
          if (!navigating && picking == null) select(Place.pin(p), false);
        },
        onPositionChanged: (_, gesture) {
          if (gesture && navigating && follow) setState(() => follow = false);
        },
      ),
      children: [
        if (widget.tiles)
          TileLayer(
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
        if (display.isNotEmpty)
          PolylineLayer(
            polylines: [
              for (final r in display)
                Polyline(
                  points: r.drive.path,
                  strokeWidth: r.selected(mode) ? 7 : 4,
                  color: r.color(mode),
                  borderStrokeWidth: r.selected(mode) ? 1.5 : 0,
                  borderColor: Colors.white,
                ),
            ],
          ),
        MarkerLayer(
          markers: [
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
            if (gps != null)
              Marker(
                point: gps!,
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
                              color: mode.color,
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
    color: Colors.white,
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
      if (navigating && !follow)
        floating(
          TextButton.icon(
            onPressed: () {
              setState(() => follow = true);
              move(gps!, 17);
            },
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
                      setState(() => follow = true);
                      move(gps!, 17);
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
                    color: navigating && !follow ? ink : blue,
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
                      style: TextStyle(color: muted, fontSize: 17),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Saved places',
          icon: const Icon(Icons.bookmark_border_rounded, color: ink),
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
                  color: place == null ? muted : ink,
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
          color: pale,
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
                                  color: m == travel ? Colors.white : muted,
                                  size: 21,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  m == TravelMode.car ? 'Car' : 'Bike',
                                  style: TextStyle(
                                    color: m == travel ? Colors.white : ink,
                                    fontWeight: FontWeight.w700,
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
      IconButton(
        tooltip: 'Navigation settings',
        onPressed: starting ? null : navigationSettings,
        icon: ListenableBuilder(
          listenable: updates,
          builder: (_, icon) =>
              Badge(isLabelVisible: updates.available != null, child: icon),
          child: Icon(
            autoStart ? Icons.auto_mode : Icons.settings_outlined,
            color: autoStart ? green : ink,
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
        const SizedBox(height: 10),
        if (!api.google && home)
          const Text(
            'Test build · OpenStreetMap · No live traffic',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        if (loading)
          Text(
            isBike ? 'Finding bike routes…' : 'Finding car routes…',
            style: title,
          )
        else if (isBike)
          const Text(
            'Bike · Avoid expressways and toll roads',
            style: TextStyle(color: green, fontWeight: FontWeight.w600),
          )
        else if (home)
          const Text('Where to?', style: title),
        if (!home && !loading) const SizedBox(height: 6),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: LinearProgressIndicator(),
          ),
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
            if (!isBike)
              const Text(
                'Compare time, distance and fuel cost.',
                style: TextStyle(color: muted),
              ),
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
          onPressed: () => select(Place.pin(centre), picking!),
          child: Text(picking! ? 'Set starting point' : 'Set destination'),
        ),
      ),
    ],
  );

  double get destinationGap => metresBetween(end!.point, drive.path.last);

  Widget compare() {
    final result = comparison!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        vehicleBar(),
        const SizedBox(height: 6),
        Text(
          api.google
              ? 'Google Maps · Traffic-aware estimates'
              : 'Test build · No traffic data · Distance-only fuel',
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            color: muted,
            fontSize: 12,
          ),
        ),
        for (final line in result.lines)
          if (line.categories.length > 1)
            Text(
              'Same road · ${line.labels}',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: ink,
                fontSize: 12,
              ),
            ),
        for (final category in Preference.values)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: RouteCard(
              key: ValueKey(category),
              category: category,
              selected: mode == category,
              drive: result.winners[category]!.drive,
              vehicle: vehicle,
              onTap: () {
                if (starting) return;
                setState(() {
                  mode = category;
                  held = false;
                  motion.reset();
                });
                track();
                WidgetsBinding.instance.endOfFrame.then((_) {
                  if (mounted) fit();
                });
              },
            ),
          ),
        const SizedBox(height: 6),
        const Text(
          'Shortest may use small or unpaved roads.',
          style: TextStyle(
            color: Color(0xff924600),
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
        if (isBike && api.google)
          const Text(
            'Motorcycle routes are in beta and may miss sidewalks, pedestrian paths or cycling paths. Follow local restrictions.',
            style: TextStyle(fontSize: 12, color: muted),
          ),
        for (final warning
            in result.lines.expand((line) => line.drive.warnings).toSet())
          Text(warning, style: const TextStyle(fontSize: 12, color: muted)),
        if (destinationGap > 75)
          Text(
            'Route ends ${distanceLabel(destinationGap)} from the destination pin. Check the entrance.',
            style: const TextStyle(color: Color(0xff924600)),
          ),
        if (metresBetween(start!.point, drive.path.first) > 75)
          Text(
            'Route begins ${distanceLabel(metresBetween(start!.point, drive.path.first))} from the start pin.',
            style: const TextStyle(color: Color(0xff924600)),
          ),
        const SizedBox(height: 6),
        if (autoStart && !held)
          const Text(
            'Auto-start on · Above 10 km/h for 5 seconds',
            style: TextStyle(color: green, fontSize: 12),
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
        : p.arrived
        ? (destinationGap > 75
              ? 'Route ends · ${distanceLabel(destinationGap)} from pin'
              : 'Destination reached')
        : 'In ${distanceLabel(p.toTurn)}';
    return Material(
      color: ink,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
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
                      p.next.instruction,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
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
    return Row(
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
                    : '${(p.left / 1000).toStringAsFixed(1)} km · ETA ${eta(p.seconds)}',
                style: title.copyWith(fontSize: 17),
              ),
              Text(
                '${mode.label} · ${end!.name}',
                style: const TextStyle(color: muted, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        IconButton(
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
            backgroundColor: const Color(0xffbc3232),
          ),
          onPressed: stop,
          child: const Text('End'),
        ),
      ],
    );
  }
}
