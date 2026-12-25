import 'dart:convert';

import 'package:flutter/material.dart';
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
    expect(find.text('FASTEST'), findsOneWidget);
    // The tile layer must receive the fitted route viewport after the panel resize.
    expect(lastViewport?.zoom, map.camera.zoom);
    expect(lastViewport?.center, map.camera.center);
    expect(find.text('LKR 360'), findsOneWidget);
    await tap(find.text('SHORTEST'));
    expect(find.textContaining('1.00 L'), findsNWidgets(2));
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
  testWidgets('Fuel settings persist when the planner is reopened', (t) async {
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('Fuel settings'));
    await t.enterText(find.byType(TextFormField).last, '351.50');
    await tap(find.text('Save settings'));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    await tap(find.byTooltip('Fuel settings'));
    expect(find.text('351.5'), findsOneWidget);
  });
}
