import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/signals.dart';

void main() {
  test(
    'signals along a route are grouped, filtered and ordered from start',
    () {
      const a = LatLng(6.9, 79.8), b = LatLng(6.9, 79.81);
      const first = LatLng(6.90005, 79.802), last = LatLng(6.9, 79.809);
      final index = RouteSignals([
        last,
        first,
        const LatLng(6.9, 79.8022),
        const LatLng(6.90020, 79.805),
        const LatLng(6.9, 79.811),
      ]);
      final hits = index.match([a, a, b]);
      expect(hits.map((e) => e.point), [first, last]);
      expect(hits.first.along, closeTo(221, 2));
      expect(index.match([b, a]).first.point, last);
      expect(index.match([a, const LatLng(6.92, 79.8)]), isEmpty);
      expect(index.match([a, a]), isEmpty);
    },
  );
  test('mapped Maharagama signal is picked up from a segment crossing it', () {
    final hits = RouteSignals().match(const [
      LatLng(6.8489777, 79.924),
      LatLng(6.8489777, 79.925),
    ]);
    expect(hits.single.point, const LatLng(6.8489777, 79.9244676));
  });
}
