import 'package:geolocator/geolocator.dart';

import 'motion.dart';

import 'package:latlong2/latlong.dart';

/// Integrate measured GPS speeds, independent of map snapping and replanning.
/// A pause or long gap is unobserved time, never a presumed stop.
class TripRecord {
  TripRecord(this.start);
  final DateTime start;
  final trace = <LatLng>[];
  LatLng? lastPoint;
  Position? lastPosition;
  DateTime? _last;
  double? _speed;
  double metres = 0;
  Duration stopped = Duration.zero, moving = Duration.zero;

  void breakTracking() {
    _last = null;
    _speed = null;
  }

  void record(Position p) {
    final kmh = speedKmh(p);
    final time = p.timestamp.isBefore(start) ? start : p.timestamp;
    final dt = _last == null ? null : time.difference(_last!);
    if (dt != null && dt <= Duration.zero) return;
    lastPosition = p;
    lastPoint = pointOf(p);
    if (trace.isEmpty || const Distance()(trace.last, lastPoint!) >= 15) {
      trace.add(lastPoint!);
    }
    final speed = kmh == null
        ? null
        : kmh == 0
        ? 0.0
        : p.speed;
    if (dt != null &&
        dt <= const Duration(seconds: 5) &&
        speed != null &&
        _speed != null) {
      if (speed == 0 && _speed == 0) {
        stopped += dt;
      } else {
        moving += dt;
        metres += (speed + _speed!) * 0.5 * dt.inMicroseconds / 1e6;
      }
    }
    _speed = speed;
    _last = time;
  }

  Duration elapsed(DateTime now) =>
      now.isAfter(start) ? now.difference(start) : Duration.zero;
}

String tripTime(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}
