import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/catalog.dart';
import 'package:maga/garage.dart';
import 'package:maga/logbook.dart';
import 'package:maga/travel_tools.dart';
import 'package:maga/trips.dart';
import 'package:maga/road_report.dart';

void main() {
  const home = LatLng(6.9, 79.9);
  const office = Place('Office', LatLng(6.97, 79.92));
  const vehicle = Vehicle(kmpl: 10, price: 300);
  const car = Profile('a', 'Test', false, 'Petrol', 40, 3, vehicle);
  TripLog commute(int day, {bool arrived = true}) => TripLog({
    'time': DateTime(2026, 1, day, 8, 30).toIso8601String(),
    'seconds': 1800,
    'end': office.toJson(),
    'path': [
      [79.9, 6.9],
      [79.92, arrived ? 6.97 : 6.92],
    ],
    'km': 10.0,
    'cost': 300.0,
    'bike': false,
    'walk': false,
  });
  test('Same time, mode, location and two separate arrival days required', () {
    final now = DateTime(2026, 1, 7, 8);
    final history = [commute(5), commute(6)];
    final choice = suggestDestination(history, home, now, TravelMode.car);
    expect(choice?.end.name, 'Office');
    expect(choice?.seconds, 1800);
    expect(
      suggestDestination([commute(5), commute(5)], home, now, TravelMode.car),
      isNull,
    );
    expect(
      suggestDestination(
        [commute(5), commute(6, arrived: false)],
        home,
        now,
        TravelMode.car,
      ),
      isNull,
    );
    expect(
      suggestDestination(history, home, now, TravelMode.motorcycle),
      isNull,
    );
    expect(
      suggestDestination(history, office.point, now, TravelMode.car),
      isNull,
    );
    expect(
      suggestDestination(
        history,
        home,
        DateTime(2026, 1, 7, 19),
        TravelMode.car,
      ),
      isNull,
    );
  });
  test('Estimated litres and refill cost exclude reserve', () {
    final plan = FuelPlan(car, 5.5);
    expect(plan.shortage, 2.5);
    expect(plan.cost, 750);
    expect(plan.remaining, 0);
    expect(FuelPlan(car, 1).remaining, 2);
  });
  test('Road report separates unclassified and conflicting sections', () {
    const a = LatLng(6.9, 79.9),
        b = LatLng(6.901, 79.9),
        c = LatLng(6.902, 79.9),
        d = LatLng(6.903, 79.9);
    final report = RoadReport.measure(
      [a, b, c, d],
      {roadKey(a): 1 | 4 | 32, roadKey(b): 1 | 4 | 32, roadKey(c): 2 | 8 | 16},
      [b],
    );
    expect(report.percent(report.main), '33%');
    expect(report.percent(report.paved), '33%');
    expect(report.narrow, 0);
    expect(report.unpaved, 0);
    expect(report.crossings, 1);
    expect(report.percent(report.total - report.paved - report.unpaved), '67%');
  });
  test('Packaged road data decodes and counts rail crossings', () {
    final crossings = File('assets/crossings.txt').readAsStringSync();
    final first = crossings
        .split('\n')
        .first
        .split(',')
        .map(double.parse)
        .toList();
    final report = decodeRoads(
      [LatLng(first[0], first[1]), LatLng(first[0] + .001, first[1])],
      File('assets/roads.gz').readAsBytesSync(),
      crossings,
    );
    expect(report.crossings, greaterThanOrEqualTo(1));
  });
  test('Nearby groups filter before limiting results', () {
    final data = PlaceIndex(
      '6.901\t79.90\tcafe\tCafe\t\t\t\t\n6.902\t79.9\tbakery\tBread\t\t\t\t\n6.903\t79.9\tbank\tBank\t\t\t\t\n',
    );
    expect(data.around(home, 4000, kind: 'cafe|bakery').map((p) => p.name), [
      'Cafe',
      'Bread',
    ]);
  });
  testWidgets('Small fuel card opens station search and tank editor', (
    t,
  ) async {
    int actions = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 280,
              child: FuelCard(
                FuelPlan(car, 6),
                () => actions++,
                () => actions++,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Fuel stop recommended'), findsOneWidget);
    await t.tap(find.text('Find fuel'));
    await t.tap(find.text('Update tank'));
    expect(actions, 2);
  });
}
