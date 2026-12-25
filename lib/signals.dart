import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'signal_points.dart';

final routeSignals = RouteSignals();

typedef Signal = ({LatLng point, double along});

class RouteSignals {
  RouteSignals([List<LatLng> points = signalPoints])
    : _points = [...points]..sort((a, b) => a.latitude.compareTo(b.latitude));
  final List<LatLng> _points;
  final _cache = Expando<List<Signal>>();

  List<Signal> forPath(List<LatLng> path) => _cache[path] ??= match(path);

  // A narrow latitude band avoids scanning every light for every segment.
  int _lowerBound(double latitude) {
    int lo = 0, hi = _points.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_points[mid].latitude < latitude) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  List<Signal> match(List<LatLng> path) {
    const tolerance = 15.0;
    const pad = tolerance / 108000; // Conservative for Sri Lankan latitudes.
    final hits = <LatLng, ({double along, double gap})>{};
    double travelled = 0;
    for (int i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      final scale = 111320 * math.cos(a.latitude * math.pi / 180);
      final dx = (b.longitude - a.longitude) * scale,
          dy = (b.latitude - a.latitude) * 111320;
      final length = math.sqrt(dx * dx + dy * dy);
      if (length == 0) continue;
      final north = math.max(a.latitude, b.latitude) + pad;
      final west = math.min(a.longitude, b.longitude) - pad;
      final east = math.max(a.longitude, b.longitude) + pad;
      for (
        int j = _lowerBound(math.min(a.latitude, b.latitude) - pad);
        j < _points.length;
        j++
      ) {
        final point = _points[j];
        if (point.latitude > north) break;
        if (point.longitude < west || point.longitude > east) continue;
        final x = (point.longitude - a.longitude) * scale,
            y = (point.latitude - a.latitude) * 111320;
        final along = ((x * dx + y * dy) / length).clamp(0.0, length);
        final gap = math.sqrt(
          math.pow(x - dx * along / length, 2) +
              math.pow(y - dy * along / length, 2),
        );
        if (gap <= tolerance && gap < (hits[point]?.gap ?? double.infinity)) {
          hits[point] = (along: travelled + along, gap: gap);
        }
      }
      travelled += length;
    }
    final ordered = hits.entries.toList()
      ..sort((a, b) => a.value.along.compareTo(b.value.along));
    final result = <Signal>[];
    for (final hit in ordered) {
      // Multiple stop lines can represent one junction.
      if (result.isEmpty || hit.value.along - result.last.along > 40) {
        result.add((point: hit.key, along: hit.value.along));
      }
    }
    return result;
  }
}
