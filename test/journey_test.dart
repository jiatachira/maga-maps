import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/main.dart';
import 'package:maga/journey.dart';
import 'package:maga/trips.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Json directions(List<List<double>> points) {
  return {
    'distance': 1000 * (points.length - 1),
    'duration': 100 * (points.length - 1),
    'geometry': {'coordinates': points},
    'legs': [
      for (int i = 1; i < points.length; i++)
        {
          'steps': [
            {
              'distance': 1000,
              'duration': 100,
              'geometry': {
                'coordinates': [points[i - 1], points[i]],
              },
              'maneuver': {'type': 'depart'},
            },
            {
              'distance': 0,
              'duration': 0,
              'geometry': {
                'coordinates': [points[i]],
              },
              'maneuver': {'type': 'arrive'},
            },
          ],
        },
    ],
  };
}

void main() {
  test('Camera zoom reacts to speed and upcoming turns and takes short arc across north', () {
    expect(followZoom(90, 900), lessThan(followZoom(20, 900)));
    expect(followZoom(90, 30), greaterThan(followZoom(90, 900)));
    expect(blendAngle(350, 10, .5), closeTo(0, .01));
  });

  test('Preview follows bends and matching stays on the active leg of a round trip', () {
    final route = Drive(
      directions([
        [80, 7],
        [80.01, 7],
        [80.01, 7.01],
      ]),
    );
    final road = Journey(route);
    expect(road.at(road.length * .25).point.latitude, closeTo(7, 0.0001));
    expect(road.at(road.length * .75).point.longitude, closeTo(80.01, 0.0001));
    expect(road.simulate(1).left, 0);
    expect(road.simulate(0).left, 2000);
    final round = Drive(
      directions([
        [80, 7],
        [80.01, 7],
        [80, 7],
      ]),
    );
    final trace = Journey(round);
    const here = LatLng(7, 80.005);
    final out = round.matchLeg(here, 0), back = round.matchLeg(here, 1);
    expect(out.left, greaterThan(back.left + 990));
    expect(trace.project(out), lessThan(trace.length * .3));
    expect(trace.project(back), greaterThan(trace.length * .7));
    expect(round.matchLeg(const LatLng(7, 80), 0).arrived, false);
    expect(round.matchLeg(const LatLng(7, 80), 1).arrived, true);
  });

  testWidgets('Multi-stop route, offline simulation, pause, replay and exit', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 760);
    addTearDown(t.view.reset);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final requests = <List<List<double>>>[];
    final client = MockClient((r) async {
      final points = r.url.path
          .split('/')
          .last
          .split(';')
          .map((p) => p.split(',').map(double.parse).toList())
          .toList();
      requests.add(points);
      return http.Response(
        jsonEncode({
          'code': 'Ok',
          'routes': [directions(points)],
        }),
        200,
      );
    });
    await t.pumpWidget(Maga(tiles: false, client: client));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final f = find.text(label).first;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    for (final name in [
      'Directions',
      'Fort Railway Station',
      'Choose another start',
      'Galle Face Green',
    ]) {
      await tap(name);
    }
    await t.tap(find.byTooltip('Route details'));
    await t.pumpAndSettle();
    for (final name in ['Add stop', 'Independence Square']) {
      await tap(name);
    }
    expect(requests.last.length, 3);
    expect(requests.last[1], [79.8682, 6.9044]);
    expect(find.byTooltip('Remove stop 1'), findsOneWidget);
    final preview = find.text('Preview');
    await t.ensureVisible(preview);
    await t.pumpAndSettle();
    await t.tap(preview);
    await t.pump();
    await t.pump(const Duration(seconds: 4));
    expect(find.byTooltip('Pause preview'), findsOneWidget);
    expect(find.text('km/h'), findsNothing);
    expect(find.byType(PolylineLayer), findsNWidgets(2));
    final layers = t.widgetList<PolylineLayer>(find.byType(PolylineLayer));
    expect(layers.first.polylines.first.color, const Color(0xff87939e));
    expect(
      layers.first.polylines.first.points.last,
      layers.last.polylines.first.points.first,
    );
    await t.tap(find.byTooltip('Pause preview'));
    await t.pumpAndSettle();
    final at = t.widget<Slider>(find.byType(Slider)).value;
    await t.pump(const Duration(seconds: 2));
    expect(t.widget<Slider>(find.byType(Slider)).value, at);
    await t.tap(find.byType(Slider));
    await t.pumpAndSettle();
    expect(t.widget<Slider>(find.byType(Slider)).value, closeTo(.5, .03));
    await t.tap(find.byTooltip('Play preview'));
    await t.pump();
    await t.pump(const Duration(seconds: 160));
    expect(find.text('Preview complete'), findsOneWidget);
    await t.tap(find.byTooltip('Replay preview'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Pause preview'), findsOneWidget);
    await t.tap(find.text('Exit'));
    await t.pumpAndSettle();
    expect(find.text('SMART ROUTE'), findsOneWidget);
    expect(requests, hasLength(2));
    await tap('Add stop');
    await tap('Bandaranaike International Airport');
    expect(requests.last, hasLength(4));
    final move = find.byTooltip('Move stop 2 up');
    await t.ensureVisible(move);
    await t.pumpAndSettle();
    await t.tap(move);
    await t.pumpAndSettle();
    expect(requests.last[1], [79.8841, 7.1808]);
    expect(requests.last[2], [79.8682, 6.9044]);
    await t.ensureVisible(find.byTooltip('Remove stop 2'));
    await t.tap(find.byTooltip('Remove stop 2'));
    await t.pumpAndSettle();
    expect(requests.last, hasLength(3));
    await t.ensureVisible(find.byTooltip('Remove stop 1'));
    await t.tap(find.byTooltip('Remove stop 1'));
    await t.pumpAndSettle();
    expect(requests.last.length, 2);
  });
}
