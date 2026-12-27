import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'places.dart';
import 'signals.dart';

export 'places.dart';
part 'valhalla.dart';
part 'google_routes.dart';

class Vehicle {
  const Vehicle({this.kmpl = 10, this.idle = 0.8, this.price = 300});
  final double kmpl, idle, price;
  Vehicle withPrice(double value) =>
      Vehicle(kmpl: kmpl, idle: idle, price: value);

  double litres(double metres, double seconds, double? staticSeconds) {
    // The keyless test providers supply no traffic delay.
    final delay = staticSeconds == null
        ? 0.0
        : math.max(0.0, seconds - staticSeconds);
    return metres / 1000 / kmpl + delay / 3600 * idle;
  }
}

String distanceLabel(double m) =>
    m < 1000 ? '${m.round()} m' : '${(m / 1000).toStringAsFixed(1)} km';
String durationLabel(double seconds) {
  final minutes = math.max(1, (seconds / 60).round());
  return minutes < 60
      ? '$minutes min'
      : '${minutes ~/ 60} h ${minutes % 60} min';
}

class LegStep {
  LegStep.fromDirections({
    required this.metres,
    required this.seconds,
    required this.road,
    required this.type,
    required this.modifier,
    required this.path,
    required this._instruction,
    this.lanes = const [],
    this.exit,
    this.drivingSide,
  });
  final String? _instruction;
  LegStep(Json j)
    : _instruction = null,
      metres = j['distance'].toDouble(),
      seconds = j['duration'].toDouble(),
      road = j['name'] ?? '',
      type = j['maneuver']['type'],
      modifier = j['maneuver']['modifier'] ?? '',
      lanes = readLanes(j),
      exit = j['maneuver']['exit'],
      drivingSide = j['driving_side'],
      path = (j['geometry']['coordinates'] as List)
          .map((p) => coordinate(p))
          .toList();
  final double metres, seconds;
  final String road, type, modifier;
  final List<({List<String> arrows, bool valid})> lanes;
  static List<({List<String> arrows, bool valid})> readLanes(Json j) {
    final intersection = (j['intersections'] as List?)?.firstOrNull;
    final raw = intersection?['lanes'];
    if (raw is! List || raw.length < 2 || raw.length > 8) return [];
    final rows = [
      for (final lane in raw)
        if (lane is Map && lane['indications'] is List)
          (
            arrows: (lane['indications'] as List).whereType<String>().toList(),
            valid: lane['valid'] == true || lane['valid'] == 'true',
          ),
    ];
    if (rows.length != raw.length || !rows.any((l) => l.valid)) return [];
    return rows;
  }

  final int? exit;
  final String? drivingSide;
  bool get entersLeft => drivingSide != 'right';
  final List<LatLng> path;

  bool get circleEntry =>
      const {'roundabout', 'rotary', 'roundabout turn'}.contains(type);
  bool get circleExit => type == 'exit roundabout' || type == 'exit rotary';

  String get instruction {
    // Entry direction is independent of which exit leads to the destination.
    if (circleEntry) {
      final entry = entersLeft
          ? 'Enter the roundabout on the left'
          : 'Enter the roundabout on the right';
      if (exit != null && exit! > 0) {
        return '$entry and take exit $exit${road.isEmpty ? "" : " onto $road"}';
      }
      if (_instruction != null) return '$entry. $_instruction';
      return road.isEmpty ? entry : '$entry towards $road';
    }
    if (_instruction != null) return _instruction;
    if (type == 'arrive') return 'Arrive at destination';
    final action = switch (type) {
      'depart' => 'Start',
      'exit roundabout' || 'exit rotary' => 'Exit roundabout',
      'merge' => 'Merge $modifier',
      'fork' => 'Keep $modifier',
      'off ramp' => 'Take ramp $modifier',
      _ when modifier == 'uturn' => 'Make a U-turn',
      _ when modifier.isEmpty || modifier == 'straight' => 'Continue',
      _ => 'Turn $modifier',
    };
    return road.isEmpty ? action.trim() : '${action.trim()} onto $road';
  }
}

class Drive {
  Drive.fromDirections(
    this.metres,
    this.seconds,
    this.path,
    this.steps, {
    this.staticSeconds,
    this.routeToken,
    this.warnings = const [],
  });
  Drive(Json j)
    : routeToken = null,
      staticSeconds = null,
      warnings = const [],
      metres = j['distance'].toDouble(),
      seconds = j['duration'].toDouble(),
      path = (j['geometry']['coordinates'] as List)
          .map((p) => coordinate(p))
          .toList(),
      steps = [
        for (final leg in j['legs'])
          for (final step in leg['steps']) LegStep(step),
      ];
  final double metres, seconds;
  final List<LatLng> path;
  final List<LegStep> steps;
  final double? staticSeconds;
  final String? routeToken;
  final List<String> warnings;

  // Compare road coverage, independent of vertex density and provider
  // rounding. Cells are roughly 50 metres across at Sri Lankan latitudes.
  late final Set<(int, int)> _cells = _roadCells();
  Set<(int, int)> _roadCells() {
    final cells = <(int, int)>{};
    for (int i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      final dx = (b.longitude - a.longitude) * 2200,
          dy = (b.latitude - a.latitude) * 2200;
      final count = math.max(1, (math.max(dx.abs(), dy.abs()) * 2).ceil());
      for (int n = 0; n <= count; n++) {
        cells.add((
          (a.longitude * 2200 + dx * n / count).floor(),
          (a.latitude * 2200 + dy * n / count).floor(),
        ));
      }
    }
    return cells;
  }

  double differenceFrom(Drive other) {
    if (geometryId == other.geometryId) return 0;
    final covered = other._cells;
    int different = 0;
    for (final (x, y) in _cells) {
      if (covered.contains((x, y))) continue;
      bool near = false;
      for (int dx = -1; dx <= 1 && !near; dx++) {
        for (int dy = -1; dy <= 1; dy++) {
          if (covered.contains((x + dx, y + dy))) {
            near = true;
            break;
          }
        }
      }
      if (!near) different++;
    }
    return different / math.max(1, _cells.length);
  }

  // Compare geometry rather than duration, distance, or a provider label.
  // Repeated points and additional vertices on a straight edge are immaterial.
  late final String geometryId = _geometryId(path);

  static String _geometryId(List<LatLng> path) {
    final points = <(int, int)>[];
    for (final p in path) {
      final c = ((p.latitude * 1e6).round(), (p.longitude * 1e6).round());
      if (points.isNotEmpty && points.last == c) continue;
      if (points.length >= 2) {
        final a = points[points.length - 2], b = points.last;
        final dx = b.$1 - a.$1,
            dy = b.$2 - a.$2,
            x = c.$1 - b.$1,
            y = c.$2 - b.$2;
        if (dx * y == dy * x && dx * x + dy * y > 0) points.removeLast();
      }
      points.add(c);
    }
    return points.join(';');
  }

  // Match each leg independently, including when the return road overlaps.
  late final List<Drive> legs = _legs();
  List<Drive> _legs() {
    if (steps.where((s) => s.type == 'arrive').length <= 1) return [this];
    final parts = <Drive>[];
    int first = 0;
    for (int i = 0; i < steps.length; i++) {
      if (steps[i].type != 'arrive') continue;
      final section = steps.sublist(first, i + 1);
      parts.add(
        Drive.fromDirections(
          section.fold<double>(0, (sum, s) => sum + s.metres),
          section.fold<double>(0, (sum, s) => sum + s.seconds),
          [for (final step in section) ...step.path],
          section,
        ),
      );
      first = i + 1;
    }
    return parts;
  }

  Progress matchLeg(LatLng point, int index, {bool walking = false}) {
    if (legs.length == 1) return locate(point, walking: walking);
    final p = legs[index].locate(point, walking: walking);
    final rest = legs.skip(index + 1);
    return Progress(
      p.gap,
      rest.fold<double>(p.left, (sum, l) => sum + l.metres),
      rest.fold<double>(p.seconds, (sum, l) => sum + l.seconds),
      p.toTurn,
      p.next,
      p.snapped,
      p.heading,
      walking: walking,
    );
  }

  double fuel(Vehicle v) => v.litres(metres, seconds, staticSeconds);

  // Project onto each step in a local metre grid, including long straight roads.
  Progress locate(LatLng here, {bool walking = false}) {
    final scale = 111320 * math.cos(here.latitude * math.pi / 180);
    double best = double.infinity,
        left = metres,
        remainingTime = seconds,
        toTurn = 0;
    int next = 0;
    LatLng snapped = here;
    double heading = 0;
    double tail = 0, tailTime = 0;
    for (int i = steps.length - 1; i >= 0; i--) {
      final step = steps[i];
      double after = 0;
      for (int k = step.path.length - 1; k > 0; k--) {
        final a = step.path[k - 1], b = step.path[k];
        final x = (a.longitude - here.longitude) * scale,
            y = (a.latitude - here.latitude) * 111320;
        final dx = (b.longitude - a.longitude) * scale,
            dy = (b.latitude - a.latitude) * 111320;
        final sq = dx * dx + dy * dy;
        if (sq == 0) continue;
        final t = (-(x * dx + y * dy) / sq).clamp(0.0, 1.0);
        final gap = math.sqrt(
          math.pow(x + t * dx, 2) + math.pow(y + t * dy, 2),
        );
        final length = math.sqrt(sq);
        if (gap < best) {
          best = gap;
          snapped = LatLng(
            a.latitude + (b.latitude - a.latitude) * t,
            a.longitude + (b.longitude - a.longitude) * t,
          );
          heading = (math.atan2(dx, dy) * 180 / math.pi + 360) % 360;
          toTurn = math.min(step.metres, after + length * (1 - t));
          next = math.min(i + 1, steps.length - 1);
          left = tail + toTurn;
          remainingTime =
              tailTime +
              (step.metres > 0 ? step.seconds * toTurn / step.metres : 0);
        }
        after += length;
      }
      tail += step.metres;
      tailTime += step.seconds;
    }
    return Progress(
      best,
      left,
      remainingTime,
      toTurn,
      steps[next],
      snapped,
      heading,
      walking: walking,
    );
  }
}

class Progress {
  const Progress(
    this.gap,
    this.left,
    this.seconds,
    this.toTurn,
    this.next,
    this.snapped,
    this.heading, {
    this.walking = false,
  });
  final bool walking;
  final LatLng snapped;
  final double heading;
  final double gap, left, seconds, toTurn;
  final LegStep next;
  bool get offRoute => gap > (walking ? 35 : 65);
  bool get arrived => walking ? gap < 15 && left < 12 : gap < 30 && left < 30;
}

enum Preference { quick, short, eco, smart }

extension SmartRoute on Drive {
  int get turns => steps
      .where(
        (s) =>
            s.type != 'depart' &&
            s.type != 'arrive' &&
            !s.circleExit &&
            (s.circleEntry ||
                s.modifier.contains('left') ||
                s.modifier.contains('right') ||
                s.modifier == 'uturn'),
      )
      .length;

  // Ranking points only. Never add these penalties to the ETA or fuel estimate.
  double smartScore(Vehicle vehicle) =>
      0.5 * seconds +
      0.025 * metres +
      250 * fuel(vehicle) +
      10 * turns +
      25 * routeSignals.forPath(path).length;
}

int preferred(List<Drive> routes, Preference mode, Vehicle v) {
  double score(Drive d) => switch (mode) {
    Preference.quick => d.seconds,
    Preference.short => d.metres,
    Preference.eco => d.fuel(v),
    Preference.smart => d.smartScore(v),
  };
  int index = 0;
  for (int i = 1; i < routes.length; i++) {
    if (score(routes[i]) < score(routes[index])) index = i;
  }
  return index;
}

class TripApi {
  TripApi(this.client, {this.googleHeaders});
  // Null denotes a keyless build. Never fall back to a different provider
  // on a failed Google request.
  final Map<String, String>? googleHeaders;
  bool get google => googleHeaders != null;
  final http.Client client;
  static const agent = 'MagaMaps/2.1 (lk.maga.maga)';
  static const searchHost = String.fromEnvironment(
    'SEARCH_HOST',
    defaultValue: 'photon.komoot.io',
  );
  static const routeHost = String.fromEnvironment(
    'ROUTE_HOST',
    defaultValue: 'router.project-osrm.org',
  );
  final _cache = <Uri, List<Place>>{};

  Future<Json> _get(Uri url, {int seconds = 18}) async {
    final r = await client
        .get(
          url,
          headers: {
            'User-Agent': agent,
            if (url.host == directionsHost) 'X-Client-Id': 'lk.maga.maga',
          },
        )
        .timeout(Duration(seconds: seconds));
    if (r.statusCode == 429) {
      throw const TripError('Too many requests. Please try again later.');
    }
    if (r.statusCode == 400) {
      throw const TripError('No route found. Try points closer to a road.');
    }
    if (r.statusCode != 200) {
      throw const TripError('Service unavailable. Please try again.');
    }
    return jsonDecode(utf8.decode(r.bodyBytes)) as Json;
  }

  static const nearbyHost = String.fromEnvironment(
    'NEARBY_HOST',
    defaultValue: 'overpass-api.de',
  );
  static const tiles = String.fromEnvironment(
    'TILES',
    defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  );

  Map<String, String> _centre(LatLng p) => {
    'lat': p.latitude.toStringAsFixed(3),
    'lon': p.longitude.toStringAsFixed(3),
  };

  List<Place> _remember(Uri uri, List<Place> places) {
    if (places.isEmpty) return places;
    if (_cache.length >= 40) _cache.remove(_cache.keys.first);
    return _cache[uri] = places;
  }

  Future<List<Place>> search(
    String query,
    LatLng centre, {
    bool sriLanka = true,
  }) async {
    final uri = Uri.https(searchHost, '/api/', {
      'q': query.trim(),
      'limit': '30',
      ..._centre(centre),
      if (sriLanka) 'countrycode': 'LK',
    });
    if (_cache.containsKey(uri)) return _cache[uri]!;
    final data = await _get(uri, seconds: 10);
    final places = [for (final f in data['features']) Place.photon(f)];
    return _remember(uri, combinePlaces(places, []));
  }

  Future<List> limits(LatLng point) async {
    final area = _centre(point);
    final query =
        '[out:json][timeout:9];way["highway"]["maxspeed"](around:1100,${area["lat"]},${area["lon"]});out geom 150;';
    final response = await _get(
      Uri.https(nearbyHost, '/api/interpreter', {'data': query}),
      seconds: 12,
    );
    return response['elements'] as List;
  }

  Future<Drive> walk(LatLng start, LatLng end) async => (await routes(
    Place('Start', start),
    Place('Destination', end),
    mode: TravelMode.walk,
  )).first;

  Future<List<Place>> nearby(Nearby category, LatLng centre) async {
    final coords = _centre(centre);
    final uri = Uri.https(searchHost, '/reverse', {
      ...coords,
      'radius': '4',
      'osm_tag': category.tag,
      'limit': '30',
    });
    if (_cache.containsKey(uri)) return _cache[uri]!;
    final parts = category.tag.split(':');
    final places = <Place>[];
    bool available = false;
    try {
      final data = await _get(uri, seconds: 8);
      for (final f in data['features']) {
        final Json tags = f['properties'];
        if (tags['osm_key'] != parts.first || tags['osm_value'] != parts.last) {
          continue;
        }
        final place = Place.photon(f);
        places.add(
          tags['name'] == null
              ? Place(
                  tags['brand'] ?? category.label,
                  place.point,
                  [
                    place.name,
                    place.detail,
                  ].where((s) => s.isNotEmpty).join(', '),
                )
              : place,
        );
      }
      available = true;
    } catch (_) {
      /* Try a separate OSM query service below. */
    }
    if (places.isEmpty) {
      final query =
          '[out:json][timeout:10];nwr["${parts.first}"="${parts.last}"](around:4000,${coords['lat']},${coords['lon']});out center 60;';
      try {
        final data = await _get(
          Uri.https(nearbyHost, '/api/interpreter', {'data': query}),
          seconds: 12,
        );
        for (final item in data['elements']) {
          final Json pos = item['center'] ?? item;
          if (pos['lat'] == null || pos['lon'] == null) continue;
          final Json tags = item['tags'] ?? <String, dynamic>{};
          final address = [
            tags['addr:street'],
            tags['addr:city'],
          ].whereType<String>().join(', ');
          places.add(
            Place(
              tags['name'] ??
                  tags['name:en'] ??
                  tags['brand'] ??
                  tags['operator'] ??
                  category.label,
              LatLng(pos['lat'].toDouble(), pos['lon'].toDouble()),
              address,
              parts.last,
              tags['opening_hours'] ?? '',
              tags['phone'] ?? tags['contact:phone'] ?? '',
            ),
          );
        }
      } catch (_) {
        if (!available) {
          throw const TripError('Nearby search unavailable. Try again later.');
        }
      }
    }
    final sorted = combinePlaces(places, [])
      ..removeWhere((p) => metresBetween(centre, p.point) > 4000)
      ..sort(
        (a, b) => metresBetween(
          centre,
          a.point,
        ).compareTo(metresBetween(centre, b.point)),
      );
    return _remember(uri, sorted.take(30).toList());
  }

  static const directionsHost = String.fromEnvironment(
    'DIRECTIONS_HOST',
    defaultValue: 'valhalla1.openstreetmap.de',
  );

  Future<List<Drive>> routes(
    Place start,
    Place end, {
    TravelMode mode = TravelMode.car,
    bool avoidNarrow = false,
    List<Place> stops = const [],
    bool explore = true,
  }) async {
    final places = [start, ...stops, end];
    if (stops.isNotEmpty && google) {
      throw const TripError('Stops require the OpenStreetMap build.');
    }
    if (stops.isNotEmpty &&
        List.generate(
          places.length - 1,
          (i) => metresBetween(places[i].point, places[i + 1].point),
        ).any((m) => m < 30)) {
      throw const TripError('Choose consecutive stops at least 30 m apart.');
    }
    if (stops.isEmpty && metresBetween(start.point, end.point) < 2) {
      throw const TripError(
        'Start and destination are the same. Choose a different place.',
      );
    }
    if (mode == TravelMode.walk) {
      if (google) {
        throw const TripError('Walking requires the OpenStreetMap build.');
      }
      return _valhalla(places, mode, false);
    }
    if (google) {
      return _GoogleRoutes(client, googleHeaders!).routes(start, end, mode);
    }
    if (mode == TravelMode.car && !avoidNarrow) {
      try {
        final roads = await _carRoutes(places);
        if (!explore ||
            stops.isNotEmpty ||
            metresBetween(start.point, end.point) < 4000 ||
            roads.map((r) => r.geometryId).toSet().length >= 3) {
          return roads;
        }
        // Supplement a sparse result with a different costing profile.
        // Never discard a working OSRM plan if the optional service is down.
        try {
          final express = roads.first.steps.any(
            (s) => _expressway.hasMatch(s.road),
          );
          final extra = await _valhalla(
            places,
            mode,
            avoidNarrow,
            expressPreference: !express,
            seconds: 5,
          );
          for (final road in extra) {
            if (roads.every(
              (r) =>
                  road.differenceFrom(r) >= .04 ||
                  r.differenceFrom(road) >= .04,
            )) {
              roads.add(road);
            }
          }
        } on Exception {
          return roads;
        }
        return roads;
      } on Object {
        // Public OSRM can be unreachable or fail to snap both points.
        // Retry with Valhalla's auto profile, never for motorcycle requests.
      }
    }
    return _valhalla(places, mode, avoidNarrow);
  }

  Future<List<Drive>> _valhalla(
    List<Place> places,
    TravelMode mode,
    bool avoidNarrow, {
    bool? expressPreference,
    int seconds = 18,
  }) async {
    final bike = mode == TravelMode.motorcycle;
    final options = {
      'locations': [
        for (final p in places)
          {'lat': p.point.latitude, 'lon': p.point.longitude},
      ],
      'costing': mode == TravelMode.walk
          ? 'pedestrian'
          : bike
          ? 'motorcycle'
          : 'auto',
      if (bike || avoidNarrow || expressPreference != null)
        'costing_options': {
          (bike ? 'motorcycle' : 'auto'): {
            if (expressPreference != null && !bike) ...{
              'use_highways': expressPreference ? 1 : 0,
              'use_tolls': expressPreference ? 1 : 0,
            },
            if (bike) ...{'use_highways': 0, 'use_tolls': 0},
            if (avoidNarrow) ...{
              'use_tracks': 0,
              'use_living_streets': 0,
              'service_penalty': 120,
              'service_factor': 4,
              if (!bike) 'width': 2.2,
            },
          },
        },
      'units': 'kilometers',
      if (places.length == 2) 'alternates': 2,
    };
    final uri = Uri.https(directionsHost, '/route', {
      'json': jsonEncode(options),
    });
    final response = await _get(uri, seconds: seconds);
    return _directions(response, mode, places.length - 1);
  }

  Future<List<Drive>> _carRoutes(List<Place> places) async {
    String xy(Place p) =>
        '${p.point.longitude.toStringAsFixed(6)},${p.point.latitude.toStringAsFixed(6)}';
    final uri = Uri.https(
      routeHost,
      '/route/v1/driving/${places.map(xy).join(';')}',
      {
        'alternatives': '3',
        'steps': 'true',
        'overview': 'full',
        'geometries': 'geojson',
      },
    );
    final data = await _get(uri, seconds: 10);
    if (data['code'] != 'Ok') throw const TripError('No drivable route found.');
    final routes =
        [
          for (final r in data['routes'])
            if ((r['legs'] as List).length == places.length - 1 &&
                (r['legs'] as List).every(
                  (leg) =>
                      (leg['steps'] as List).length >= 2 &&
                      leg['steps'].last['maneuver']['type'] == 'arrive',
                ))
              Drive(r),
        ]..removeWhere(
          (r) => r.path.length < 2 || r.steps.isEmpty || r.metres <= 0,
        );
    if (routes.isEmpty) {
      throw const TripError('Try two different points near a road.');
    }
    return routes;
  }
}

class TripError implements Exception {
  const TripError(this.message);
  final String message;
}

// Google uses polyline5 and Valhalla uses polyline6.
List<LatLng> _decodeShape(String shape, {int scale = 1000000}) {
  int offset = 0, latitude = 0, longitude = 0;
  int delta() {
    int value = 0;
    for (int shift = 0; shift <= 30 && offset < shape.length; shift += 5) {
      final digit = shape.codeUnitAt(offset++) - 63;
      if (digit < 0 || digit > 63) break;
      value |= (digit & 31) << shift;
      if (digit < 32) return value.isOdd ? ~(value >> 1) : value >> 1;
    }
    throw const FormatException('Invalid route shape');
  }

  final points = <LatLng>[];
  while (offset < shape.length) {
    latitude += delta();
    longitude += delta();
    if (latitude.abs() > 90 * scale || longitude.abs() > 180 * scale) {
      throw const FormatException('Invalid route coordinate');
    }
    points.add(LatLng(latitude / scale, longitude / scale));
  }
  return points;
}

final _expressway = RegExp(
  r'\b(?:express\s*way|motorway|freeway|E[ -]?0{0,2}[1-9]\d?)\b|අධිවේගී|அதிவேக',
  caseSensitive: false,
);
