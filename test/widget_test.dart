import 'package:maga/design.dart';

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maga/comparison.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/main.dart';
import 'package:maga/trips.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Json route(int metres, int seconds) {
  const a = [79.84446, 6.92496], b = [79.85, 6.9333];
  return {
    'distance': metres,
    'duration': seconds,
    'geometry': {
      'coordinates': [
        a,
        if (metres == 12000) [79.849, 6.925],
        b,
      ],
    },
    'legs': [
      {
        'steps': [
          {
            'distance': metres,
            'duration': seconds,
            'name': 'Lake Road',
            'geometry': {
              'coordinates': [
                a,
                if (metres == 12000) [79.849, 6.925],
                b,
              ],
            },
            'maneuver': {'type': 'depart'},
          },
          {
            'distance': 0,
            'duration': 0,
            'name': '',
            'geometry': {
              'coordinates': [b, b],
            },
            'maneuver': {'type': 'arrive'},
          },
        ],
      },
    ],
  };
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  const channel = MethodChannel('flutter.baseflow.com/geolocator');
  final position = {
    'latitude': 6.92496,
    'longitude': 79.84446,
    'accuracy': 6.0,
  };
  testWidgets(
    'Saved places uses a fresh point, rejects stale GPS and keeps the named place',
    (t) async {
      var age = 0;
      var lat = 6.92496;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'isLocationServiceEnabled') return true;
        if (call.method == 'checkPermission') return 2;
        if (call.method == 'getCurrentPosition') {
          return {
            ...position,
            'latitude': lat,
            'timestamp': clock
                .now()
                .subtract(Duration(seconds: age))
                .millisecondsSinceEpoch,
          };
        }
        return null;
      });
      Future<void> tap(Finder f) async {
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await t.pumpWidget(const Maga(tiles: false));
      await t.pumpAndSettle();
      await tap(find.byTooltip('Saved places'));
      lat = 7.12345;
      age = 30;
      await tap(find.text('Save current location'));
      expect(find.textContaining('Waiting for current GPS'), findsOneWidget);
      expect(find.text('Save location'), findsNothing);
      age = 0;
      await tap(find.text('Save current location'));
      expect(find.text('7.12345, 79.84446'), findsOneWidget);
      await tap(find.text('Cancel'));
      expect(find.text('Location saved'), findsNothing);
      await tap(find.text('Save current location'));
      await t.enterText(find.byType(TextField), 'My workshop');
      await tap(find.text('Save location'));
      expect(find.text('My workshop'), findsOneWidget);
      await tap(find.text('Save current location'));
      expect(find.text('Already saved as My workshop'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(const Maga(tiles: false));
      await t.pumpAndSettle();
      await tap(find.byTooltip('Saved places'));
      expect(find.text('My workshop'), findsOneWidget);
      expect(find.text('7.12345, 79.84446'), findsOneWidget);
    },
  );

  for (final fault in ['error', 'timeout', 'stale', 'imprecise']) {
    testWidgets('Recover from $fault with Android GPS', (t) async {
      final providers = <bool>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'isLocationServiceEnabled') return true;
        if (call.method == 'checkPermission') return 2;
        if (call.method != 'getCurrentPosition') return null;
        providers.add(call.arguments['forceLocationManager'] as bool);
        if (providers.length > 1) {
          return {...position, 'timestamp': clock.now().millisecondsSinceEpoch};
        }
        return switch (fault) {
          'timeout' => Completer<Object>().future,
          'stale' => {...position, 'timestamp': 1000},
          'imprecise' => {...position, 'accuracy': 1100.0},
          _ => throw PlatformException(code: 'LOCATION_ERROR'),
        };
      });
      await t.pumpWidget(const Maga(tiles: false));
      await t.pump();
      if (fault == 'timeout') await t.pump(const Duration(seconds: 11));
      await t.pumpAndSettle();
      expect(providers, [false, true]);
      expect(
        t
            .widget<FlutterMap>(find.byType(FlutterMap))
            .mapController!
            .camera
            .center
            .latitude,
        closeTo(6.92496, .00001),
      );
    });
  }

  testWidgets(
    'Turning Android location on retries on resume without prompting',
    (t) async {
      var enabled = false;
      final calls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('lk.maga.maga/location'),
        (call) async => enabled,
      );
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'checkPermission') return 2;
        return {...position, 'timestamp': clock.now().millisecondsSinceEpoch};
      });
      await t.pumpWidget(const Maga(tiles: false));
      await t.pumpAndSettle();
      expect(find.textContaining('Turn on location'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      enabled = true;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(calls, ['checkPermission', 'getCurrentPosition']);
      expect(find.textContaining('Turn on location'), findsNothing);
    },
  );

  testWidgets(
    'Launch requests foreground GPS, centres once and plans Smart from the fix',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 570);
      addTearDown(t.view.reset);
      final calls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return switch (call.method) {
          'isLocationServiceEnabled' => true,
          'checkPermission' => 0,
          'requestPermission' => 2,
          'getCurrentPosition' => {
            ...position,
            'timestamp': clock.now().millisecondsSinceEpoch,
          },
          _ => null,
        };
      });
      var requests = 0;
      final client = MockClient((req) async {
        requests++;
        expect(req.url.path, contains('79.844460,6.924960;79.850000,6.933300'));
        return http.Response(
          jsonEncode({
            'code': 'Ok',
            'routes': [route(10000, 1800), route(12000, 650)],
          }),
          200,
        );
      });
      await t.pumpWidget(Maga(tiles: false, client: client));
      await t.pumpAndSettle();
      expect(calls, [
        'isLocationServiceEnabled',
        'checkPermission',
        'requestPermission',
        'getCurrentPosition',
      ]);
      final camera = t
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .camera;
      expect(camera.center.latitude, closeTo(6.92496, 0.00001));
      expect(camera.center.longitude, closeTo(79.84446, 0.00001));
      expect(requests, 0);
      for (final text in ['Directions', 'Fort Railway Station']) {
        await t.tap(find.text(text).first);
        await t.pumpAndSettle();
      }
      expect(requests, 1);
      expect(find.text('My location'), findsOneWidget);
      expect(find.text('Recommended'), findsOneWidget);
      expect(find.byType(RouteOverview), findsOneWidget);
      expect(find.byTooltip('Route details'), findsOneWidget);
      void checkLine(Preference category) {
        final lines = t
            .widget<PolylineLayer>(find.byType(PolylineLayer))
            .polylines;
        expect(lines.length, 2);
        expect(
          lines.last.color,
          anyOf(const Color(0xff3478f6), const Color(0xff5b9bff)),
        );
        expect(lines.last.strokeWidth, greaterThan(lines.first.strokeWidth));
        expect(lines.first.color.a, lessThan(.7));
      }

      checkLine(Preference.smart);
      await t.tap(find.byTooltip('Route details'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('SHORTEST'));
      await t.tap(find.text('SHORTEST'));
      await t.pumpAndSettle();
      checkLine(Preference.short);
      expect(requests, 1);
    },
  );

  testWidgets('Late launch GPS preserves a panned map', (t) async {
    final pending = Completer<Map<String, Object>>();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'isLocationServiceEnabled') return true;
      if (call.method == 'checkPermission') return 2;
      return pending.future;
    });
    await t.pumpWidget(const Maga(tiles: false));
    await t.pump();
    await t.pump();
    await t.drag(find.byType(FlutterMap), const Offset(-70, 0));
    await t.pump(const Duration(seconds: 2));
    final map = t.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
    final before = map.camera.center;
    pending.complete(position);
    await t.pumpAndSettle();
    expect(map.camera.center, before);
    expect(find.text('Directions'), findsOneWidget);
  });
  testWidgets('Denied GPS leaves a usable destination and manual start', (
    t,
  ) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      if (call.method == 'isLocationServiceEnabled') return true;
      return 0;
    });
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    expect(calls, [
      'isLocationServiceEnabled',
      'checkPermission',
      'requestPermission',
    ]);
    for (final name in ['Directions', 'Fort Railway Station']) {
      await t.tap(find.text(name).first);
      await t.pumpAndSettle();
    }
    expect(find.text('Choose another start'), findsOneWidget);
    expect(calls, hasLength(3));
  });

  test(
    'Four distinct winners stay visible and only the active one is opaque',
    () {
      Drive option(int i, double metres, double seconds, double baseline) =>
          Drive.fromDirections(
            metres,
            seconds,
            [const LatLng(6.5, 80), LatLng(6.51 + i * .01, 80.1)],
            [],
            staticSeconds: baseline,
          );
      final choices = Comparison([
        option(0, 17000, 500, 500),
        option(1, 9000, 3600, 600),
        option(2, 10000, 1500, 1500),
        option(3, 11000, 600, 600),
      ], const Vehicle());
      expect(choices.lines, hasLength(4));
      for (final mode in Preference.values) {
        final lines = choices.ordered(mode);
        expect(lines.last.categories.single, mode);
        expect(lines.last.color(mode).a, 1);
        expect(lines.take(3).every((r) => r.color(mode).a < .36), isTrue);
        final google = choices.polylines(mode);
        expect(google, hasLength(4));
        expect(google.singleWhere((r) => r.zIndex == 10).color, mode.color);
      }
    },
  );

  testWidgets(
    'Roads without category wins are selectable by card or line and keep their own steps',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      Json detour(String name, List<double> via) {
        final r = route(12000, 1800);
        r['geometry']['coordinates'][1] = via;
        final step = r['legs'][0]['steps'][0];
        step['geometry']['coordinates'][1] = via;
        step['name'] = name;
        return r;
      }

      final first = route(10000, 600);
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'code': 'Ok',
            'routes': [
              first,
              first,
              detour('Hill Road', [79.838, 6.931]),
              detour('Park Lane', [79.857, 6.926]),
            ],
          }),
          200,
        ),
      );
      await t.pumpWidget(Maga(tiles: false, client: client));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      for (final name in [
        'Directions',
        'Fort Railway Station',
        'Choose another start',
        'Galle Face Green',
      ]) {
        await tap(find.text(name));
      }
      RoadLine current() =>
          t.widget<RouteOverview>(find.byType(RouteOverview)).current;
      expect(find.byType(RouteBubble), findsNWidgets(3));
      final overview = find.byType(RouteOverview);
      await t.dragFrom(t.getCenter(overview), const Offset(-150, 0));
      await t.pumpAndSettle();
      expect(current().number, 2);
      await t.dragFrom(t.getCenter(overview), const Offset(150, 0));
      await t.pumpAndSettle();
      expect(current().number, 1);
      await t.dragFrom(t.getCenter(overview), const Offset(0, 85));
      await t.pumpAndSettle();
      expect(overview, findsNothing);
      expect(find.text('Start'), findsOneWidget);
      await tap(find.byTooltip('Route details'));
      expect(overview, findsOneWidget);
      expect(current().via, 'Lake Road');
      final bubble = find.byWidgetPredicate(
        (w) => w is RouteBubble && w.line.via == 'Hill Road',
      );
      await tap(bubble);
      expect(current().via, 'Hill Road');
      expect(find.textContaining('vs route'), findsOneWidget);
      final camera = t
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .camera;
      final pos = camera.latLngToScreenOffset(const LatLng(6.926, 79.857));
      await t.tapAt(t.getTopLeft(find.byType(FlutterMap)) + pos);
      // flutter_map waits for a possible double tap before dispatching onTap.
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(current().via, 'Park Lane');
      final selected = t
          .widget<PolylineLayer>(find.byType(PolylineLayer))
          .polylines
          .last;
      expect(selected.points, current().drive.path);
      expect(selected.color.a, 1);
      await tap(find.byTooltip('Route details'));
      await tap(find.text('Steps'));
      expect(find.text('Start onto Park Lane'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      final preview = find.text('Preview');
      await t.ensureVisible(preview);
      await t.tap(preview);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(
        t
            .widgetList<PolylineLayer>(find.byType(PolylineLayer))
            .last
            .polylines
            .single
            .points,
        contains(const LatLng(6.926, 79.857)),
      );
      await t.tap(find.text('Exit'));
      await t.pumpAndSettle();
      expect(current().via, 'Park Lane');
      await tap(find.text('FASTEST'));
      expect(current().via, 'Lake Road');
    },
  );

  test(
    'A secondary provider failure keeps the original route on long drives',
    () async {
      final calls = <Uri>[];
      final client = MockClient((req) async {
        calls.add(req.url);
        if (req.url.host == TripApi.directionsHost) {
          return http.Response('', 503);
        }
        return http.Response(
          jsonEncode({
            'code': 'Ok',
            'routes': [route(10000, 800)],
          }),
          200,
        );
      });
      final api = TripApi(client);
      const a = Place('Colombo', LatLng(6.92496, 79.84446));
      const b = Place('Kalutara', LatLng(6.5831, 79.9593));
      final result = await api.routes(a, b);
      expect(result.single.metres, 10000);
      expect(calls.map((u) => u.host), [
        TripApi.routeHost,
        TripApi.directionsHost,
      ]);
      calls.clear();
      await api.routes(a, b, explore: false);
      expect(calls.single.host, TripApi.routeHost);
      expect(Comparison(result, const Vehicle()).lines, hasLength(1));
    },
  );

  test('Distance consumption and nonnegative traffic delay', () {
    const v = Vehicle(kmpl: 10, idle: 1.2);
    expect(v.litres(10000, 5400, 3600), closeTo(1.6, 1e-9));
    expect(v.litres(10000, 1800, 3600), 1.0);
    expect(v.litres(10000, 1800, null), 1.0);
  });
  test('Fuel, time and distance rank different alternatives', () {
    final r = [
      Drive.fromDirections(10000, 1800, [], [], staticSeconds: 600),
      Drive.fromDirections(13000, 600, [], [], staticSeconds: 600),
      Drive.fromDirections(12000, 650, [], [], staticSeconds: 650),
    ];
    const v = Vehicle();
    expect(preferred(r, Preference.eco, v), 2);
    expect(preferred(r, Preference.short, v), 0);
    expect(preferred(r, Preference.quick, v), 1);
    expect(preferred(r, Preference.eco, const Vehicle(idle: 0)), 0);
  });
  test('Progress matches between road vertices and detects deviations', () {
    final d = Drive(route(1100, 400));
    final mid = d.locate(const LatLng(6.92913, 79.84723));
    expect(mid.gap, lessThan(1));
    expect(mid.left, closeTo(555, 12));
    expect(mid.next.instruction, 'Arrive at destination');
    expect(d.locate(const LatLng(6.9333, 79.85)).arrived, isTrue);
    expect(d.locate(const LatLng(6.922, 79.89)).offRoute, isTrue);
  });
  test('Search caches repeat requests and parses longitude first', () async {
    int calls = 0;
    final api = TripApi(
      MockClient((req) async {
        calls++;
        expect(req.url.queryParameters['q'], 'Fort');
        return http.Response(
          jsonEncode({
            'features': [
              {
                'properties': {'name': 'Fort'},
                'geometry': {
                  'coordinates': [79.85, 6.93],
                },
              },
            ],
          }),
          200,
        );
      }),
    );
    const point = LatLng(6.93, 79.85);
    expect((await api.search('Fort', point)).first.point, point);
    await api.search('Fort', point);
    expect(calls, 1);
  });
  testWidgets('Pick two destinations, compare, view steps, save and reopen', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 760);
    addTearDown(t.view.reset);
    final client = MockClient((req) async {
      expect(req.url.path, contains('79.844460,6.924960;79.850000,6.933300'));
      return http.Response(
        jsonEncode({
          'code': 'Ok',
          'routes': [route(10000, 1800), route(12000, 650)],
        }),
        200,
      );
    });
    await t.pumpWidget(Maga(client: client, tiles: false));
    await t.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await t.tap(finder.first);
      await t.pumpAndSettle();
    }

    final map = t.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
    MapCamera? lastViewport;
    final events = map.mapEventStream.listen(
      (event) => lastViewport = event.camera,
    );
    addTearDown(events.cancel);
    await tap(find.text('Directions'));
    await tap(find.text('Fort Railway Station'));
    await tap(find.text('Choose another start'));
    await tap(find.text('Galle Face Green'));
    await tap(find.byTooltip('Route details'));
    expect(find.text('FASTEST'), findsOneWidget);
    // The tile layer must receive the fitted route viewport after the panel resize.
    expect(lastViewport?.zoom, map.camera.zoom);
    expect(lastViewport?.center, map.camera.center);
    await t.ensureVisible(find.text('FASTEST'));
    await tap(find.text('FASTEST'));
    expect(find.text('LKR 360'), findsOneWidget);
    await t.ensureVisible(find.text('SHORTEST'));
    await tap(find.text('SHORTEST'));
    expect(find.textContaining('1.00 L'), findsOneWidget);
    final lights = find.textContaining('No live traffic');
    await t.ensureVisible(lights);
    await tap(lights);
    expect(find.text('SHORTEST · Traffic lights'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Steps'));
    await tap(find.text('Steps'));
    expect(find.text('Start onto Lake Road'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(find.byTooltip('Save destination'));
    await tap(find.byTooltip('Clear route'));
    await tap(find.byTooltip('Saved places'));
    expect(find.text('Fort Railway Station'), findsOneWidget);
  });
  testWidgets('Small phone layout and pin selection without GPS', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 570);
    addTearDown(t.view.reset);
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Pick destination on map'));
    await t.pumpAndSettle();
    await t.tap(find.text('Set destination'));
    await t.pumpAndSettle();
    expect(find.text('From my location'), findsOneWidget);
    await t.tap(find.byTooltip('Fuel settings'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).first, '0');
    await t.tap(find.text('Save settings'));
    await t.pumpAndSettle();
    expect(find.text('Enter a valid positive value'), findsOneWidget);
  });

  test('Unavailable and empty routes show a recoverable message', () async {
    const a = Place('Start', LatLng(6.92, 79.85));
    const b = Place('End', LatLng(6.93, 79.86));
    for (final status in [200, 400, 429, 503]) {
      final api = TripApi(
        MockClient(
          (_) async => http.Response('{"code":"Ok","routes":[]}', status),
        ),
      );
      await expectLater(api.routes(a, b), throwsA(isA<TripError>()));
    }
  });
  testWidgets(
    'Theme is persisted and system changes apply only in system mode',
    (t) async {
      final platform = t.binding.platformDispatcher;
      platform.platformBrightnessTestValue = Brightness.light;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      Future<void> chooseTheme(String label) async {
        await tap(find.byTooltip('Me'));
        await tap(find.text('Navigation settings'));
        await tap(find.text(label).last);
        await tap(find.text('Save navigation settings'));
      }

      Brightness theme() =>
          Theme.of(t.element(find.byType(Planner))).brightness;
      await t.pumpWidget(const Maga(tiles: false));
      await t.pumpAndSettle();
      await chooseTheme('Dark');
      expect(theme(), Brightness.dark);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(const Maga(tiles: false));
      await t.pumpAndSettle();
      expect(theme(), Brightness.dark);
      await chooseTheme('System default');
      expect(theme(), Brightness.light);
      platform.platformBrightnessTestValue = Brightness.dark;
      await t.pumpAndSettle();
      expect(theme(), Brightness.dark);
      await chooseTheme('Light');
      expect(theme(), Brightness.light);
      await chooseTheme('Auto');
      expect(
        theme(),
        clock.now().hour >= 18 || clock.now().hour < 6
            ? Brightness.dark
            : Brightness.light,
      );
    },
  );

  testWidgets('Small screen keeps Save visible and closing discards edits', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 570);
    addTearDown(t.view.reset);
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }

    for (var i = 0; i < 2; i++) {
      await tap(find.byTooltip('Me'));
      await tap(find.text('Navigation settings'));
      expect(
        t
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Auto-start'),
            )
            .value,
        false,
      );
      await tap(find.text('Auto-start'));
      await tap(find.text('Dark'));
      expect(
        find.text('Save navigation settings').hitTestable(),
        findsOneWidget,
      );
      await tap(find.byTooltip('Close'));
    }
  });

  testWidgets('Avoid narrow roads persists after restart', (t) async {
    for (var run = 0; run < 2; run++) {
      await t.pumpWidget(const Maga(tiles: false));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Me'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Navigation settings'));
      await t.tap(find.text('Navigation settings'));
      await t.pumpAndSettle();
      final tile = find.widgetWithText(SwitchListTile, 'Avoid narrow roads');
      expect(t.widget<SwitchListTile>(tile).value, run == 1);
      if (run == 0) {
        await t.tap(tile);
        await t.pumpAndSettle();
        final button = find.text('Save navigation settings');
        await t.ensureVisible(button);
        await t.tap(button);
        await t.pumpAndSettle();
      }
      await t.pumpWidget(const SizedBox.shrink());
    }
  });
  testWidgets('Fuel settings persist when the planner is reopened', (t) async {
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('Me'));
    await tap(find.text('Fuel settings'));
    await t.enterText(find.byType(TextFormField).last, '351.50');
    await tap(find.text('Save settings'));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    await tap(find.byTooltip('Me'));
    await tap(find.text('Fuel settings'));
    expect(find.text('351.5'), findsOneWidget);
  });
}
