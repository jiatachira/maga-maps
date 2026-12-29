import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maga/journey.dart';
import 'package:maga/travel_tools.dart';
import 'package:maga/trips.dart';

void main() {
  test(
    'glides cover a normal GPS interval and adapt to faster fixes and gaps',
    () {
      final cadence = FixCadence();
      int sample(int ms) =>
          cadence.next(DateTime.fromMillisecondsSinceEpoch(ms)).inMilliseconds;
      expect(sample(0), greaterThanOrEqualTo(1000));
      expect(sample(1000), inInclusiveRange(1000, 1050));
      expect(sample(1500), lessThan(850));
      expect(sample(2000), lessThan(660));
      expect(sample(12000), inInclusiveRange(1000, 1050));
      expect(sample(14400), 1800);
      expect(blendAngle(359, 1, .5), closeTo(0, .001));
    },
  );
  test('hold only small stopped jitter on route', () {
    bool hold(int? speed, double metres, {bool off = false}) =>
        holdMarker(kmh: speed, drift: metres, accuracy: 10, offRoute: off);
    expect(hold(0, 3), isTrue);
    expect(hold(0, 8), isFalse);
    expect(hold(0, 3, off: true), isFalse);
    expect(hold(null, 3), isFalse);
    expect(hold(3, 3), isFalse);
  });
  testWidgets('vehicle symbols remain upright as the direction changes', (
    tester,
  ) async {
    for (final (mode, glyph) in [
      (TravelMode.car, Icons.directions_car_rounded),
      (TravelMode.motorcycle, Icons.two_wheeler_rounded),
      (TravelMode.walk, Icons.directions_walk_rounded),
    ]) {
      await tester.pumpWidget(
        MaterialApp(home: Center(child: TravelMarker(mode, bearing: 90))),
      );
      expect(find.byIcon(glyph), findsOneWidget);
      expect(tester.getSize(find.byType(TravelMarker)), const Size.square(72));
      final pointer = find.descendant(
        of: find.byType(TravelMarker),
        matching: find.byType(Transform),
      );
      expect(
        tester.widget<Transform>(pointer).transform.entry(1, 0),
        closeTo(1, .001),
      );
      expect(
        find.descendant(of: pointer, matching: find.byIcon(glyph)),
        findsNothing,
      );
    }
  });
}
