import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import 'signals.dart';
import 'trips.dart';

int roadKey(LatLng p) =>
    (p.latitude * 100000).round() * 1000000 +
    ((p.longitude - 79) * 100000).round();

class RoadReport {
  double total = 0,
      main = 0,
      other = 0,
      narrow = 0,
      wide = 0,
      paved = 0,
      unpaved = 0;
  int turns = 0, crossings = 0;
  String percent(double m) =>
      total == 0 ? '—' : '${(100 * m / total).clamp(0, 100).round()}%';

  static RoadReport measure(
    List<LatLng> points,
    Map<int, int> tags,
    List<LatLng> rail,
  ) {
    final r = RoadReport();
    const distance = Distance(roundResult: false);
    double lastTurn = -50;
    for (int i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final len = distance(a, b);
      if (len < 0.1) continue;
      r.total += len;
      final x = tags[roadKey(a)], y = tags[roadKey(b)];
      if (x != null && y != null) {
        // Only classify an edge when both endpoints agree.
        final flags = x | y;
        if (flags & 3 == 1) r.main += len;
        if (flags & 3 == 2) r.other += len;
        if (flags & 12 == 4) r.paved += len;
        if (flags & 12 == 8) r.unpaved += len;
        if (flags & 48 == 16) r.narrow += len;
        if (flags & 48 == 32) r.wide += len;
      }
      if (i + 1 < points.length &&
          r.total - lastTurn > 25 &&
          len >= 3 &&
          distance(b, points[i + 1]) >= 3) {
        final diff =
            (distance.bearing(b, points[i + 1]) -
                    distance.bearing(a, b) +
                    540) %
                360 -
            180;
        if (diff.abs() >= 60) {
          r.turns++;
          lastTurn = r.total;
        }
      }
    }
    r.crossings = RouteSignals(rail).match(points).length;
    return r;
  }
}

RoadReport decodeRoads(List<LatLng> path, Uint8List blob, String crossings) {
  final wanted = path.map(roadKey).toSet();
  final tags = <int, int>{};
  final bytes = gzip.decode(blob);
  int k = 0, i = 0;
  final maxKey = wanted.isEmpty ? 0 : wanted.reduce(math.max);
  while (i < bytes.length && k <= maxKey) {
    int shift = 0;
    int b;
    do {
      b = bytes[i++];
      k += (b & 127) << shift;
      shift += 7;
    } while (b >= 128);
    final label = bytes[i++];
    if (wanted.contains(k)) tags[k] = label;
  }
  final rail = [
    for (final line in crossings.trim().split('\n'))
      if (line.contains(','))
        LatLng(
          double.parse(line.split(',')[0]),
          double.parse(line.split(',')[1]),
        ),
  ];
  return RoadReport.measure(path, tags, rail);
}

Future<RoadReport> computeRoads(List<LatLng> path) async {
  final asset = await rootBundle.load('assets/roads.gz');
  final blob = asset.buffer.asUint8List(
    asset.offsetInBytes,
    asset.lengthInBytes,
  );
  final crossings = await rootBundle.loadString('assets/crossings.txt');
  return Isolate.run(() => decodeRoads(path, blob, crossings));
}

final _reports = Expando<Future<RoadReport>>();
Future<void> showRoadReport(BuildContext context, Drive drive) async {
  final report = _reports[drive] ??= computeRoads(drive.path);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: FutureBuilder<RoadReport>(
          future: report,
          builder: (c, s) {
            if (s.hasError) {
              return const Text('Road data unavailable for this route.');
            }
            if (!s.hasData) return const LinearProgressIndicator();
            final r = s.data!;
            final colors = Theme.of(ctx).colorScheme;
            Widget bar(
              String label,
              double a,
              String first,
              double b,
              String second,
            ) {
              final missing = math.max(0.0, r.total - a - b);
              return Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        height: 10,
                        child: Row(
                          children: [
                            for (final item in [
                              (a, colors.primary),
                              (b, colors.tertiary),
                              (missing, colors.surfaceContainerHighest),
                            ])
                              if (item.$1 > 0)
                                Expanded(
                                  flex: math.max(1, (item.$1 * 100).round()),
                                  child: ColoredBox(
                                    color: item.$2,
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '$first ${r.percent(a)}  ·  $second ${r.percent(b)}  ·  Unknown ${r.percent(missing)}',
                    ),
                  ],
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Road conditions',
                  style: Theme.of(ctx).textTheme.headlineSmall,
                ),
                Text('Selected route · ${distanceLabel(drive.metres)}'),
                bar('Road class', r.main, 'Main', r.other, 'Other'),
                bar('Surface', r.paved, 'Paved', r.unpaved, 'Unpaved'),
                bar('Width', r.narrow, 'Narrow', r.wide, 'Wider'),
                const SizedBox(height: 18),
                for (final row in [
                  (
                    Icons.traffic,
                    'Mapped signals',
                    routeSignals.forPath(drive.path).length,
                  ),
                  (Icons.train, 'Rail crossings nearby', r.crossings),
                  (Icons.turn_sharp_right, 'Sharp direction changes', r.turns),
                ])
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(row.$1),
                    title: Text(row.$2),
                    trailing: Text(
                      '${row.$3}',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                const Text(
                  'Estimated from Sri Lankan OpenStreetMap data. Narrow means tagged narrow or under 4 m. Unknown includes missing or conflicting data. Crossings and lights within 15 m may be on another road. No live conditions.',
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
