import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:latlong2/latlong.dart';

import 'trips.dart';

extension CategoryStyle on Preference {
  String get label => switch (this) {
    Preference.quick => 'FASTEST',
    Preference.short => 'SHORTEST',
    Preference.eco => 'FUEL SAVER',
  };
  Color get color => switch (this) {
    Preference.quick => const Color(0xff1455df),
    Preference.short => const Color(0xff007955),
    Preference.eco => const Color(0xffe86608),
  };
  IconData get icon => switch (this) {
    Preference.quick => Icons.bolt_rounded,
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
      : categories.first.color.withValues(alpha: 0.49);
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
    final color = category.color;
    final fuel = drive.fuel(vehicle);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? color.withValues(alpha: .075) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? color : const Color(0xffdce4ee),
            width: selected ? 1.8 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            child: Row(
              children: [
                Icon(category.icon, color: color, size: 23),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        children: [
                          Text(
                            category.label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: category == Preference.eco
                                  ? const Color(0xffac4700)
                                  : color,
                            ),
                          ),
                          Text(
                            durationLabel(drive.seconds),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '${(drive.metres / 1000).toStringAsFixed(2)} km  ·  ${fuel.toStringAsFixed(2)} L',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xff42546d),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Flexible(
                  flex: 0,
                  child: Text(
                    'LKR ${(fuel * vehicle.price).round()}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked,
                  color: color,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
