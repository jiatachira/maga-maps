import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'comparison.dart';
import 'journey.dart';
import 'trips.dart';

class RouteSplit {
  const RouteSplit(
    this.current,
    this.other,
    this.metres,
    this.point,
    this.direction,
    this.alternative,
  );
  final RoadLine current, other;
  final double metres;
  final LatLng point;
  final String direction, alternative;

  // Compare complete plans with the same origin, stops and destination.
  // The shared prefix cancels out. Never compare partial GPS progress to a full plan.
  (String, String) savings(Vehicle vehicle, {bool walking = false}) {
    final a = current.drive, b = other.drive;
    final seconds = b.seconds - a.seconds;
    final price = walking
        ? 0.0
        : (b.fuel(vehicle) - a.fuel(vehicle)) * vehicle.price;
    String label(int sign) {
      final minutes = (seconds * sign / 60).round(),
          cost = (price * sign).round();
      if (minutes > 0 && cost > 0) return 'Save $minutes min + Rs. $cost';
      if (minutes > 0) return 'Save $minutes min';
      if (cost > 0) return 'Save Rs. $cost';
      final delta = (b.metres - a.metres) * sign;
      if (delta >= 15) return '${distanceLabel(delta)} shorter';
      return durationLabel(sign == 1 ? a.seconds : b.seconds);
    }

    return (label(1), label(-1));
  }

  String title(double travelled) =>
      'Route splits in ${distanceLabel(math.max(0, metres - travelled))}';

  static RouteSplit? compare(RoadLine selected, RoadLine candidate) {
    final a = selected.drive, b = candidate.drive;
    if (a.geometryId == b.geometryId ||
        a.path.length < 2 ||
        b.path.length < 2) {
      return null;
    }
    final first = Journey(a), second = Journey(b);
    final length = math.min(first.length, second.length);
    if (length < 125 ||
        metresBetween(a.path.first, b.path.first) > 8 ||
        metresBetween(a.path.last, b.path.last) > 45) {
      return null;
    }
    // Compare distance along both polylines, not the indexes of their vertices.
    // A shared junction must precede sustained separation on the first branch.
    double gap(double m) =>
        Journey.distance(first.at(m).point, second.at(m).point);
    double at = 0;
    for (double m = 10; m < length - 40; m += 10) {
      if (gap(m) > 10) {
        at = m;
        break;
      }
    }
    if (at < 60 || gap(at + 20) < 17 || gap(at + 40) < 24) return null;
    // Refine to the last common vertex, including a straight-through branch
    // whose geometry provider may have omitted the junction vertex.
    double fork = -1;
    for (final path in [first, second]) {
      for (final d in path.offsets) {
        if (d >= at) break;
        if (d > fork && d >= at - 40 && gap(d) <= 4) fork = d;
      }
    }
    if (fork < 55) return null;
    final p = first.at(fork).point;
    for (final route in [a, b]) {
      for (final s in route.steps) {
        if ((s.circleEntry || s.circleExit || s.modifier.contains('uturn')) &&
            s.path.isNotEmpty &&
            metresBetween(s.path.first, p) < 55) {
          return null;
        }
      }
    }
    final approach = Journey.distance.bearing(first.at(fork - 30).point, p);
    double turn(Journey j, double run) =>
        (Journey.distance.bearing(j.at(fork).point, j.at(fork + run).point) -
                approach +
                540) %
            360 -
        180;
    String? side(double angle) {
      if (angle.abs() > 145) return null;
      if (angle.abs() <= 13) return 'Straight';
      if (angle.abs() < 21) return null;
      return angle < 0 ? 'Left' : 'Right';
    }

    final x = side(turn(first, 30)), y = side(turn(second, 30));
    if (x == null ||
        y == null ||
        x == y ||
        x != side(turn(first, 18)) ||
        y != side(turn(second, 18))) {
      return null;
    }
    return RouteSplit(selected, candidate, fork, p, x, y);
  }
}

class SplitPanel extends StatelessWidget {
  const SplitPanel(
    this.split,
    this.vehicle,
    this.walking,
    this.pick, {
    super.key,
  });
  final RouteSplit split;
  final Vehicle vehicle;
  final bool walking;
  final ValueChanged<RoadLine> pick;
  @override
  Widget build(BuildContext context) {
    final values = split.savings(vehicle, walking: walking);
    final colors = Theme.of(context).colorScheme;
    Widget branch(String name, String value, RoadLine road) {
      final selected = road == split.current;
      return Expanded(
        child: Material(
          color: selected ? colors.primaryContainer : colors.surfaceContainer,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: selected ? null : () => pick(road),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        name == 'Straight'
                            ? Icons.straight
                            : name == 'Left'
                            ? Icons.turn_left
                            : Icons.turn_right,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          name,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      if (selected)
                        Icon(
                          Icons.check_circle,
                          color: colors.primary,
                          size: 16,
                        ),
                    ],
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final left = branch(split.direction, values.$1, split.current),
        right = branch(split.alternative, values.$2, split.other);
    final reverse = split.direction == 'Right' || split.alternative == 'Left';
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            split.title(0),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              reverse ? right : left,
              const SizedBox(width: 6),
              reverse ? left : right,
            ],
          ),
        ],
      ),
    );
  }
}
