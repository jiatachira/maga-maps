import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maga/assist.dart';
import 'package:maga/comparison.dart';
import 'package:maga/design.dart';
import 'package:maga/journey.dart';
import 'package:maga/trips.dart';

void main() {
  final start = DateTime.utc(2026, 12, 27);
  DateTime tick(int i) => start.add(Duration(seconds: i));
  const colombo = LatLng(6.92496, 79.84446);
  test(
    'Short shadows are ignored, sustained darkness gives one motor reminder',
    () {
      final a = DriveAssist();
      void light(int s, double lux) =>
          a.sensors({'lux': lux}, tick(s), false, true, false);
      light(0, 2);
      light(15, 70);
      light(18, 3);
      light(35, 4);
      expect(a.next(tick(35), false, {}), isNull);
      light(36, 1);
      expect(a.next(tick(36), true, {}), isNull);
      expect(a.next(tick(37), false, {})?.kind, Aid.lamps);
      light(45, 3);
      expect(a.next(tick(45), false, {}), isNull);
      light(46, 100);
      light(58, 100);
      expect(a.ambient.dark, false);
    },
  );
  test(
    'Sun clock uses coordinates and walking suppresses headlight prompts',
    () {
      expect(solarNight(tick(6 * 3600), colombo), false);
      expect(solarNight(tick(17 * 3600), colombo), true);
      final a = DriveAssist()..sensors({}, start, true, false, false);
      expect(a.next(start, false, {}), isNull);
    },
  );
  test('GPS takes priority over reminders, preferences filter, Eco and charging suppress battery', () {
    final a = DriveAssist();
    a.sensors(
      {'charging': false, 'percent': 13, 'thermal': 3},
      start,
      false,
      true,
      false,
    );
    a.add(const Tip(Aid.gps, 'GPS', 'Low'));
    expect(a.next(start, true, {})?.kind, Aid.gps);
    expect(a.next(start, false, {Aid.heat})?.action, ActionLink.eco);
    a.sensors({'charging': true, 'percent': 13}, start, false, true, false);
    expect(a.queue, isEmpty);
    a.sensors(
      {'charging': false, 'percent': 13, 'thermal': 4},
      start,
      false,
      true,
      true,
    );
    expect(a.queue, isEmpty);
  });
  test('Fuel warning needs profile and low estimated range', () {
    final a = DriveAssist()..range(85000, null);
    expect(a.queue, isEmpty);
    a.range(85000, 60000);
    expect(a.queue.single.action, ActionLink.fuel);
    a.range(50000, 60000);
    expect(a.queue, isEmpty);
  });
  test('A ten minute stop resets driving time and gaps are not counted', () {
    final a = DriveAssist();
    for (int i = 0; i <= 7199; i++) {
      a.movement(tick(i), 40);
    }
    expect(a.queue, isEmpty);
    a.movement(tick(7200), 35);
    expect(a.queue.single.kind, Aid.rest);
    a.movement(tick(8100), 35);
    expect(a.driven, Duration.zero);
    for (int i = 8101; i <= 8700; i++) {
      a.movement(tick(i), 0);
    }
    expect(a.queue, isEmpty);
  });
  test('Sharp bend excludes upcoming turns and straight roads', () {
    final road = Journey(
      Drive.fromDirections(230, 100, const [
        LatLng(6, 80),
        LatLng(6.001, 80),
        LatLng(6.001, 80.001),
      ], []),
    );
    expect(bendAhead(road, 0, 210)?.right, true);
    expect(bendAhead(road, 0, 110), isNull);
  });
  test(
    'Weather query uses rounded coordinates only and reports showers',
    () async {
      final client = MockClient((r) async {
        expect(r.url.queryParameters['latitude'], '6.92');
        expect(r.url.queryParameters['longitude'], '79.84');
        return http.Response(
          jsonEncode({
            'current': {'rain': 0, 'showers': 1},
          }),
          200,
        );
      });
      expect(await rainAt(client, colombo), true);
    },
  );
  test(
    'Summary displays cost and time differences and no price while walking',
    () {
      final a = Drive.fromDirections(10000, 720, const [
        colombo,
        LatLng(6.95, 79.85),
      ], []);
      final b = Drive.fromDirections(12000, 600, const [
        colombo,
        LatLng(6.94, 79.85),
      ], []);
      expect(
        deltaText(a, b, const Vehicle(), false),
        'Save LKR 60 · 2 min longer',
      );
      expect(deltaText(a, b, const Vehicle(), true), isNot(contains('LKR')));
      final c = Comparison([a, b], const Vehicle());
      expect(bubbleAnchors(c.lines).toSet(), hasLength(2));
    },
  );
  testWidgets('All assist cards lay out on a narrow display', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 560);
    addTearDown(t.view.reset);
    for (final kind in Aid.values) {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssistBanner(
              Tip(kind, kind.label, 'Route detail', action: ActionLink.eco),
              false,
              () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text(kind.label), findsOneWidget);
    }
  });
}
