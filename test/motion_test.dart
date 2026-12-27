import 'package:flutter/material.dart';
import 'package:maga/trip_record.dart';
import 'package:maga/panels.dart' show turnIcon;
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/motion.dart';
import 'package:maga/trips.dart';

final base = DateTime.utc(2026);
Position fix(
  int second, {
  double speed = 4,
  double? metres,
  double accuracy = 4,
}) => Position(
  latitude: 6.9 + (metres ?? second * 4) / 111320,
  longitude: 79.9,
  timestamp: base.add(Duration(seconds: second)),
  accuracy: accuracy,
  altitude: 0,
  altitudeAccuracy: 1,
  heading: 0,
  headingAccuracy: 1,
  speed: speed,
  speedAccuracy: 0.5,
);
void main() {
  test('Stationary jitter stays at zero and missing samples are not stops', () {
    final record = TripRecord(base);
    for (var i = 0; i <= 10; i++) {
      final p = fix(i, speed: i.isEven ? .33 : 0);
      expect(speedKmh(p), 0);
      record.record(p);
    }
    expect(record.metres, 0);
    expect(record.stopped.inSeconds, 10);
    record.breakTracking();
    for (var i = 12; i <= 22; i++) {
      record.record(fix(i, speed: 10));
    }
    record.record(fix(60, speed: 0));
    expect(record.moving.inSeconds, 10);
    expect(record.metres, 100);
    expect(record.stopped.inSeconds, 10);
    expect(
      tripTime(record.elapsed(base.add(const Duration(seconds: 60)))),
      '00:01:00',
    );
  });
  test('Roundabouts enter left, preserve the exit and do not reverse real right turns', () {
    LegStep step(String type) => LegStep({
      'distance': 50,
      'duration': 9,
      'name': 'Fort Road',
      'geometry': {
        'coordinates': [
          [79.9, 6.9],
          [79.91, 6.91],
        ],
      },
      'maneuver': {'type': type, 'modifier': 'right', 'exit': 3},
    });
    for (final kind in ['roundabout', 'rotary', 'roundabout turn']) {
      final s = step(kind);
      expect(turnIcon(s), Icons.roundabout_left);
      final spoken = VoiceCues().update(
        Progress(0, 200, 10, 40, s, s.path.first, 0),
      );
      expect(spoken, contains('left and take exit 3 onto Fort Road'));
    }
    expect(turnIcon(step('turn')), Icons.turn_right);
    expect(turnIcon(step('exit rotary')), Icons.turn_slight_left);
  });

  test('Night map uses local 18:00 and 06:00 boundaries', () {
    for (final hour in [0, 5, 6, 17, 18, 23]) {
      expect(
        nightAt(DateTime(2026, 12, 1, hour)),
        [0, 5, 18, 23].contains(hour),
      );
    }
  });
  test('GPS speeds use km/h and reject unavailable readings', () {
    expect(speedKmh(fix(0, speed: 10)), 36);
    expect(speedKmh(fix(0, speed: 0)), 0);
    for (final s in [-1.0, double.nan, 80.0]) {
      expect(speedKmh(fix(0, speed: s)), isNull);
    }
  });
  test('Smart can trade a few seconds for a route with fewer signals', () {
    final first = Drive.fromDirections(120, 20, const [
      LatLng(6.8489777, 79.924),
      LatLng(6.8489777, 79.925),
    ], []);
    final other = Drive.fromDirections(125, 24, const [
      LatLng(6.839, 79.924),
      LatLng(6.839, 79.925),
    ], []);
    expect(preferred([first, other], Preference.smart, const Vehicle()), 1);
    expect(preferred([first, other], Preference.quick, const Vehicle()), 0);
  });

  test('Five continuous seconds strictly above 10 km/h', () {
    final f = MotionFilter();
    for (int i = 0; i <= 5; i++) {
      final p = fix(i);
      expect(f.accept(p, p.timestamp), true);
      expect(f.ready, i == 5);
    }
    final p = fix(6, speed: 10 / 3.6);
    f.accept(p, p.timestamp);
    expect(f.ready, false);
  });
  test('Stale fixes, isolated jumps, gaps and stationary drift do not start guidance', () {
    final f = MotionFilter();
    for (final p in [
      fix(0),
      fix(1),
      fix(2),
      fix(3),
      fix(4),
      fix(5, metres: 800),
      fix(6),
      fix(7, accuracy: 45),
      fix(8),
      fix(12),
      fix(13),
    ]) {
      final accepted = f.accept(p, p.timestamp);
      if ([5, 7].contains(p.timestamp.second)) expect(accepted, false);
      expect(f.ready, false);
    }
    expect(f.accept(fix(14), fix(21).timestamp), false);
    f.reset();
    for (int i = 0; i < 8; i++) {
      final p = fix(i, metres: 1);
      f.accept(p, p.timestamp);
      expect(f.ready, false);
    }
  });
  test('Rerouting waits for sustained deviation then backs off', () {
    final d = Deviation();
    for (final i in [0, 1, 2, 3, 4, 5, 6, 7, 8]) {
      expect(d.shouldReplan(i != 2, fix(i).timestamp), i == 6);
    }
  });
  test(
    'Accept a resampled path or partial start but reject a different road',
    () {
      const a = LatLng(6.9, 79.9),
          b = LatLng(6.91, 79.9),
          c = LatLng(6.92, 79.9);
      expect(matchesPlannedPath([a, b, c], [a, c]), true);
      expect(matchesPlannedPath([a, b, c], [b, c]), true);
      expect(
        matchesPlannedPath([a, b, c], [a, const LatLng(6.91, 79.902), c]),
        false,
      );
      expect(matchesPlannedPath([a, b, c], [c, a]), false);
      expect(matchesPlannedPath([a, b, c], []), false);
    },
  );
  test('Announce a turn once per approach stage', () {
    final v = VoiceCues();
    final step = LegStep.fromDirections(
      metres: 100,
      seconds: 10,
      road: '',
      type: 'turn',
      modifier: 'left',
      path: [],
      instruction: 'Turn left',
    );
    Progress at(double d) =>
        Progress(2, 800, 70, d, step, const LatLng(0, 0), 90);
    expect(v.update(at(420)), contains('Turn left'));
    expect(v.update(at(390)), null);
    expect(v.update(at(250)), contains('250 metres'));
    expect(v.update(at(200)), null);
    expect(v.update(at(45)), contains('Turn left'));
  });
}
