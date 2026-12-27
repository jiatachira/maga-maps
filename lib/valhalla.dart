part of 'trips.dart';

enum TravelMode { car, motorcycle, walk }

bool _bikeAllowed(Json trip, Json leg, List<Json> maneuvers) {
  // Avoidance is a preference on the public server. Check every alternative
  // independently, including both summaries and every maneuver.
  for (final summary in [trip['summary'], leg['summary']]) {
    if (summary?['has_highway'] != false || summary?['has_toll'] != false) {
      return false;
    }
  }
  return maneuvers.every((m) {
    if (m['travel_type'] != 'motorcycle' ||
        m['highway'] == true ||
        m['toll'] == true ||
        m['has_highway'] == true ||
        m['has_toll'] == true) {
      return false;
    }
    final names = [
      ...?m['street_names'] as List?,
      ...?m['begin_street_names'] as List?,
    ];
    return !names.any((s) => _expressway.hasMatch(s.toString()));
  });
}

LegStep _step(Json m, List<LatLng> path) {
  final int code = m['type'];
  final String kind = switch (code) {
    1 || 2 || 3 => 'depart',
    4 || 5 || 6 => 'arrive',
    26 => 'roundabout',
    27 => 'exit roundabout',
    _ => 'turn',
  };
  final String direction = switch (code) {
    9 || 10 || 11 || 18 || 20 || 23 || 37 => 'right',
    12 => 'uturn',
    13 => 'uturn left',
    14 || 15 || 16 || 19 || 21 || 24 || 38 => 'left',
    _ => 'straight',
  };
  return LegStep.fromDirections(
    metres: (m['length'] as num) * 1000.0,
    seconds: (m['time'] as num).toDouble(),
    road: (m['street_names'] as List?)?.firstOrNull ?? '',
    type: kind,
    modifier: direction,
    exit: m['roundabout_exit_count'] as int?,
    drivingSide: m['drive_on_right'] == true ? 'right' : null,
    instruction: m['instruction'] as String,
    path: path.sublist(
      m['begin_shape_index'],
      (m['end_shape_index'] as int) + 1,
    ),
  );
}

List<Drive> _directions(Json response, TravelMode mode, int expectedLegs) {
  final routes = <Drive>[];
  final bike = mode == TravelMode.motorcycle;
  for (final candidate in [response, ...?response['alternates'] as List?]) {
    try {
      final Json trip = candidate['trip'];
      if (trip['status'] != 0 || trip['units'] != 'kilometers') continue;
      final legs = (trip['legs'] as List).cast<Json>();
      if (legs.length != expectedLegs) continue;
      final path = <LatLng>[];
      final steps = <LegStep>[];
      for (final leg in legs) {
        final maneuvers = (leg['maneuvers'] as List).cast<Json>();
        if (maneuvers.length < 2 ||
            mode == TravelMode.walk &&
                maneuvers.any(
                  (m) =>
                      m['travel_mode'] != 'pedestrian' || m['highway'] == true,
                ) ||
            bike && !_bikeAllowed(trip, leg, maneuvers)) {
          throw const FormatException('Invalid route leg');
        }
        final shape = _decodeShape(leg['shape']);
        final section = [for (final m in maneuvers) _step(m, shape)];
        if (shape.length < 2 ||
            section.first.type != 'depart' ||
            section.last.type != 'arrive') {
          throw const FormatException('Incomplete route leg');
        }
        path.addAll(shape);
        steps.addAll(section);
      }
      final metres = (trip['summary']['length'] as num) * 1000.0;
      if (path.length < 2 ||
          metres <= 0 ||
          steps.first.type != 'depart' ||
          steps.last.type != 'arrive') {
        continue;
      }
      routes.add(
        Drive.fromDirections(
          metres,
          (trip['summary']['time'] as num).toDouble(),
          path,
          steps,
        ),
      );
    } on Object {
      // Malformed or incomplete alternatives cannot be trusted for navigation.
      continue;
    }
  }
  if (routes.isEmpty) {
    throw TripError(
      mode == TravelMode.walk
          ? 'No walking route found. Try a nearby entrance.'
          : bike
          ? 'No verified bike route without expressways or tolls. Try a nearby local road.'
          : 'No accessible route. Choose a nearby road or entrance.',
    );
  }
  return routes;
}
