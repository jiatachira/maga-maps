import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'places.dart';

final _spaces = RegExp(r'[\s.,_–-]+');
String _key(String s) => s.toLowerCase().replaceAll(_spaces, ' ').trim();

String searchPhrase(String input) {
  const aliases = {
    'kolamba': 'colombo',
    'kolomba': 'colombo',
    'kolombo': 'colombo',
    'colombo': 'colombo',
    'කොළඹ': 'colombo',
    'mahargama': 'maharagama',
    'mahara gama': 'maharagama',
    'nuge goda': 'nugegoda',
    'nugeoda': 'nugegoda',
    'mahanuwara': 'kandy',
    'nuwara': 'kandy',
    'gaalla': 'galle',
    'galla': 'galle',
    'meegamuwa': 'negombo',
    'negambo': 'negombo',
    'jaffna': 'jaffna',
    'yapanaya': 'jaffna',
  };
  final q = _key(input);
  if (aliases.containsKey(q)) return aliases[q]!;
  return q.split(' ').map((s) => s == 'nuwara' ? s : aliases[s] ?? s).join(' ');
}

Nearby? categoryQuery(String query) {
  final q = _key(query).replaceFirst(RegExp(r' (near me|nearby|near by)$'), '');
  const terms = {
    'petrol shed': Nearby.fuel,
    'petrol station': Nearby.fuel,
    'fuel station': Nearby.fuel,
    'gas station': Nearby.fuel,
    'food': Nearby.food,
    'restaurant': Nearby.food,
    'kama': Nearby.food,
    'coffee': Nearby.cafe,
    'cafe': Nearby.cafe,
    'bank': Nearby.bank,
    'atm': Nearby.atm,
    'hotel': Nearby.hotel,
    'pharmacy': Nearby.pharmacy,
    'hospital': Nearby.hospital,
    'school': Nearby.school,
    'supermarket': Nearby.groceries,
    'garage': Nearby.repair,
  };
  return terms[q] ?? Nearby.values.where((v) => _key(v.label) == q).firstOrNull;
}

// One insertion, deletion, substitution or adjacent transposition.
bool oneEdit(String a, String b) {
  if ((a.length - b.length).abs() > 1 || a.length < 5) return false;
  if (a.length > b.length) {
    final tmp = a;
    a = b;
    b = tmp;
  }
  int i = 0;
  while (i < a.length && a[i] == b[i]) {
    i++;
  }
  if (i == a.length) return true;
  if (a.length != b.length) return a.substring(i) == b.substring(i + 1);
  return a.substring(i + 1) == b.substring(i + 1) ||
      i + 1 < a.length &&
          a[i] == b[i + 1] &&
          a[i + 1] == b[i] &&
          a.substring(i + 2) == b.substring(i + 2);
}

class _Row {
  _Row(this.raw, this.lat, this.lon, this.name, this.words);
  final String raw, name, words;
  final double lat, lon;
  Place get place {
    final s = raw.split('\t');
    return Place(s[3], LatLng(lat, lon), s[4], s[2], s[5], s[6]);
  }
}

class PlaceIndex {
  final _rows = <_Row>[];
  final _cells = <(int, int), List<_Row>>{};
  int get length => _rows.length;
  PlaceIndex(String data) {
    for (final line in const LineSplitter().convert(data)) {
      final s = line.split('\t');
      if (s.length != 8 || s[3].isEmpty) {
        throw const FormatException('Malformed place');
      }
      final lat = double.parse(s[0]), lon = double.parse(s[1]);
      if (!(lat > 5.8 && lat < 10 && lon > 79 && lon < 82.1)) {
        throw const FormatException('Outside catalogue bounds');
      }
      final name = _key(s[3]);
      final row = _Row(
        line,
        lat,
        lon,
        name,
        _key('$name ${s[7]} ${s[2]} ${s[4]}'),
      );
      _rows.add(row);
      (_cells[((lat * 100).floor(), (lon * 100).floor())] ??= []).add(row);
    }
  }
  double _dist(_Row r, LatLng p) {
    final a = r.lat - p.latitude, b = r.lon - p.longitude;
    return a * a + b * b;
  }

  List<Place> around(LatLng p, double radius, {String kind = ''}) {
    final d = radius / 109000;
    final nearby = <_Row>[];
    final kinds = kind.split('|').toSet();
    for (
      int i = ((p.latitude - d) * 100).floor();
      i <= ((p.latitude + d) * 100).floor();
      i++
    ) {
      for (
        int j = ((p.longitude - d) * 100).floor();
        j <= ((p.longitude + d) * 100).floor();
        j++
      ) {
        final rows = _cells[(i, j)];
        if (rows != null) {
          nearby.addAll(
            rows.where(
              (r) =>
                  _dist(r, p) <= d * d &&
                  (kind.isEmpty || kinds.contains(r.raw.split('\t')[2])),
            ),
          );
        }
      }
    }
    nearby.sort((a, b) => _dist(a, p).compareTo(_dist(b, p)));
    return [for (final r in nearby.take(280)) r.place];
  }

  List<Place> search(String input, LatLng p) {
    final q = searchPhrase(input);
    if (q.length < 2) return [];
    final words = q.split(' ');
    final matches = <({int score, double distance, _Row row})>[];
    for (final r in _rows) {
      final int rank;
      if (r.name == q) {
        rank = 0;
      } else if (r.name.startsWith(q)) {
        rank = 1;
      } else if (q.length >= 3 &&
          r.words.contains(q) &&
          (r.name.contains(q) || r.words.contains(' $q'))) {
        rank = 2;
      } else if (words.length > 1 && words.every(r.words.contains)) {
        rank = 3;
      } else if (q.length >= 5 &&
          (r.name.length - q.length).abs() <= 1 &&
          oneEdit(q, r.name)) {
        rank = 4;
      } else {
        continue;
      }
      matches.add((score: rank, distance: _dist(r, p), row: r));
    }
    matches.sort(
      (a, b) => a.score != b.score
          ? a.score.compareTo(b.score)
          : a.distance.compareTo(b.distance),
    );
    return [for (final m in matches.take(24)) m.row.place];
  }
}

PlaceIndex decodeCatalog(Uint8List data, Json meta) {
  if (meta['schema'] != 1 ||
      data.length != meta['size'] ||
      sha256.convert(data).toString() != meta['sha256']) {
    throw const FormatException('Invalid catalogue');
  }
  final index = PlaceIndex(utf8.decode(gzip.decode(data)));
  if (index.length != meta['rows'] || index.length == 0) {
    throw const FormatException('Incomplete catalogue');
  }
  return index;
}

typedef _Query = (SendPort, String, LatLng, double);
void _worker((SendPort, Uint8List, Json, String) init) {
  // Index the existing town list once, keeping text input off the UI thread.
  final towns = <String, List<Place>>{};
  for (final line in const LineSplitter().convert(init.$4)) {
    final f = line.split('\t');
    if (f.length < 6 || f[5] != 'P') continue;
    final point = LatLng(double.parse(f[3]), double.parse(f[4]));
    final town = Place(f[0], point, '${f[2]} · Settlement');
    (towns[_key(f[0])] ??= []).add(town);
  }
  final index = decodeCatalog(init.$2, init.$3);
  final port = ReceivePort();
  init.$1.send(port.sendPort);
  port.listen((message) {
    final (reply, q, p, radius) = message as _Query;
    if (radius > 0) {
      reply.send(index.around(p, radius, kind: q));
      return;
    }
    final query = searchPhrase(q);
    final list = index.search(query, p);
    final exact = towns[query] ?? [];
    final suggestions = <Place>[];
    if (exact.isEmpty && !query.contains(' ')) {
      for (final e in towns.entries) {
        if (e.key.startsWith(query) ||
            (query.length >= 6 && list.isEmpty && oneEdit(query, e.key))) {
          suggestions.addAll(e.value);
          if (suggestions.length >= 20) break;
        }
      }
      suggestions.sort(
        (a, b) =>
            metresBetween(p, a.point).compareTo(metresBetween(p, b.point)),
      );
    }
    reply.send([
      ...exact,
      ...list.take(5),
      ...suggestions.take(3),
      ...list.skip(5),
    ]);
  });
}

class PlaceCatalog {
  PlaceCatalog(this.client);
  final http.Client client;
  final _ready = Completer<SendPort?>();
  Isolate? _isolate;
  bool _closed = false;
  static const base =
      'https://raw.githubusercontent.com/jiatachira/maga-maps/main/assets';
  Future<void> start() async {
    try {
      final Json meta = jsonDecode(
        await rootBundle.loadString('assets/pois.json'),
      );
      final asset = await rootBundle.load('assets/pois.gz');
      final bundle = asset.buffer.asUint8List(
        asset.offsetInBytes,
        asset.lengthInBytes,
      );
      Directory? dir;
      try {
        final info = await const MethodChannel('lk.maga.maga/updates')
            .invokeMapMethod<String, String>('info');
        if (info?['catalog'] != null) dir = Directory(info!['catalog']!);
      } catch (_) {}
      if (dir != null) {
        try {
          final Json cached = jsonDecode(
            await File('${dir.path}/current.json').readAsString(),
          );
          if (cached['bundle'] == meta['sha256'] &&
              RegExp(r'^[0-9a-f]{64}$').hasMatch(cached['sha256'])) {
            final bytes = await File('${dir.path}/${cached["sha256"]}.gz')
                .readAsBytes();
            await _launch(bytes, cached);
          }
        } catch (_) {}
      }
      if (!_ready.isCompleted) await _launch(bundle, meta);
      if (dir != null && !_closed) await refresh(dir, meta);
    } catch (_) {
      if (!_ready.isCompleted) _ready.complete(null);
    }
  }

  Future<void> _launch(Uint8List data, Json meta) async {
    final towns = await rootBundle.loadString('assets/lk.tsv');
    if (_closed) return;
    final response = ReceivePort();
    try {
      final worker = await Isolate.spawn(_worker, (
        response.sendPort,
        data,
        meta,
        towns,
      ), onError: response.sendPort);
      try {
        final port = await response.first.timeout(const Duration(seconds: 35));
        if (port is! SendPort || _closed) {
          throw const FormatException('Index unavailable');
        }
        _isolate = worker;
        _ready.complete(port);
      } catch (_) {
        worker.kill(priority: Isolate.immediate);
        rethrow;
      }
    } finally {
      response.close();
    }
  }

  Future<void> refresh(Directory dir, Json bundle) async {
    final prefs = SharedPreferencesAsync();
    const key = 'placesCheckedAt';
    final now = clock.now().millisecondsSinceEpoch;
    final age = now - (await prefs.getInt(key) ?? 0);
    if (age >= 0 && age < Duration.millisecondsPerDay) return;
    final response = await client
        .get(Uri.parse('$base/pois.json'))
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return;
    final Json meta = jsonDecode(response.body);
    final hash = meta['sha256'] as String;
    if (meta['schema'] != 1 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        meta['size'] < 1 ||
        meta['size'] > 24000000 ||
        meta['rows'] < 10000) {
      return;
    }
    await dir.create(recursive: true);
    final pointer = File('${dir.path}/current.json');
    if (hash != bundle['sha256']) {
      final file = File('${dir.path}/$hash.gz');
      if (!await file.exists() ||
          sha256.convert(await file.readAsBytes()).toString() != hash) {
        final payload = await client
            .get(Uri.parse('$base/pois.gz'))
            .timeout(const Duration(minutes: 3));
        if (payload.statusCode != 200 || _closed) return;
        final bytes = payload.bodyBytes;
        await Isolate.run(() => decodeCatalog(bytes, meta).length);
        await File('${file.path}.part')
            .writeAsBytes(bytes, flush: true)
            .then((f) => f.rename(file.path));
      }
      await File('${pointer.path}.part')
          .writeAsString(
            jsonEncode({...meta, 'bundle': bundle['sha256']}),
            flush: true,
          )
          .then((f) => f.rename(pointer.path));
    } else if (await pointer.exists()) {
      await pointer.delete();
    }
    await prefs.setInt(key, now);
    await for (final f in dir.list()) {
      if (f.path.endsWith('.gz') && !f.path.endsWith('$hash.gz')) {
        await f.delete();
      }
    }
  }

  Future<List<Place>> lookup(String q, LatLng p, {double radius = 0}) async {
    final reply = ReceivePort();
    try {
      final port = await _ready.future;
      if (port == null || _closed) return [];
      port.send((reply.sendPort, q, p, radius));
      return await reply.first.timeout(const Duration(seconds: 5))
          as List<Place>;
    } catch (_) {
      return [];
    } finally {
      reply.close();
    }
  }

  void dispose() {
    _closed = true;
    if (!_ready.isCompleted) _ready.complete(null);
    _isolate?.kill(priority: Isolate.immediate);
  }
}
