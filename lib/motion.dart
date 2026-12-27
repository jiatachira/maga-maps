import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'trips.dart';

LatLng pointOf(Position p) => LatLng(p.latitude, p.longitude);

bool nightAt(DateTime local) => local.hour >= 18 || local.hour < 6;

int? speedKmh(Position? fix) {
  if (fix == null ||
      !fix.speed.isFinite ||
      fix.speed < 0 ||
      fix.speed > 75 ||
      !fix.speedAccuracy.isFinite ||
      fix.speedAccuracy < 0 ||
      fix.speedAccuracy > 2) {
    return null;
  }
  // Suppress walking-scale sensor drift when stopped (including 1 km/h).
  return fix.speed < 0.55 ? 0 : (fix.speed * 3.6).round();
}

/// Validate a stream by fix timestamps, never by time spent waiting for GPS.
class MotionFilter {
  Position? _last, _start;
  double _travelled = 0;
  bool ready = false;

  void reset() {
    _last = null;
    _resetRun();
  }

  void _resetRun() {
    _start = null;
    _travelled = 0;
    ready = false;
  }

  bool accept(Position p, DateTime now) {
    final age = now.difference(p.timestamp).inMilliseconds;
    if (age > 3000 ||
        age < -1000 ||
        !p.accuracy.isFinite ||
        p.accuracy <= 0 ||
        p.accuracy > 25 ||
        !p.latitude.isFinite ||
        !p.longitude.isFinite ||
        p.latitude.abs() > 90 ||
        p.longitude.abs() > 180) {
      _resetRun();
      return false;
    }
    final prev = _last;
    double moved = 0;
    if (prev != null) {
      final dt = p.timestamp.difference(prev.timestamp).inMilliseconds / 1000;
      if (dt <= 0) return false;
      if (dt > 2.5) _resetRun();
      moved = metresBetween(pointOf(prev), pointOf(p));
      final speed = math.max(prev.speed, p.speed).clamp(0, 75);
      if (dt < 12 &&
          (moved > 75 * dt + 10 ||
              moved >
                  speed * dt * 1.6 +
                      math.max(15, p.accuracy + prev.accuracy))) {
        _resetRun();
        return false;
      }
    }
    _last = p;
    if (!p.speed.isFinite ||
        p.speed <= 10 / 3.6 ||
        p.speed > 75 ||
        !p.speedAccuracy.isFinite ||
        p.speedAccuracy > 2 ||
        p.speedAccuracy < 0) {
      _resetRun();
      return true;
    }
    if (_start == null) {
      _start = p;
    } else {
      _travelled += moved;
    }
    final first = _start!;
    ready =
        p.timestamp.difference(first.timestamp).inMilliseconds >= 5000 &&
        _travelled >= 12 &&
        metresBetween(pointOf(first), pointOf(p)) >= 10;
    return true;
  }
}

/// Require sustained deviation and rate-limit retries on poor connections.
class Deviation {
  DateTime? _first, _last, _requested;
  bool shouldReplan(bool offRoute, DateTime time) {
    if (!offRoute) {
      _first = null;
      _last = null;
      return false;
    }
    if (_last == null || time.difference(_last!).inMilliseconds > 3000) {
      _first = time;
    }
    _last = time;
    if (time.difference(_first!).inSeconds < 3 ||
        (_requested != null && time.difference(_requested!).inSeconds < 15)) {
      return false;
    }
    _requested = time;
    return true;
  }
}

class VoiceCues {
  LegStep? _next;
  int _stage = 0;
  String? update(Progress progress) {
    if (progress.offRoute || progress.arrived) return null;
    if (_next != progress.next) {
      _next = progress.next;
      _stage = 0;
    }
    final stage = progress.toTurn <= (progress.walking ? 15 : 55)
        ? 3
        : progress.toTurn <= (progress.walking ? 70 : 300)
        ? 2
        : 1;
    if (stage <= _stage) return null;
    _stage = stage;
    final distance = progress.toTurn >= 1000
        ? '${(progress.toTurn / 1000).toStringAsFixed(1)} kilometres'
        : '${progress.toTurn.round()} metres';
    return progress.toTurn < 15
        ? progress.next.instruction
        : 'In $distance, ${progress.next.instruction}';
  }
}

/// A successful token request can still resolve to a different road. Walk the
/// two paths in order, allowing for resampling and a start already on the road.
bool matchesPlannedPath(List<LatLng> plan, List<LatLng> resolved) {
  if (plan.length < 2 ||
      resolved.length < 2 ||
      metresBetween(plan.last, resolved.last) > 45) {
    return false;
  }
  List<LatLng> samples(List<LatLng> path) {
    final result = <LatLng>[path.first];
    for (int i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      final n = math.max(1, (metresBetween(a, b) / 15).ceil());
      for (int j = 1; j <= n; j++) {
        result.add(
          LatLng(
            a.latitude + (b.latitude - a.latitude) * j / n,
            a.longitude + (b.longitude - a.longitude) * j / n,
          ),
        );
      }
    }
    return result;
  }

  final a = samples(plan), b = samples(resolved);
  int i = 0, j = 0;
  double gap = double.infinity;
  for (int k = 0; k < a.length; k++) {
    final d = metresBetween(a[k], b.first);
    if (d < gap) {
      gap = d;
      i = k;
    }
    if (gap <= 5) break;
  }
  while (i < a.length - 1 || j < b.length - 1) {
    if (metresBetween(a[i], b[j]) > 35) return false;
    final u = i + 1 < a.length
        ? metresBetween(a[i + 1], b[j])
        : double.infinity;
    final v = j + 1 < b.length
        ? metresBetween(a[i], b[j + 1])
        : double.infinity;
    final both = i + 1 < a.length && j + 1 < b.length
        ? metresBetween(a[i + 1], b[j + 1])
        : double.infinity;
    if (both <= u && both <= v) {
      i++;
      j++;
    } else if (u < v) {
      i++;
    } else {
      j++;
    }
  }
  return true;
}
