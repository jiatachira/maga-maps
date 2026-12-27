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

class TravelMarker extends StatelessWidget {
  const TravelMarker(this.mode, {super.key});
  final TravelMode mode;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(46), painter: _Vehicle(mode));
}

class _Vehicle extends CustomPainter {
  const _Vehicle(this.mode);
  final TravelMode mode;
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 46, size.height / 46);
    final paint = Paint()..isAntiAlias = true;
    void box(double x, double y, double w, double h, double r, Color color) {
      c.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
        paint
          ..color = color
          ..style = PaintingStyle.fill,
      );
    }

    const blue = Color(0xff1960ed),
        ink = Color(0xff112c58),
        glass = Color(0xff94dfff);
    final path = Path()
      ..moveTo(23, 0)
      ..lineTo(31, 9)
      ..lineTo(15, 9)
      ..close();
    c.drawShadow(path, Colors.black, 3, false);
    c.drawPath(path, paint..color = blue);
    if (mode == TravelMode.walk) {
      c.drawCircle(const Offset(23, 24), 14, paint..color = Colors.white);
      c.drawCircle(const Offset(23, 24), 11, paint..color = blue);
    } else {
      final bike = mode == TravelMode.motorcycle;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTRB(bike ? 13 : 10, 8, bike ? 33 : 36, 45),
        const Radius.circular(10),
      );
      c.drawShadow(Path()..addRRect(rect), Colors.black, 5, false);
      c.drawRRect(rect, paint..color = Colors.white);
      if (bike) {
        box(20, 10, 6, 33, 3, ink);
        box(11, 16, 24, 4, 2, ink);
        box(15, 14, 16, 22, 8, blue);
        box(17, 22, 12, 13, 6, ink);
        box(18, 16, 10, 5, 3, glass);
        box(20, 37, 6, 3, 1, Colors.red);
      } else {
        box(12, 10, 22, 33, 8, blue);
        box(13, 17, 20, 21, 5, ink);
        box(14, 18, 18, 7, 3, glass);
        box(15, 24, 16, 9, 3, const Color(0xff438fff));
        box(16, 34, 14, 3, 1, glass);
        for (final x in [14.0, 27.0]) {
          box(x, 12, 5, 3, 1, Colors.white);
          box(x, 38, 5, 3, 1, const Color(0xffff6d67));
        }
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Vehicle old) => old.mode != mode;
}
