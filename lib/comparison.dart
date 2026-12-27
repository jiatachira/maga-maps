import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:latlong2/latlong.dart';

import 'trips.dart';

extension CategoryStyle on Preference {
  String get label => switch (this) {
    Preference.quick => 'FASTEST',
    Preference.smart => 'SMART ROUTE',
    Preference.short => 'SHORTEST',
    Preference.eco => 'FUEL SAVER',
  };
  Color get color => switch (this) {
    Preference.quick => const Color(0xff1455df),
    Preference.smart => const Color(0xff8640cd),
    Preference.short => const Color(0xff007955),
    Preference.eco => const Color(0xffe86608),
  };
  IconData get icon => switch (this) {
    Preference.quick => Icons.bolt_rounded,
    Preference.smart => Icons.auto_awesome_rounded,
    Preference.short => Icons.route_rounded,
    Preference.eco => Icons.local_gas_station_rounded,
  };
}

class RoadLine {
  RoadLine(this.drive, this.categories);
  final Drive drive;
  final List<Preference> categories;
  int number = 0;
  String via = '';
  String get name => via.isEmpty ? 'Route $number' : 'Via $via';
  Color get accent => categories.contains(Preference.smart)
      ? Preference.smart.color
      : categories.firstOrNull?.color ??
            (number.isEven ? const Color(0xff037997) : const Color(0xffbd4764));
  bool selected(Preference mode, [RoadLine? chosen]) =>
      chosen == null ? categories.contains(mode) : identical(this, chosen);
  Color color(Preference mode, [RoadLine? chosen]) => selected(mode, chosen)
      ? chosen == null
            ? mode.color
            : accent
      : accent.withValues(alpha: 0.35);
  String get labels => categories.map((c) => c.label).join(' + ');

  late final Map<String, double> roads = () {
    final totals = <String, double>{};
    for (final s in drive.steps) {
      final name = s.road.trim();
      if (name.isEmpty || s.metres <= 0 || s.type == 'arrive') continue;
      totals[name] = (totals[name] ?? 0) + s.metres;
    }
    return totals;
  }();
}

class Comparison {
  Comparison(List<Drive> candidates, Vehicle vehicle) {
    final paths = <String, RoadLine>{};
    for (final category in Preference.values) {
      final route = candidates[preferred(candidates, category, vehicle)];
      final line = paths.putIfAbsent(
        route.geometryId,
        () => RoadLine(route, []),
      );
      line.categories.add(category);
      winners[category] = line;
    }
    // Keep every category winner. Fill spare slots with the most distinct
    // remaining roads, including those that do not win a category.
    lines = [
      winners[Preference.smart]!,
      ...paths.values.where((r) => !r.categories.contains(Preference.smart)),
    ];
    final extras = {
      for (final d in candidates)
        if (!paths.containsKey(d.geometryId)) d.geometryId: d,
    };
    while (lines.length < 3 && extras.isNotEmpty) {
      double best = -1;
      Drive? pick;
      for (final d in extras.values) {
        double score = 1;
        for (final r in lines) {
          final delta = d.differenceFrom(r.drive);
          if (delta < score) score = delta;
        }
        if (score > best) {
          best = score;
          pick = d;
        }
      }
      if (pick == null) break;
      lines.add(RoadLine(pick, []));
      extras.remove(pick.geometryId);
    }
    for (final (i, line) in lines.indexed) {
      line.number = i + 1;
      final names = line.roads.keys.toList()
        ..sort((a, b) => line.roads[b]!.compareTo(line.roads[a]!));
      line.via =
          names
              .where(
                (name) => lines.every(
                  (other) => other == line || !other.roads.containsKey(name),
                ),
              )
              .firstOrNull ??
          names.firstOrNull ??
          '';
    }
  }
  final winners = <Preference, RoadLine>{};
  late final List<RoadLine> lines;
  List<RoadLine> ordered(Preference selected, [RoadLine? chosen]) => [
    for (final line in lines)
      if (!line.selected(selected, chosen)) line,
    chosen ?? winners[selected]!,
  ];

  Set<g.Polyline> polylines(
    Preference selected, {
    RoadLine? chosen,
    ValueChanged<RoadLine>? onSelect,
  }) => {
    for (final line in ordered(selected, chosen))
      g.Polyline(
        polylineId: g.PolylineId('route-${line.number}'),
        consumeTapEvents: onSelect != null,
        onTap: () => onSelect?.call(line),
        points: line.drive.path.map(googlePoint).toList(),
        color: line.color(selected, chosen),
        width: line.selected(selected, chosen) ? 8 : 4,
        zIndex: line.selected(selected, chosen) ? 10 : 1,
        startCap: g.Cap.roundCap,
        endCap: g.Cap.roundCap,
      ),
  };
}

class RoadPicker extends StatelessWidget {
  const RoadPicker(this.lines, this.active, this.onSelect, {super.key});
  final List<RoadLine> lines;
  final RoadLine active;
  final ValueChanged<RoadLine> onSelect;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (lines.length == 1) {
      return Text(
        'Only one distinct route found.',
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${lines.length} routes  ·  ${active.name}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final line in lines) ...[
                if (line.number > 1) const SizedBox(width: 6),
                Expanded(
                  child: Semantics(
                    selected: line == active,
                    button: true,
                    label: 'Route ${line.number} of ${lines.length}',
                    child: Material(
                      color: line == active
                          ? scheme.primaryContainer
                          : scheme.surfaceContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: line == active
                              ? scheme.primary
                              : scheme.outlineVariant,
                          width: line == active ? 1.6 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: ValueKey('road-${line.number}'),
                        onTap: () => onSelect(line),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 6,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    line == active
                                        ? Icons.check_circle
                                        : Icons.route_rounded,
                                    size: 16,
                                    color: scheme.brightness == Brightness.dark
                                        ? Color.lerp(
                                            line.accent,
                                            Colors.white,
                                            .45,
                                          )
                                        : line.accent,
                                  ),
                                  const SizedBox(width: 3),
                                  Expanded(
                                    child: Text(
                                      durationLabel(line.drive.seconds),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                line.via.isEmpty ? line.name : line.via,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                distanceLabel(line.drive.metres),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

g.LatLng googlePoint(LatLng p) => g.LatLng(p.latitude, p.longitude);

g.CameraUpdate googleFit(List<LatLng> points) {
  double south = points.first.latitude,
      north = south,
      west = points.first.longitude,
      east = west;
  for (final p in points) {
    if (p.latitude < south) south = p.latitude;
    if (p.latitude > north) north = p.latitude;
    if (p.longitude < west) west = p.longitude;
    if (p.longitude > east) east = p.longitude;
  }
  if (north - south < 0.0002 && east - west < 0.0002) {
    return g.CameraUpdate.newLatLngZoom(googlePoint(points.first), 16);
  }
  return g.CameraUpdate.newLatLngBounds(
    g.LatLngBounds(
      southwest: g.LatLng(south, west),
      northeast: g.LatLng(north, east),
    ),
    36,
  );
}

class RouteCard extends StatelessWidget {
  const RouteCard({
    super.key,
    required this.category,
    required this.selected,
    required this.drive,
    required this.vehicle,
    required this.onTap,
  });
  final Preference category;
  final bool selected;
  final Drive drive;
  final Vehicle vehicle;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final color = dark
        ? Color.lerp(category.color, Colors.white, .48)!
        : category.color;
    final fuel = drive.fuel(vehicle);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? color.withValues(alpha: .075) : scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? color : scheme.outlineVariant,
            width: selected ? 1.8 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      selected ? Icons.check_circle_rounded : category.icon,
                      color: color,
                      size: 17,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        category.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: !dark && category == Preference.eco
                              ? const Color(0xffac4700)
                              : color,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      durationLabel(drive.seconds),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      'LKR ${(fuel * vehicle.price).round()}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                Text(
                  '${(drive.metres / 1000).toStringAsFixed(2)} km  ·  ${fuel.toStringAsFixed(2)} L',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
