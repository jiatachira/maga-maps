part of 'trips.dart';

// No intermediate waypoints. See Google's "Get a shorter distance route"
// and computeRoutes reference for the allowed fields and routing modes.
class _GoogleRoutes {
  _GoogleRoutes(this.client, this.headers);
  final http.Client client;
  final Map<String, String> headers;
  static final endpoint = Uri.https(
    'routes.googleapis.com',
    '/directions/v2:computeRoutes',
  );
  static const mask =
      'routes.distanceMeters,routes.duration,routes.staticDuration,'
      'routes.polyline.encodedPolyline,routes.routeLabels,routes.routeToken,'
      'routes.warnings,routes.description,routes.legs.steps.distanceMeters,'
      'routes.legs.steps.staticDuration,routes.legs.steps.navigationInstruction,'
      'routes.legs.steps.polyline.encodedPolyline,routes.legs.steps.travelMode';

  Future<List<Drive>> routes(Place start, Place end, TravelMode mode) async {
    if (headers['X-Goog-Api-Key']?.isNotEmpty != true) {
      throw const TripError(
        'Routes API key missing. Configure ROUTES_API_KEY and rebuild.',
      );
    }
    final bike = mode == TravelMode.motorcycle;
    Json waypoint(Place p) => {
      'location': {
        'latLng': {
          'latitude': p.point.latitude,
          'longitude': p.point.longitude,
        },
      },
    };
    final common = {
      'origin': waypoint(start),
      'destination': waypoint(end),
      'travelMode': bike ? 'TWO_WHEELER' : 'DRIVE',
      'routingPreference': 'TRAFFIC_AWARE',
      'polylineQuality': 'HIGH_QUALITY',
      'polylineEncoding': 'ENCODED_POLYLINE',
      'languageCode': 'en',
      'units': 'METRIC',
      if (bike) 'routeModifiers': {'avoidHighways': true, 'avoidTolls': true},
    };
    Future<List<dynamic>> request({
      bool alternatives = true,
      bool shorter = true,
    }) async {
      final response = await client
          .post(
            endpoint,
            headers: {
              ...headers,
              'Content-Type': 'application/json',
              'X-Goog-FieldMask': mask,
            },
            body: jsonEncode({
              ...common,
              if (alternatives) 'computeAlternativeRoutes': true,
              if (shorter) 'requestedReferenceRoutes': ['SHORTER_DISTANCE'],
            }),
          )
          .timeout(const Duration(seconds: 22));
      if (response.statusCode == 400 && alternatives && shorter) {
        final message = response.body.toLowerCase();
        if ((message.contains('alternative') ||
                message.contains('alternate')) &&
            (message.contains('reference') || message.contains('shorter'))) {
          throw const _SplitRequest();
        }
      }
      if (response.statusCode != 200) {
        throw TripError(switch (response.statusCode) {
          401 || 403 => 'Google Routes access denied. Check the API key, billing and Android restrictions.',
          429 => 'Google Routes quota exceeded. Try again later.',
          400 => 'Google could not process this trip. Check the route settings and endpoints.',
          _ => 'Google Routes unavailable. Please retry.',
        });
      }
      final Json data = jsonDecode(utf8.decode(response.bodyBytes));
      return data['routes'] as List? ?? [];
    }

    List<dynamic> candidates;
    try {
      candidates = await request();
    } on _SplitRequest {
      final responses = await Future.wait([
        request(shorter: false),
        request(alternatives: false),
      ]);
      candidates = responses.expand((response) => response).toList();
    }
    final unique = <String, Drive>{};
    for (final candidate in candidates) {
      try {
        final drive = _parseDrive(candidate, bike);
        if (drive != null) {
          final previous = unique[drive.geometryId];
          if (previous == null ||
              (previous.routeToken == null && drive.routeToken != null)) {
            unique[drive.geometryId] = drive;
          }
        }
      } on FormatException {
        // A broken route must not hide another complete alternative.
      } on TypeError {
        continue;
      }
    }
    if (unique.isEmpty) {
      throw TripError(
        bike
            ? 'No usable motorcycle route avoiding expressways and tolls. Try another local road.'
            : 'No complete Google route found. Try another road or entrance.',
      );
    }
    return unique.values.toList();
  }

  double _duration(dynamic value) {
    if (value is! String || !RegExp(r'^\d+(?:\.\d{1,9})?s$').hasMatch(value)) {
      throw const FormatException('Invalid duration');
    }
    final seconds = double.parse(value.substring(0, value.length - 1));
    if (!seconds.isFinite) throw const FormatException('Invalid duration');
    return seconds;
  }

  Drive? _parseDrive(Json route, bool bike) {
    final seconds = _duration(route['duration']);
    final baseline = _duration(route['staticDuration']);
    final metres = (route['distanceMeters'] as num).toDouble();
    final path = _decodeShape(
      route['polyline']['encodedPolyline'],
      scale: 100000,
    );
    if (path.length < 2 || seconds <= 0 || metres <= 0) return null;
    final warnings = (route['warnings'] as List? ?? []).cast<String>().toList();
    final steps = <LegStep>[];
    final restrictions = RegExp(r'\btoll(?:s|way)?\b', caseSensitive: false);
    bool restricted(String s) =>
        _expressway.hasMatch(s) || restrictions.hasMatch(s);
    if (bike &&
        [route['description'] as String? ?? '', ...warnings].any(restricted)) {
      return null;
    }
    for (final leg in route['legs'] as List? ?? []) {
      for (final m in leg['steps'] as List? ?? []) {
        final String instruction =
            m['navigationInstruction']?['instructions'] ?? 'Continue';
        if (bike &&
            (m['travelMode'] != 'TWO_WHEELER' || restricted(instruction))) {
          return null;
        }
        final String maneuver = m['navigationInstruction']?['maneuver'] ?? '';
        final shape = m['polyline']?['encodedPolyline'] as String?;
        if (shape == null) continue;
        final segment = _decodeShape(shape, scale: 100000);
        if (segment.length < 2) continue;
        final time = m['staticDuration'] == null
            ? 0.0
            : _duration(m['staticDuration']);
        steps.add(
          LegStep.fromDirections(
            metres: (m['distanceMeters'] as num? ?? 0).toDouble(),
            seconds: baseline > 0 ? time * seconds / baseline : time,
            road: '',
            type: steps.isEmpty
                ? 'depart'
                : maneuver.contains('ROUNDABOUT')
                ? 'roundabout'
                : 'turn',
            modifier: maneuver.contains('UTURN')
                ? 'uturn'
                : maneuver.contains('LEFT')
                ? 'left'
                : maneuver.contains('RIGHT')
                ? 'right'
                : 'straight',
            instruction: instruction,
            path: segment,
          ),
        );
      }
    }
    if (bike && steps.isEmpty) return null;
    if (steps.isNotEmpty) {
      steps.add(
        LegStep.fromDirections(
          metres: 0,
          seconds: 0,
          road: '',
          type: 'arrive',
          modifier: '',
          instruction: 'Arrive at destination',
          path: [path.last],
        ),
      );
    }
    return Drive.fromDirections(
      metres,
      seconds,
      path,
      steps,
      staticSeconds: baseline,
      routeToken:
          route['routeToken'] is String &&
              (route['routeToken'] as String).trim().isNotEmpty
          ? route['routeToken']
          : null,
      warnings: warnings,
    );
  }
}

class _SplitRequest implements Exception {
  const _SplitRequest();
}
