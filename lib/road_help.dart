import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'trips.dart';
import 'panels.dart';

/// Only explicit, unconditional metric limits on a road matching the route.
int? mappedLimit(List ways, LatLng point, double bearing) {
  final matches = <int>{};
  const distance = Distance(roundResult: false);
  for (final w in ways) {
    final tags = w['tags'] as Map?;
    if (tags == null ||
        tags.keys.any((k) => k.toString().startsWith('maxspeed:'))) {
      continue;
    }
    final value = int.tryParse(
      (tags['maxspeed'] ?? '').toString().replaceFirst(RegExp(r'\s*km/h$'), ''),
    );
    if (value == null || value < 5 || value > 150) continue;
    final coords = w['geometry'] as List? ?? [];
    for (int i = 1; i < coords.length; i++) {
      LatLng at(int n) =>
          LatLng(coords[n]['lat'].toDouble(), coords[n]['lon'].toDouble());
      final a = at(i - 1), b = at(i);
      final len = distance(a, b);
      if (len < 1) continue;
      final direction = distance.bearing(a, b);
      final diff = ((direction - bearing + 180) % 360 - 180).abs();
      if (diff > 18 && (diff < 162 || tags['oneway'] == 'yes')) continue;
      final angle = (distance.bearing(a, point) - direction) * math.pi / 180;
      final gap = distance(a, point);
      final projected = gap * math.cos(angle);
      if (projected >= -1 &&
          projected <= len + 1 &&
          gap * math.sin(angle).abs() < 7) {
        matches.add(value);
        break;
      }
    }
  }
  return matches.length == 1 ? matches.first : null;
}

class SpeedAlerts {
  int? previous;
  DateTime? warned;
  bool check(int? limit, int? speed, DateTime now) {
    if (limit == null || speed == null || speed <= limit) {
      previous = null;
      return false;
    }
    final sustained = previous == limit;
    previous = limit;
    if (!sustained ||
        (warned != null &&
            now.difference(warned!) < const Duration(seconds: 30))) {
      return false;
    }
    warned = now;
    return true;
  }
}

class SpeedBadge extends StatelessWidget {
  const SpeedBadge(this.speed, this.limit, this.alert, {super.key});
  final int? speed, limit;
  final bool alert;
  @override
  Widget build(BuildContext context) {
    final over = alert && speed != null && limit != null && speed! > limit!;
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        color: over
            ? const Color(0xffbd253a)
            : Theme.of(context).colorScheme.surface,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  speed?.toString() ?? '–',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    height: 1,
                    fontSize: 26,
                    color: over ? Colors.white : null,
                  ),
                ),
                Text(
                  'km/h',
                  style: TextStyle(
                    fontSize: 11,
                    color: over ? Colors.white : null,
                  ),
                ),
                if (over)
                  const Text(
                    'Slow down',
                    style: TextStyle(color: Colors.white, fontSize: 11),
                  ),
              ],
            ),
            if (limit != null) ...[
              const SizedBox(width: 8),
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  border: Border.all(width: 4, color: Colors.red),
                ),
                child: Text(
                  '$limit',
                  semanticsLabel: 'Mapped limit $limit kilometres per hour',
                  style: const TextStyle(
                    fontSize: 17,
                    color: Colors.black,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

IconData laneIcon(String direction) {
  if (direction.contains('uturn')) return Icons.u_turn_right;
  if (direction.contains('left')) return Icons.turn_left;
  if (direction.contains('right')) return Icons.turn_right;
  return direction == 'straight' ? Icons.straight : Icons.horizontal_rule;
}

class RoadHelp extends StatelessWidget {
  const RoadHelp(this.p, this.drive, {super.key});
  final Progress p;
  final Drive drive;
  @override
  Widget build(BuildContext context) {
    final i = drive.steps.indexOf(p.next);
    final following = i >= 0 && i + 1 < drive.steps.length
        ? drive.steps[i + 1]
        : null;
    final next = p.next;
    if (p.offRoute || p.arrived || next.type == 'arrive') {
      return const SizedBox.shrink();
    }
    final lanes = p.toTurn <= 450
        ? next.lanes
        : const <({List<String> arrows, bool valid})>[];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (next.circleEntry && next.exit != null)
          Text(
            'EXIT ${next.exit}',
            style: const TextStyle(
              color: Color(0xff7ef5ce),
              fontSize: 17,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
            ),
          ),
        if (lanes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  for (final (i, lane) in lanes.indexed)
                    Semantics(
                      label: 'Lane ${i + 1}: ${lane.arrows.join(" or ")}',
                      selected: lane.valid,
                      child: Container(
                        margin: const EdgeInsets.only(right: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: lane.valid
                              ? const Color(0xff83f0c8)
                              : Colors.white12,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Row(
                          children: [
                            for (final a in lane.arrows)
                              Icon(
                                laneIcon(a),
                                size: 23,
                                color: lane.valid
                                    ? const Color(0xff0c3241)
                                    : Colors.white60,
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (following != null &&
            following.type != 'depart' &&
            !following.circleExit)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                const Text(
                  'Then  ',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                Icon(
                  turnIcon(following),
                  size: 19,
                  color: const Color(0xffa7ceff),
                ),
                Expanded(
                  child: Text(
                    '  ${distanceLabel(next.metres)} · ${following.instruction}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class CircleGuide extends CustomPainter {
  CircleGuide(this.drive, this.step);
  final Drive drive;
  final LegStep step;
  double? course(List<LatLng> path, bool end) {
    if (path.length < 2) return null;
    final origin = end ? path.last : path.first;
    for (final p in end ? path.reversed : path) {
      if (metresBetween(origin, p) > 3) {
        return end
            ? const Distance().bearing(p, origin)
            : const Distance().bearing(origin, p);
      }
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final i = drive.steps.indexOf(step), steps = drive.steps;
    final approach = i > 0 ? course(steps[i - 1].path, true) : null;
    final out = i >= 0 && i + 1 < steps.length && steps[i + 1].circleExit
        ? course(steps[i + 1].path, false)
        : course(step.path, true);
    final center = size.center(Offset.zero);
    final radius = size.width * .26;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = Colors.white24;
    canvas.drawCircle(center, radius, pen);
    if (approach == null || out == null) return;
    final sign = step.entersLeft ? 1 : -1;
    final start = math.pi / 2;
    final sweep =
        sign * ((180 + sign * (out - approach)) % 360) * math.pi / 180;
    pen.color = const Color(0xff84f3c8);
    canvas.drawLine(
      Offset(center.dx, size.height - 3),
      center + Offset(0, radius),
      pen,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      start,
      sweep,
      false,
      pen,
    );
    final a = start + sweep;
    final direction = a;
    final base = center + Offset.fromDirection(a, radius);
    final tip = base + Offset.fromDirection(direction, size.width * .18);
    canvas.drawLine(base, tip, pen);
    for (final delta in [-.65, .65]) {
      canvas.drawLine(
        tip,
        tip - Offset.fromDirection(direction + delta, 8),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(CircleGuide old) => step != old.step || drive != old.drive;
}
