import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:maga/along.dart';
import 'package:maga/logbook.dart';
import 'package:maga/garage.dart';
import 'package:maga/road_help.dart';
import 'package:maga/main.dart';
import 'package:maga/journey.dart';
import 'package:maga/trips.dart';
import 'package:maga/trip_record.dart';

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  const origin = LatLng(6.90, 79.9);
  const goal = Place('Station', LatLng(6.96, 79.9));
  test(
    'Match only a single aligned metric speed limit, never a crossing road',
    () {
      Map road(String limit) => {
        'tags': {'maxspeed': limit},
        'geometry': [
          {'lat': 6.89, 'lon': 79.9},
          {'lat': 6.91, 'lon': 79.9},
        ],
      };
      expect(mappedLimit([road('50')], origin, 0), 50);
      expect(mappedLimit([road('50')], origin, 90), isNull);
      expect(mappedLimit([road('50')], const LatLng(6.90, 79.901), 0), isNull);
      expect(mappedLimit([road('30 mph')], origin, 0), isNull);
      expect(mappedLimit([road('60'), road('80')], origin, 0), isNull);
      expect(mappedLimit([], origin, 0), isNull);
      final alerts = SpeedAlerts();
      final now = DateTime(2026);
      expect(alerts.check(40, 49, now), false);
      expect(alerts.check(40, 50, now.add(const Duration(seconds: 1))), true);
      expect(alerts.check(40, 50, now.add(const Duration(seconds: 2))), false);
      expect(alerts.check(null, 80, now), false);
    },
  );
  test(
    'Along-route search excludes places behind and distant from the road',
    () {
      final d = Drive.fromDirections(6600, 400, [origin, goal.point], []);
      final found = along(Journey(d), 1800, const [
        Place('Past', origin),
        Place('Away', LatLng(6.93, 79.95)),
        Place('Fuel', LatLng(6.93, 79.9001)),
      ], 5800);
      expect(found.single.place.name, 'Fuel');
      expect(found.single.ahead, closeTo(1530, 40));
    },
  );
  test(
    'Trip history includes stops, fuel, idle and path and supports deletion',
    () async {
      final store = SharedPreferencesAsync();
      final journal = Journal(store);
      final record = TripRecord(DateTime(2026))
        ..metres = 10000
        ..moving = const Duration(minutes: 30)
        ..stopped = const Duration(minutes: 30);
      record.trace.addAll([origin, goal.point]);
      journal.trips.add(
        TripLog.capture(
          record,
          DateTime(2026, 1, 1, 1),
          goal,
          [const Place('Stop', origin)],
          true,
          'Bike 1',
          const Vehicle(kmpl: 20, idle: .2, price: 300),
        ),
      );
      await journal.write();
      await journal.park({
        'xy': [79.9, 6.9],
        'slot': 'B5',
        'photo': 'abc',
      });
      final read = Journal(store);
      await read.read();
      expect(read.trips.single.data['cost'], closeTo(180, .01));
      expect(read.trips.single.points.last, goal.point);
      expect(read.trips.single.stops.single.name, 'Stop');
      expect(read.trips.single.bike, true);
      expect(read.parking!['slot'], 'B5');
      read.trips.clear();
      await read.write();
      await read.park(null);
      final last = Journal(store);
      await last.read();
      expect(last.trips, isEmpty);
      expect(last.parking, isNull);
    },
  );
  testWidgets(
    'Lane choices and following manoeuvre use supplied intersections',
    (t) async {
      final turn = LegStep({
        'distance': 80,
        'duration': 12,
        'name': 'Market Street',
        'geometry': {
          'coordinates': [
            [79.9, 6.9],
            [79.91, 6.91],
          ],
        },
        'maneuver': {'type': 'turn', 'modifier': 'left'},
        'intersections': [
          {
            'lanes': [
              {
                'valid': true,
                'indications': ['left', 'straight'],
              },
              {
                'valid': false,
                'indications': ['right'],
              },
            ],
          },
        ],
      });
      final exit = LegStep.fromDirections(
        metres: 100,
        seconds: 20,
        road: 'Park',
        type: 'turn',
        modifier: 'right',
        path: [goal.point],
        instruction: 'Turn right onto Park',
      );
      final route = Drive.fromDirections(
        200,
        60,
        [origin, goal.point],
        [turn, exit],
      );
      expect(turn.lanes.first.valid, true);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoadHelp(Progress(0, 100, 80, 50, turn, origin, 20), route),
          ),
        ),
      );
      expect(find.byIcon(Icons.turn_left), findsOneWidget);
      expect(find.textContaining('Turn right onto Park'), findsOneWidget);
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SpeedBadge(65, 50, true))),
      );
      expect(find.text('Slow down'), findsOneWidget);
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: SpeedBadge(65, 50, false))),
      );
      expect(find.text('Slow down'), findsNothing);
    },
  );
  testWidgets('New vehicle saves and restores its selected profile', (t) async {
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f.first);
      await t.tap(f.first);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('Trip tools'));
    await tap(find.text('My vehicles'));
    await tap(find.text('Add vehicle'));
    await t.enterText(find.byType(TextFormField).first, 'Wagon R');
    await tap(find.text('Use profile'));
    expect(find.byType(Garage), findsOneWidget);
    await tap(find.text('Save vehicles'));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(const Maga(tiles: false));
    await t.pumpAndSettle();
    expect(find.textContaining('Wagon R'), findsOneWidget);
    await tap(find.byTooltip('Trip tools'));
    await tap(find.text('Trip history'));
    expect(find.textContaining('0 trips'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(find.byTooltip('Trip tools'));
    await tap(find.text('Find my vehicle'));
    expect(find.text('Park here using GPS'), findsOneWidget);
  });
}
