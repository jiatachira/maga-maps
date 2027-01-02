import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maga/main.dart';
import 'package:maga/live_routes.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/journey.dart';
import 'package:maga/trip_widgets.dart';

import 'package:maga/trips.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets(
    'Live navigation discovers a shortcut and keeps the active path until user selects it',
    (t) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final stream = StreamController<Position>.broadcast();
      addTearDown(stream.close);
      int requests = 0;
      LatLng? start, end, fork;
      Json fixture(List<LatLng> path, double duration, String name) {
        final metres = List.generate(
          path.length - 1,
          (i) => metresBetween(path[i], path[i + 1]),
        ).fold<double>(0, (a, b) => a + b);
        final points = [
          for (final p in path) [p.longitude, p.latitude],
        ];
        return {
          'distance': metres,
          'duration': duration,
          'geometry': {'coordinates': points},
          'legs': [
            {
              'steps': [
                {
                  'distance': metres,
                  'duration': duration,
                  'name': name,
                  'geometry': {'coordinates': points},
                  'maneuver': {'type': 'depart'},
                },
                {
                  'distance': 0,
                  'duration': 0,
                  'geometry': {
                    'coordinates': [points.last, points.last],
                  },
                  'maneuver': {'type': 'arrive'},
                },
              ],
            },
          ],
        };
      }

      final client = MockClient((r) async {
        if (r.url.host != TripApi.routeHost) return http.Response('{}', 503);
        requests++;
        final xy = r.url.path
            .split('/')
            .last
            .split(';')
            .map((v) => v.split(',').map(double.parse).toList())
            .toList();
        final from = LatLng(xy.first[1], xy.first[0]);
        start ??= from;
        end ??= LatLng(xy.last[1], xy.last[0]);
        fork ??= interpolate(start!, end!, .67);
        final active = fixture(
          [
            from,
            fork!,
            LatLng(fork!.latitude - .0018, fork!.longitude + .0020),
            end!,
          ],
          600,
          'Original road',
        );
        final shortcut = fixture([from, fork!, end!], 170, 'Shortcut');
        return http.Response(
          jsonEncode({
            'code': 'Ok',
            'routes': requests == 1 ? [active] : [shortcut],
          }),
          200,
        );
      });
      await t.pumpWidget(
        Maga(client: client, tiles: false, fixes: stream.stream),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await tap(find.byTooltip('Me'));
      await tap(find.text('Navigation settings'));
      await tap(find.text('Auto-start'));
      await tap(find.text('Save navigation settings'));
      for (final name in [
        'Directions',
        'Fort Railway Station',
        'Choose another start',
        'Galle Face Green',
      ]) {
        await tap(find.text(name));
      }
      expect(requests, 1);
      expect(stream.hasListener, true);
      final bearing = Journey.distance.bearing(start!, fork!);
      final prefix = metresBetween(start!, fork!);
      Future<void> send(int i) async {
        final p = interpolate(start!, fork!, i * 8 / prefix);
        stream.add(
          Position(
            latitude: p.latitude,
            longitude: p.longitude,
            accuracy: 3,
            altitude: 0,
            altitudeAccuracy: 0,
            speed: 8,
            speedAccuracy: .2,
            heading: bearing,
            headingAccuracy: 2,
            timestamp: clock.now(),
          ),
        );
        await t.pump();
        await t.pump(const Duration(seconds: 1));
      }

      for (int i = 0; i < 8; i++) {
        await send(i);
      }
      expect(find.text('End'), findsOneWidget);
      expect(find.byType(RouteOfferCard), findsNothing);
      for (int i = 8; i < 44; i++) {
        await send(i);
      }
      expect(requests, 2);
      expect(find.byType(RouteOfferCard), findsOneWidget);
      final suggestion = t.widget<RouteOfferCard>(find.byType(RouteOfferCard));
      expect(suggestion.offer.title, 'Faster route');
      expect(suggestion.offer.secondsDelta, lessThan(-60));
      expect(find.byType(RouteOfferBadge), findsOneWidget);
      final before = t.widget<TripProgress>(find.byType(TripProgress)).planned;
      await t.tap(find.byKey(const ValueKey('use-live-alternative')));
      await t.pump();
      expect(find.byType(RouteOfferCard), findsNothing);
      expect(
        t.widget<TripProgress>(find.byType(TripProgress)).planned,
        lessThan(before),
      );
      expect(find.text('End'), findsOneWidget);
      await tap(find.text('End'));
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Auto-start, pan, voice, heading, reroute and release on End', (
    t,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final calls = <MethodCall>[];
    const device = MethodChannel('lk.maga.maga/guidance');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    final stream = StreamController<Position>.broadcast();
    addTearDown(stream.close);
    int requests = 0;
    final client = MockClient((r) async {
      requests++;
      final coordinates = r.url.path
          .split('/')
          .last
          .split(';')
          .map((xy) => xy.split(',').map(double.parse).toList())
          .toList();
      final start = coordinates.first;
      final end = coordinates.last;
      final turn = [start[0] + .00055, start[1] + .00083];
      final segment = [start, turn, end];
      return http.Response(
        jsonEncode({
          'code': 'Ok',
          'routes': [
            {
              'distance': 1100,
              'duration': 300,
              'geometry': {'coordinates': segment},
              'legs': [
                {
                  'steps': [
                    {
                      'distance': 110,
                      'duration': 30,
                      'geometry': {
                        'coordinates': [start, turn],
                      },
                      'maneuver': {'type': 'depart'},
                    },
                    {
                      'distance': 990,
                      'duration': 270,
                      'geometry': {
                        'coordinates': [turn, end],
                      },
                      'maneuver': {
                        'type': 'roundabout',
                        'exit': 2,
                        'modifier': 'right',
                      },
                    },
                    {
                      'distance': 0,
                      'duration': 0,
                      'geometry': {
                        'coordinates': [end, end],
                      },
                      'maneuver': {'type': 'arrive'},
                    },
                  ],
                },
              ],
            },
          ],
        }),
        200,
      );
    });
    await t.pumpWidget(
      Maga(client: client, tiles: false, fixes: stream.stream),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f.first);
      await t.tap(f.first);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('Me'));
    await tap(find.text('Navigation settings'));
    expect(
      t.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
      false,
    );
    await tap(find.text('Auto-start'));
    // Isolate the existing deviation/retry test from optional shortcut requests.
    await tap(find.text('Live alternative routes'));
    await tap(find.text('Save navigation settings'));
    await tap(find.text('Directions'));
    await tap(find.text('Fort Railway Station'));
    await tap(find.text('Choose another start'));
    await tap(find.text('Galle Face Green'));
    await tap(find.byTooltip('Route details'));
    await tap(find.text('FUEL SAVER'));
    expect(stream.hasListener, true);
    expect(
      calls.where((c) => c.method == 'awake' && c.arguments == true),
      isEmpty,
    );
    Future<void> send(int i, {double offset = 0}) async {
      stream.add(
        Position(
          latitude: 6.92496 + 0.000033 * i,
          longitude: 79.84446 + 0.000022 * i + offset,
          accuracy: 3,
          altitude: 0,
          altitudeAccuracy: 0,
          speed: 4,
          speedAccuracy: 0.2,
          heading: 34,
          headingAccuracy: 2,
          timestamp: clock.now(),
        ),
      );
      await t.pump();
      if (i == 6 && offset == 0) {
        // Flush delivery of the asynchronous stream and start the frame clock.
        await t.pump();
        final camera = t
            .widget<FlutterMap>(find.byType(FlutterMap))
            .mapController!;
        final start = camera.camera.center.latitude;
        await t.pump(const Duration(milliseconds: 500));
        final halfway = camera.camera.center.latitude;
        await t.pump(const Duration(milliseconds: 400));
        final late = camera.camera.center.latitude;
        await t.pump(const Duration(milliseconds: 100));
        expect(halfway, greaterThan(start));
        expect(late, greaterThan(halfway));
        // Still moving after the old fixed 850 ms animation would have ended.
        expect(camera.camera.center.latitude, greaterThan(late));
      } else {
        await t.pump(const Duration(seconds: 1));
      }
    }

    for (int i = 0; i < 5; i++) {
      await send(i);
    }
    expect(find.text('End'), findsNothing);
    await send(5);
    await t.pumpAndSettle();
    expect(find.text('End'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
    expect(find.byType(TripProgress), findsOneWidget);
    expect(find.byKey(const ValueKey('next-turn-marker')), findsOneWidget);
    expect(find.byIcon(Icons.roundabout_left), findsNWidgets(2));
    expect(find.textContaining('take exit 2'), findsOneWidget);
    expect(find.text('km/h'), findsOneWidget);
    expect(find.textContaining('ETA'), findsOneWidget);
    expect(find.textContaining('FUEL SAVER'), findsOneWidget);
    expect(find.byKey(const ValueKey('vehicle-heading')), findsOneWidget);
    expect(calls.any((c) => c.method == 'say'), true);
    expect(calls.lastWhere((c) => c.method == 'awake').arguments, true);
    stream.addError(TimeoutException('temporary GPS outage'));
    await t.pump();
    expect(stream.hasListener, false);
    await t.pump(const Duration(seconds: 1));
    expect(stream.hasListener, true);
    expect(find.text('End'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    expect(find.text('–'), findsOneWidget);
    await t.drag(find.byType(FlutterMap), const Offset(-40, 20));
    await t.pumpAndSettle();
    expect(find.text('Re-center'), findsOneWidget);
    await t.pump(const Duration(seconds: 10));
    expect(find.text('Re-center'), findsNothing);
    final map = t.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
    expect(map.camera.rotation.abs(), greaterThan(1));
    await tap(find.byTooltip('North up'));
    expect(map.camera.rotation, closeTo(0, 0.01));
    await t.drag(find.byType(FlutterMap), const Offset(-40, 20));
    await t.pumpAndSettle();
    await tap(find.text('Re-center'));
    await tap(find.byTooltip('Mute'));
    expect(find.byTooltip('Unmute'), findsOneWidget);
    // A kilometre jump is ignored. A sustained real departure prompts a fresh route.
    await send(6);
    await t.pump(const Duration(milliseconds: 700));
    expect(
      t.widget<TripProgress>(find.byType(TripProgress)).done,
      greaterThan(0),
    );
    expect(
      t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      greaterThan(0),
    );
    await send(6, offset: 0.01);
    expect(requests, 1);
    for (int i = 7; i < 25; i++) {
      await send(i, offset: (i - 6) * 0.00008);
    }
    await t.pumpAndSettle();
    expect(requests, 2);
    expect(find.textContaining('FUEL SAVER'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(stream.hasListener, false);
    expect(calls.lastWhere((c) => c.method == 'awake').arguments, false);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(stream.hasListener, true);
    expect(calls.lastWhere((c) => c.method == 'awake').arguments, true);
    await tap(find.text('End'));
    expect(find.text('Trip summary'), findsOneWidget);
    expect(find.text('Stopped time'), findsOneWidget);
    expect(find.text('Moving time'), findsOneWidget);
    expect(find.text('Total time'), findsOneWidget);
    expect(find.text('Save your parking location?'), findsOneWidget);
    await tap(find.text('Not now'));
    expect(stream.hasListener, false);
    expect(calls.lastWhere((c) => c.method == 'awake').arguments, false);
    expect(find.byType(ChoiceChip), findsNWidgets(4));
    expect(
      t.widget<ChoiceChip>(find.byKey(const ValueKey(Preference.eco))).selected,
      true,
    );
  });
}
