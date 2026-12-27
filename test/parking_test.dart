import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import 'package:maga/logbook.dart';
import 'package:maga/main.dart';
import 'package:maga/parking.dart';
import 'package:maga/trips.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'vehicle_test.dart' show directions, ok, fort;
import 'widget_test.dart' show route;

const green = LatLng(6.92496, 79.84446);
Position fix(LatLng point, DateTime time, [double speed = 0]) => Position(
  latitude: point.latitude,
  longitude: point.longitude,
  accuracy: 4,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 5,
  speed: speed,
  speedAccuracy: 0.2,
  timestamp: time,
);
Json walk() {
  final data = directions(type: 'foot');
  final leg = data['trip']['legs'][0];
  leg['shape'] = r'grdfL_`thwCfhOfyI';
  for (final m in leg['maneuvers']) {
    m['travel_mode'] = 'pedestrian';
  }
  return data;
}

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  test('Pickup requires proximity, displacement and 15 continuous seconds', () {
    final p = PickupDetector();
    final now = DateTime(2026);
    bool add(int i, double m, [double speed = 6]) => p.observe(
      fix(
        LatLng(green.latitude + m / 111111, green.longitude),
        now.add(Duration(seconds: i)),
        speed,
      ),
      green,
    );
    for (var i = 0; i <= 16; i++) {
      expect(add(i, i * 6), false);
    }
    expect(add(17, 0, 0), false);
    for (var i = 18; i <= 34; i++) {
      expect(add(i, 0), false);
    }
    expect(add(35, 0, 0), false);
    for (var i = 36; i <= 50; i++) {
      expect(add(i, (i - 35) * 6), false);
    }
    expect(add(51, 96), true);
    expect(add(52, 102), false);
    final gaps = PickupDetector();
    gaps.observe(fix(green, now), green);
    for (var i = 5; i < 25; i++) {
      expect(
        gaps.observe(
          fix(
            LatLng(green.latitude + i * .00006, green.longitude),
            now.add(Duration(seconds: i)),
            6,
          ),
          green,
        ),
        false,
      );
    }
  });
  testWidgets(
    'Pickup waits until stopped, Keep saved preserves parking on resume',
    (t) async {
      final store = SharedPreferencesAsync();
      await Journal(store).park({
        'time': clock.now().toIso8601String(),
        'xy': [green.longitude, green.latitude],
        'slot': 'A12',
      });
      final stream = StreamController<Position>.broadcast();
      addTearDown(stream.close);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/geolocator'),
        (call) async => switch (call.method) {
          'isLocationServiceEnabled' => true,
          'checkPermission' => 2,
          'getCurrentPosition' => {
            'latitude': green.latitude,
            'longitude': green.longitude,
            'accuracy': 4.0,
            'timestamp': clock.now().millisecondsSinceEpoch,
          },
          _ => null,
        },
      );
      await t.pumpWidget(Maga(tiles: false, fixes: stream.stream));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Parking options'));
      await t.pumpAndSettle();
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      Future<void> send(int i, double speed) async {
        stream.add(
          fix(
            LatLng(green.latitude + i * .00005, green.longitude),
            clock.now(),
            speed,
          ),
        );
        await t.pump();
        await t.pump(const Duration(seconds: 1));
      }

      await send(0, 0);
      for (var i = 1; i < 18; i++) {
        await send(i, 6);
      }
      expect(find.text('Driving again?'), findsNothing);
      await send(17, 0);
      await t.pumpAndSettle();
      expect(find.text('Driving again?'), findsOneWidget);
      await t.tap(find.text('Keep saved'));
      await t.pumpAndSettle();
      expect(await store.getString('parking'), isNotNull);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pumpAndSettle();
      expect(stream.hasListener, false);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('A12'), findsOneWidget);
      await t.tap(find.byTooltip('Parking options'));
      await t.pumpAndSettle();
      await t.tap(find.text("I've collected it"));
      await t.pumpAndSettle();
      expect(await store.getString('parking'), isNull);
    },
  );
  test('Walk rejects motor routes without fallback', () async {
    final api = TripApi(MockClient((r) async => ok(directions(type: 'car'))));
    await expectLater(api.walk(green, fort.point), throwsA(isA<TripError>()));
  });
  testWidgets('Walk has two route preferences and no fuel controls', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 610);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      Maga(
        tiles: false,
        client: MockClient((r) async {
          expect(
            jsonDecode(r.url.queryParameters['json']!)['costing'],
            'pedestrian',
          );
          return ok(walk());
        }),
      ),
    );
    await t.pumpAndSettle();
    for (final name in [
      'Walk',
      'Directions',
      'Galle Face Green',
      'Choose another start',
      'Fort Railway Station',
    ]) {
      final target = find.text(name).first;
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }
    await t.tap(find.byTooltip('Route details'));
    await t.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(find.text('FUEL SAVER'), findsNothing);
    expect(find.textContaining('LKR'), findsNothing);
    expect(find.text('Walking route'), findsOneWidget);
  });
  testWidgets(
    'End, save, reopen, walk back, keep looking and confirm collection',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final store = SharedPreferencesAsync();
      final stream = StreamController<Position>.broadcast();
      addTearDown(stream.close);
      var here = green;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/geolocator'),
        (call) async => switch (call.method) {
          'isLocationServiceEnabled' => true,
          'checkPermission' => 2,
          'getCurrentPosition' => {
            'latitude': here.latitude,
            'longitude': here.longitude,
            'accuracy': 4.0,
            'timestamp': clock.now().millisecondsSinceEpoch,
          },
          _ => null,
        },
      );
      Future<void> launch() async {
        await t.pumpWidget(
          Maga(
            tiles: false,
            fixes: stream.stream,
            client: MockClient((r) async {
              if (r.url.path == '/route') {
                final q = jsonDecode(r.url.queryParameters['json']!);
                expect(q['costing'], 'pedestrian');
                expect(q['locations'].last['lat'], green.latitude);
                return ok(walk());
              }
              return ok({
                'code': 'Ok',
                'routes': [route(1100, 300)],
              });
            }),
          ),
        );
        await t.pumpAndSettle();
      }

      Future<void> tap(String text) async {
        final f = find.text(text).first;
        expect(f, findsOneWidget, reason: text);
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await launch();
      for (final name in [
        'Directions',
        'Fort Railway Station',
        'Start',
        'End',
        'Save location',
      ]) {
        await tap(name);
      }
      expect(find.text('Parking saved'), findsOneWidget);
      expect(jsonDecode((await store.getString('parking'))!)['xy'], [
        green.longitude,
        green.latitude,
      ]);
      await t.pump(const Duration(seconds: 5));
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      here = fort.point;
      await launch();
      await t.tap(find.byTooltip('Walk to vehicle'));
      await t.pumpAndSettle();
      expect(find.byType(VehicleBearing), findsOneWidget);
      stream.add(fix(green, clock.now()));
      await t.pumpAndSettle();
      await tap('Keep looking');
      expect(await store.getString('parking'), isNotNull);
      await t.tap(find.byType(VehicleBearing));
      await t.pumpAndSettle();
      await tap("I've found it");
      expect(await store.getString('parking'), isNull);
      expect(find.text('Trip summary'), findsOneWidget);
      expect(find.text('Save your parking location?'), findsNothing);
      final journal = Journal(store);
      await journal.read();
      expect(journal.trips.first.walking, true);
      expect(journal.trips.first.data['cost'], 0);
    },
  );
}
