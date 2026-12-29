import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import 'garage.dart';
import 'logbook.dart';
import 'trips.dart';

typedef Suggestion = ({
  Place end,
  int count,
  double km,
  double seconds,
  double cost,
});
Suggestion? suggestDestination(
  List<TripLog> trips,
  LatLng here,
  DateTime now,
  TravelMode mode,
) {
  final groups = <List<TripLog>>[];
  for (final t in trips.take(120)) {
    if (t.walking != (mode == TravelMode.walk) ||
        !t.walking && t.bike != (mode == TravelMode.motorcycle)) {
      continue;
    }
    final seconds = (t.data['seconds'] as num?)?.toInt() ?? 0;
    final start = t.date.subtract(Duration(seconds: seconds));
    final age = now.difference(start);
    if (age.isNegative ||
        age.inDays > 60 ||
        seconds < 60 ||
        t.end.name == 'Parked vehicle') {
      continue;
    }
    final gap = ((start.hour - now.hour) * 60 + start.minute - now.minute)
        .abs();
    if (math.min(gap, 1440 - gap) > 90 ||
        (start.weekday > 5) != (now.weekday > 5)) {
      continue;
    }
    final path = t.data['path'] as List?;
    if (path == null ||
        path.length < 2 ||
        metresBetween(here, coordinate(path.first)) > 800 ||
        metresBetween(coordinate(path.last), t.end.point) > 200 ||
        metresBetween(t.end.point, here) < 400) {
      continue;
    }
    final group = groups
        .where((g) => metresBetween(g.first.end.point, t.end.point) < 100)
        .firstOrNull;
    if (group == null) {
      groups.add([t]);
    } else {
      group.add(t);
    }
  }
  groups.removeWhere(
    (g) => g.map((t) => DateUtils.dateOnly(t.date)).toSet().length < 2,
  );
  if (groups.isEmpty) return null;
  final best = groups.reduce((a, b) => a.length >= b.length ? a : b);

  double average(String k) =>
      best.fold<double>(0, (v, t) => v + (t.data[k] as num).toDouble()) /
      best.length;
  return (
    end: best.first.end,
    count: best.length,
    km: average('km'),
    seconds: average('seconds'),
    cost: average('cost'),
  );
}

class FuelPlan {
  FuelPlan(this.profile, this.needed);
  final Profile profile;
  final double needed;
  double get shortage => math.max(0, needed - profile.left);
  double get remaining => math.max(0, profile.left - needed);
  bool get low => remaining < profile.tank * .1;
  int get cost => (shortage * profile.engine.price).ceil();
}

class FuelCard extends StatelessWidget {
  const FuelCard(this.plan, this.find, this.edit, {super.key});
  final FuelPlan plan;
  final VoidCallback find, edit;
  @override
  Widget build(BuildContext context) {
    final p = plan.profile;
    final c = Theme.of(context).colorScheme;
    final short = plan.shortage > 0;
    final color = short ? c.error : c.primary;
    final title = short
        ? 'Fuel stop recommended'
        : plan.low
        ? 'Low arrival fuel'
        : 'Estimated fuel at arrival';
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.local_gas_station_rounded, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(color: color, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (p.left / p.tank).clamp(0, 1),
            color: color,
            minHeight: 6,
            borderRadius: BorderRadius.circular(6),
          ),
          const SizedBox(height: 8),
          Text(
            '${p.left.toStringAsFixed(2)} L in tank · ~${p.range.floor()} km range\n${plan.needed.toStringAsFixed(2)} L needed for this route',
          ),
          Text(
            short
                ? 'Short by ~${((plan.shortage * 100).ceil() / 100).toStringAsFixed(2)} L · LKR ${plan.cost} before reserve'
                : '~${plan.remaining.toStringAsFixed(2)} L left on arrival',
          ),
          if (plan.needed > p.tank)
            const Text('This trip exceeds a full tank. Plan refuelling stops.'),
          Wrap(
            spacing: 6,
            children: [
              TextButton(onPressed: find, child: const Text('Find fuel')),
              TextButton(onPressed: edit, child: const Text('Update tank')),
            ],
          ),
        ],
      ),
    );
  }
}

/// Keep the silhouette upright. Only the pointer rotates relative to the screen.
class TravelMarker extends StatelessWidget {
  const TravelMarker(this.mode, {super.key, this.bearing = 0});
  final TravelMode mode;
  final double bearing;
  @override
  Widget build(BuildContext context) {
    final (glyph, color, label) = switch (mode) {
      TravelMode.car => (
        Icons.directions_car_rounded,
        const Color(0xff104acc),
        'Car',
      ),
      TravelMode.motorcycle => (
        Icons.two_wheeler_rounded,
        const Color(0xff00665f),
        'Motorcycle',
      ),
      TravelMode.walk => (
        Icons.directions_walk_rounded,
        const Color(0xff6334ac),
        'Walking',
      ),
    };
    return SizedBox.square(
      dimension: 72,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.rotate(
            angle: bearing * math.pi / 180,
            child: CustomPaint(
              size: const Size.square(72),
              painter: _Pointer(color),
            ),
          ),
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x55081938),
                  blurRadius: 5,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Icon(
              glyph,
              size: mode == TravelMode.motorcycle ? 33 : 29,
              color: Colors.white,
              semanticLabel: label,
            ),
          ),
        ],
      ),
    );
  }
}

class _Pointer extends CustomPainter {
  const _Pointer(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final arrow = Path()
      ..moveTo(36, 2)
      ..lineTo(48, 20)
      ..lineTo(24, 20)
      ..close();
    canvas.drawShadow(arrow, Colors.black, 3, false);
    canvas.drawPath(
      arrow,
      Paint()
        ..color = Colors.white
        ..strokeWidth = 4
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );
    canvas.drawPath(arrow, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Pointer old) => old.color != color;
}
