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
  bool selected(Preference mode) => categories.contains(mode);
  Color color(Preference mode) => selected(mode)
      ? mode.color
      : categories.first.color.withValues(alpha: 0.35);
  String get labels => categories.map((c) => c.label).join(' + ');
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
    lines = paths.values.toList();
  }
  final winners = <Preference, RoadLine>{};
  late final List<RoadLine> lines;
  List<RoadLine> ordered(Preference selected) => [
    for (final line in lines)
      if (!line.selected(selected)) line,
    winners[selected]!,
  ];

  Set<g.Polyline> polylines(Preference selected) => {
    for (final line in ordered(selected))
      g.Polyline(
        polylineId: g.PolylineId(line.categories.first.name),
        points: line.drive.path.map(googlePoint).toList(),
        color: line.color(selected),
        width: line.selected(selected) ? 8 : 4,
        zIndex: line.selected(selected) ? 10 : 1,
        startCap: g.Cap.roundCap,
        endCap: g.Cap.roundCap,
      ),
  };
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
