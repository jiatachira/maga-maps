import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

typedef Json = Map<String, dynamic>;

LatLng coordinate(List xy) => LatLng(xy[1].toDouble(), xy[0].toDouble());

class Place {
  const Place(
    this.name,
    this.point, [
    this.detail = '',
    this.kind = '',
    this.hours = '',
    this.phone = '',
  ]);
  final String kind, hours, phone;
  final String name;
  final LatLng point;
  final String detail;

  factory Place.fromJson(Json j) => Place(
    j['name'],
    coordinate(j['xy']),
    j['detail'],
    j['kind'] ?? '',
    j['hours'] ?? '',
    j['phone'] ?? '',
  );
  Json toJson() => {
    'name': name,
    'detail': detail,
    if (kind.isNotEmpty) 'kind': kind,
    if (hours.isNotEmpty) 'hours': hours,
    if (phone.isNotEmpty) 'phone': phone,
    'xy': [point.longitude, point.latitude],
  };
  factory Place.pin(LatLng p) => Place(
    'Dropped pin',
    p,
    '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}',
  );
  factory Place.photon(Json feature) {
    final Json props = feature['properties'];
    final parts = <String>{
      for (final key in [
        'name',
        if (props['name'] == null) 'brand',
        'street',
        'locality',
        'district',
        'city',
        'county',
        'state',
        if (props['countrycode'] != 'LK') 'country',
      ])
        if ((props[key] as String?)?.isNotEmpty == true) props[key],
    };
    return Place(
      parts.isEmpty ? 'Map result' : parts.first,
      coordinate(feature['geometry']['coordinates']),
      parts.skip(1).join(', '),
      props['osm_value'] ?? '',
      props['opening_hours'] ?? '',
      props['phone'] ?? '',
    );
  }
}

enum Nearby {
  fuel('Fuel', 'amenity:fuel'),
  food('Restaurants', 'amenity:restaurant'),
  groceries('Supermarkets', 'shop:supermarket'),
  pharmacy('Pharmacies', 'amenity:pharmacy'),
  hospital('Hospitals', 'amenity:hospital'),
  atm('ATMs', 'amenity:atm'),
  hotel('Hotels', 'tourism:hotel'),
  cafe('Cafés', 'amenity:cafe'),
  school('Schools', 'amenity:school'),
  bank('Banks', 'amenity:bank'),
  repair('Repairs', 'shop:car_repair'),
  toilets('Toilets', 'amenity:toilets'),
  parking('Parking', 'amenity:parking');

  const Nearby(this.label, this.tag);
  final String label, tag;
}

const metresBetween = Distance();
final _separators = RegExp(r'[\s.,_–-]+');
String _normalize(String s) =>
    s.toLowerCase().replaceAll(_separators, ' ').trim();

// Curated search aliases supplement the geographic gazetteer and Photon.
// Address and coordinate sources are recorded in README.md.
const campus = Place(
  'LNBTI Japanese IT University',
  LatLng(6.8453124, 79.9364607),
  '278 High Level Road, Maharagama',
);
const _campusAliases = [
  'lnbti japanese it university maharagama',
  'lnbti main campus maharagama',
  'lanka nippon biztech institute maharagama',
  'lanka nippon biz tech institute maharagama',
];

List<Place> knownPlaces(String query) {
  final q = _normalize(query);
  if (q.length < 2) return [];
  final tokens = q.split(' ');
  final specific =
      tokens.any((word) => word.length >= 3 && 'lnbti'.startsWith(word)) ||
      tokens.contains('biztech') ||
      tokens.contains('nippon') && tokens.contains('lanka') ||
      tokens.contains('japanese') && tokens.contains('it');
  if (!specific) return [];
  return _campusAliases.any(
        (alias) => tokens.every(
          (word) => alias.split(' ').any((part) => part.startsWith(word)),
        ),
      )
      ? [campus]
      : [];
}

Future<List<Place>> localSearch(String query, LatLng centre) async {
  if (query.trim().length < 2) return [];
  final data = await rootBundle.loadString('assets/lk.tsv');
  return Isolate.run(() => matchLocal(data, query, centre));
}

// Search on the device so small villages and alternate spellings survive a
// network failure. Only calculate distances for records matching the query.
List<Place> matchLocal(String data, String query, LatLng centre) {
  final q = _normalize(query);
  if (q.length < 2) return [];
  final words = q.split(' ');
  final matches = <({int rank, double distance, Place place})>[];
  for (final line in data.split('\n')) {
    if (line.isEmpty) continue;
    final fields = line.split('\t');
    final names = [
      fields[0],
      if (fields[1].isNotEmpty) ...fields[1].split('|'),
    ];
    int rank = 4;
    for (final name in names) {
      final candidate = _normalize(name);
      if (candidate == q) {
        rank = 0;
        break;
      }
      if (candidate.startsWith(q)) {
        rank = 1;
      } else if (rank > 1 && candidate.contains(' $q')) {
        rank = 2;
      } else if (rank > 2 && q.length >= 3 && candidate.contains(q)) {
        rank = 3;
      }
    }
    if (rank == 4 && words.length > 1) {
      final district = _normalize(fields[2]);
      final name = _normalize(fields[0]);
      if (words.every(
            (word) => district.contains(word) || name.contains(word),
          ) &&
          words.any(
            (word) => name.startsWith(word) && !district.contains(word),
          )) {
        rank = 1;
      }
    }
    if (rank == 4) continue;
    final point = LatLng(double.parse(fields[3]), double.parse(fields[4]));
    final kind = switch (fields[5]) {
      'P' => 'Settlement',
      'A' => 'Area',
      'H' => 'Water feature',
      'T' => 'Terrain',
      'S' => 'Landmark',
      _ => 'Locality',
    };
    final p = Place(fields[0], point, '${fields[2]} · $kind');
    matches.add((
      rank: rank * 2 + (fields[5] == 'P' ? 0 : 1),
      distance: metresBetween(centre, point),
      place: p,
    ));
  }
  matches.sort(
    (a, b) => a.rank != b.rank
        ? a.rank.compareTo(b.rank)
        : a.distance.compareTo(b.distance),
  );
  return [
    ...knownPlaces(query),
    for (final item in matches.take(24)) item.place,
  ];
}

List<Place> combinePlaces(
  List<Place> online,
  List<Place> local, {
  String? query,
  LatLng? centre,
}) {
  final result = <Place>[];
  for (final p in [...online, ...local]) {
    final name = _normalize(p.name);
    if (result.any(
      (item) =>
          _normalize(item.name) == name &&
          metresBetween(item.point, p.point) < 85,
    )) {
      continue;
    }
    result.add(p);
  }
  if (query != null && centre != null) {
    // Promote exact names, keeping provider relevance for fuzzy matches.
    final exact =
        result.where((p) => _normalize(p.name) == _normalize(query)).toList()
          ..sort(
            (a, b) => metresBetween(
              centre,
              a.point,
            ).compareTo(metresBetween(centre, b.point)),
          );
    return [...exact, ...result.where((p) => !exact.contains(p))];
  }
  return result;
}
