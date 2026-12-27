import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/comparison.dart';
import 'package:maga/trips.dart';
import 'package:maga/route_split.dart';
import 'package:maga/assist.dart';

void main() {
  const origin = LatLng(6.9, 79.9),
      fork = LatLng(6.938, 79.9),
      goal = LatLng(6.98, 79.9);
  const middle = LatLng(6.92, 79.9);
  RoadLine route(
    List<LatLng> path, {
    double seconds = 600,
    double length = 13000,
  }) => RoadLine(Drive.fromDirections(length, seconds, path, []), []);
  final right = route(const [origin, middle, fork, LatLng(6.947, 79.91), goal]);
  final left = route(
    const [origin, fork, LatLng(6.949, 79.89), goal],
    seconds: 1020,
    length: 9600,
  );
  const vehicle = Vehicle(kmpl: 12, price: 300);
  test('Shared prefix with unequal sampling and rejoin gives correct branch, time and price', () {
    final s = RouteSplit.compare(right, left)!;
    expect(s.title(0), 'Route splits in 4.2 km');
    expect(s.title(1000), 'Route splits in 3.2 km');
    expect(s.direction, 'Right');
    expect(s.alternative, 'Left');
    expect(s.savings(vehicle), ('Save 7 min', 'Save Rs. 85'));
    expect(s.savings(vehicle, walking: true).$2, isNot(contains('Rs.')));
    expect(RouteSplit.compare(left, right)!.savings(vehicle), (
      'Save Rs. 85',
      'Save 7 min',
    ));
  });
  test('Does not invent a fork for identical paths, immediate divergence or a short GPS wobble', () {
    expect(RouteSplit.compare(right, right), isNull);
    expect(
      RouteSplit.compare(
        right,
        route(const [origin, LatLng(6.93, 79.92), goal]),
      ),
      isNull,
    );
    final a = route(const [
      origin,
      fork,
      LatLng(6.9381, 79.90008),
      LatLng(6.9382, 79.9),
      goal,
    ]);
    expect(RouteSplit.compare(a, route(const [origin, goal])), isNull);
  });
  test('Straight through path can omit the junction vertex', () {
    final s = RouteSplit.compare(route(const [origin, goal]), left)!;
    expect(s.direction, 'Straight');
    expect(s.alternative, 'Left');
  });
  test('Split prompt respects turn suppression and user setting', () {
    const t = Tip(Aid.split, 'Route splits', 'Left');
    final assist = DriveAssist()..add(t);
    expect(assist.next(DateTime(2026), true, {}), isNull);
    expect(assist.next(DateTime(2026), false, {Aid.split}), isNull);
  });
  testWidgets(
    'Both savings fit a small screen and only a tap selects the alternate',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 600);
      addTearDown(t.view.reset);
      RoadLine? selected;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SplitPanel(
              RouteSplit.compare(right, left)!,
              vehicle,
              false,
              (r) => selected = r,
            ),
          ),
        ),
      );
      expect(find.text('Route splits in 4.2 km'), findsOneWidget);
      expect(find.text('Save 7 min'), findsOneWidget);
      expect(selected, isNull);
      await t.tap(find.text('Save Rs. 85'));
      expect(selected, left);
    },
  );
}
