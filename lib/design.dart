import 'package:flutter_map/flutter_map.dart' show MapCamera;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'comparison.dart';
import 'journey.dart';
import 'trips.dart';
import 'signals.dart';

String deltaText(Drive selected, Drive other, Vehicle vehicle, bool walk) {
  final time = ((selected.seconds - other.seconds) / 60).round();
  final cost = ((selected.fuel(vehicle) - other.fuel(vehicle)) * vehicle.price)
      .round();
  final dist = selected.metres - other.metres;
  final bits = [
    if (!walk && cost != 0) cost < 0 ? 'Save LKR ${-cost}' : 'LKR $cost more',
    if (time != 0) time < 0 ? '${-time} min faster' : '$time min longer',
    if ((walk || time == 0 || cost == 0) && dist.abs() > 20)
      '${distanceLabel(dist.abs())} ${dist < 0 ? "shorter" : "farther"}',
  ];
  return bits.isEmpty ? 'Similar estimates' : bits.join(' · ');
}

List<(IconData, String)> merits(
  List<RoadLine> lines,
  RoadLine current,
  bool walk,
) {
  final d = current.drive;
  bool best(num Function(Drive) score) =>
      lines.length > 1 &&
      lines.every((l) => score(l.drive) >= score(d)) &&
      lines.any((l) => score(l.drive) > score(d));
  return [
    if (!walk && current.categories.contains(Preference.smart))
      (Icons.auto_awesome, 'Recommended'),
    if (current.categories.contains(Preference.quick) || best((r) => r.seconds))
      (Icons.bolt, 'Fastest'),
    if (current.categories.contains(Preference.short) || best((r) => r.metres))
      (Icons.route, 'Shortest'),
    if (!walk && current.categories.contains(Preference.eco))
      (Icons.eco, 'Fuel saver'),
    if (best((r) => r.turns)) (Icons.turn_slight_right, 'Fewer turns'),
    if (!walk && best((r) => routeSignals.forPath(r.path).length))
      (Icons.traffic, 'Fewer mapped lights'),
    if (d.warnings.any((w) => w.toLowerCase().contains('narrow')))
      (Icons.warning_amber, 'Narrow roads'),
  ];
}

/// Prefer a distinctive part of each path and avoid both endpoints.
List<LatLng> bubbleAnchors(List<RoadLine> lines) {
  final paths = [for (final l in lines) Journey(l.drive)];
  final probes = [
    for (final j in paths)
      [for (int i = 0; i <= 24; i++) j.at(j.length * i / 24).point],
  ];
  final result = <LatLng>[];
  for (final (index, path) in probes.indexed) {
    double best = -1;
    var anchor = path[12];
    for (int i = 5; i <= 19; i++) {
      final p = path[i];
      double sep = paths[index].length;
      for (int j = 0; j < paths.length; j++) {
        if (j == index) continue;
        for (final q in probes[j]) {
          sep = math.min(sep, metresBetween(p, q));
        }
      }
      final clearance = [
        path.first,
        path.last,
        ...result,
      ].map((q) => metresBetween(p, q)).reduce(math.min);
      final score = math.min(sep, clearance) + clearance * .4;
      if (score > best) {
        best = score;
        anchor = p;
      }
    }
    result.add(anchor);
  }
  return result;
}

class RouteBubble extends StatelessWidget {
  const RouteBubble(this.line, this.active, this.tap, {super.key});
  final RoadLine line;
  final bool active;
  final VoidCallback tap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    label: line.name,
    child: Center(
      child: GestureDetector(
        onTap: tap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: active
                ? const Color(0xff215fe7)
                : Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active
                  ? Colors.white
                  : Theme.of(context).colorScheme.outlineVariant,
              width: 1.5,
            ),
            boxShadow: const [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 9,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              durationLabel(line.drive.seconds),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : null,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class RouteOverview extends StatelessWidget {
  const RouteOverview(
    this.lines,
    this.current,
    this.vehicle,
    this.walk,
    this.previous,
    this.select, {
    super.key,
  });
  final List<RoadLine> lines;
  final RoadLine current;
  final Vehicle vehicle;
  final bool walk;
  final RoadLine? previous;
  final ValueChanged<RoadLine> select;
  @override
  Widget build(BuildContext context) {
    final d = current.drive;
    final cost = d.fuel(vehicle) * vehicle.price;
    final scheme = Theme.of(context).colorScheme;
    final valid =
        previous != null && previous != current && lines.contains(previous);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                current.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (lines.length > 1)
              Row(
                children: [
                  for (final l in lines)
                    GestureDetector(
                      onTap: () => select(l),
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 240),
                          height: 7,
                          width: l == current ? 21 : 7,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            color: l == current
                                ? scheme.primary
                                : scheme.outlineVariant,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 5),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!walk) ...[
              Icon(
                Icons.local_gas_station_outlined,
                size: 17,
                color: scheme.primary,
              ),
              Text(
                ' ${d.fuel(vehicle).toStringAsFixed(2)} L   ·   ',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              TweenAnimationBuilder<double>(
                tween: Tween(end: cost),
                duration: const Duration(milliseconds: 320),
                builder: (_, v, _) => Text(
                  'LKR ${v.round()}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ] else
              const Text('Walking route'),
          ],
        ),
        const SizedBox(height: 9),
        Wrap(
          spacing: 6,
          runSpacing: 5,
          children: [
            for (final item in merits(lines, current, walk))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(item.$1, size: 14, color: scheme.primary),
                    const SizedBox(width: 4),
                    Text(
                      item.$2,
                      style: TextStyle(
                        color: scheme.primary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (valid)
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(
              '${deltaText(d, previous!.drive, vehicle, walk)} vs route ${previous!.number}',
              style: TextStyle(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
      ],
    );
  }
}

class LoadingRoad extends StatelessWidget {
  const LoadingRoad({super.key});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final w in [.8, .52])
        FractionallySizedBox(
          widthFactor: w,
          child: Container(
            height: 12,
            margin: const EdgeInsets.only(top: 9),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(9),
            ),
          ),
        ),
    ],
  );
}

/// Route anchors stay fixed in geographic space. Move colliding labels in
/// screen space, with a short leader back to the actual route.
class BubbleLayer extends StatelessWidget {
  const BubbleLayer(
    this.points,
    this.lines,
    this.active,
    this.onTap, {
    super.key,
    required this.top,
  });
  final List<LatLng> points;
  final List<RoadLine> lines;
  final RoadLine active;
  final double top;
  final ValueChanged<RoadLine> onTap;
  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final size = camera.nonRotatedSize;
    final used = <Rect>[];
    final children = <Widget>[];
    for (final i in [
      lines.indexOf(active),
      for (int j = 0; j < lines.length; j++)
        if (lines[j] != active) j,
    ]) {
      final p = camera.latLngToScreenOffset(points[i]);
      if (!(Offset.zero & size).contains(p)) continue;
      final blocked = Rect.fromLTWH(
        size.width - 80,
        size.height - 145,
        80,
        145,
      );
      final candidates = [
        Offset.zero,
        for (double d in [44, 88, 132]) ...[
          Offset(0, -d),
          Offset(0, d),
          Offset(-d, 0),
          Offset(d, 0),
          Offset(-d, -44),
          Offset(d, 44),
          Offset(d, -44),
          Offset(-d, 44),
        ],
      ];
      for (final delta in candidates) {
        final center = p + delta;
        final box = Rect.fromCenter(center: center, width: 90, height: 44);
        if (box.left < 1 ||
            box.top < top ||
            box.right > size.width - 1 ||
            box.bottom > size.height - 24 ||
            used.any(box.overlaps) ||
            blocked.overlaps(box)) {
          continue;
        }
        used.add(box);
        final selected = lines[i] == active;
        if (delta.distance > 0) {
          children.insert(
            0,
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _Leader(p, center, selected)),
              ),
            ),
          );
        }
        children.add(
          Positioned.fromRect(
            rect: box,
            child: RouteBubble(
              lines[i],
              selected,
              () => onTap(lines[i]),
              key: ValueKey('time-$i'),
            ),
          ),
        );
        break;
      }
    }
    return Stack(fit: StackFit.expand, children: children);
  }
}

class _Leader extends CustomPainter {
  const _Leader(this.start, this.end, this.selected);
  final Offset start, end;
  final bool selected;
  @override
  void paint(Canvas c, Size size) {
    final p = Paint()
      ..strokeWidth = 1.9
      ..color = selected ? const Color(0xff3478f6) : const Color(0xff839abb);
    c.drawLine(start, end, p);
    c.drawCircle(start, 3.5, p);
  }

  @override
  bool shouldRepaint(_Leader old) =>
      old.start != start || old.end != end || old.selected != selected;
}
