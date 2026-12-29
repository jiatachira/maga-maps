import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'trips.dart';

double followZoom(int? kmh, double toTurn) {
  final cruise = (17.0 - (kmh ?? 0) / 45).clamp(14.6, 17.0);
  return cruise + (18.0 - cruise) * (1 - toTurn / 300).clamp(0.0, 1.0);
}

double blendAngle(double from, double to, double t) =>
    (from + ((to - from + 180) % 360 - 180) * t) % 360;

LatLng interpolate(LatLng a, LatLng b, double t) => LatLng(
  a.latitude + (b.latitude - a.latitude) * t,
  a.longitude + (b.longitude - a.longitude) * t,
);

typedef TracePoint = ({LatLng point, int edge, double bearing});

// Indexed once per selected road. Both preview and live guidance use its
// actual vertices, including bends between successive GPS samples.
class Journey {
  Journey(this.drive) {
    for (final p in drive.path) {
      if (points.isNotEmpty && points.last == p) continue;
      offsets.add(points.isEmpty ? 0 : offsets.last + distance(points.last, p));
      points.add(p);
    }
    double sum = 0;
    for (final step in drive.steps) {
      sum += step.metres;
      stepEnds.add(sum);
    }
  }
  static const distance = Distance(roundResult: false);
  final Drive drive;
  final points = <LatLng>[];
  final offsets = <double>[], stepEnds = <double>[];
  double get length => offsets.last;

  int _index(List<double> values, double target) {
    int lo = 0, hi = values.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (values[mid] <= target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  TracePoint at(double metres) {
    if (points.length == 1) return (point: points.first, edge: 0, bearing: 0.0);
    final i = _index(offsets, metres.clamp(0.0, length));
    final a = points[i - 1], b = points[i];
    final t = ((metres - offsets[i - 1]) / (offsets[i] - offsets[i - 1])).clamp(
      0.0,
      1.0,
    );
    return (
      point: interpolate(a, b, t),
      edge: i,
      bearing: distance.bearing(a, b),
    );
  }

  // Resolve overlapping outbound and return roads using leg-aware progress.
  double project(Progress p) {
    final expected = (1 - p.left / drive.metres).clamp(0.0, 1.0) * length;
    double best = double.infinity, result = expected;
    final scale = 111320 * math.cos(p.snapped.latitude * math.pi / 180);
    for (int i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final x = (a.longitude - p.snapped.longitude) * scale,
          y = (a.latitude - p.snapped.latitude) * 111320;
      final dx = (b.longitude - a.longitude) * scale,
          dy = (b.latitude - a.latitude) * 111320;
      final t = (-(x * dx + y * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0);
      final along = offsets[i - 1] + (offsets[i] - offsets[i - 1]) * t;
      final gap = math.sqrt(math.pow(x + t * dx, 2) + math.pow(y + t * dy, 2));
      final cost = gap + (along - expected).abs() * .003;
      if (cost < best) {
        best = cost;
        result = along;
      }
    }
    return result;
  }

  Progress simulate(double fraction) {
    final pos = at(length * fraction);
    final m = stepEnds.last * fraction;
    final i = _index(stepEnds, m);
    final next = drive.steps[math.min(i + 1, drive.steps.length - 1)];
    return Progress(
      0,
      drive.metres * (1 - fraction),
      drive.seconds * (1 - fraction),
      math.max(0, stepEnds[i] - m),
      next,
      pos.point,
      pos.bearing,
    );
  }
}

/// Match the display animation to the GPS cadence without extrapolating.
class FixCadence {
  DateTime? _last;
  double _interval = 1000;
  Duration next(DateTime time) {
    final elapsed = _last == null ? 0 : time.difference(_last!).inMilliseconds;
    _last = time;
    if (elapsed <= 0 || elapsed > 2500) {
      _interval = 1000;
    } else {
      _interval += (elapsed - _interval) * .55;
    }
    return Duration(milliseconds: (_interval.round() + 32).clamp(250, 1800));
  }
}

bool holdMarker({
  required int? kmh,
  required double drift,
  required double accuracy,
  required bool offRoute,
}) => kmh == 0 && !offRoute && drift <= accuracy.clamp(2, 7);
