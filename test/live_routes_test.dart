import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:maga/live_routes.dart';
import 'package:maga/trips.dart';

const origin = LatLng(6.9000, 79.9),
    fork = LatLng(6.9060, 79.9),
    goal = LatLng(6.9170, 79.9);
Drive road(List<LatLng> path, double seconds) {
  final length = List.generate(
    path.length - 1,
    (i) => metresBetween(path[i], path[i + 1]),
  ).fold<double>(0, (a, b) => a + b);
  return Drive.fromDirections(length, seconds, path, [
    LegStep({
      'distance': length,
      'duration': seconds,
      'name': 'Road',
      'geometry': {
        'coordinates': [
          for (final p in path) [p.longitude, p.latitude],
        ],
      },
      'maneuver': {'type': 'depart'},
    }),
    LegStep({
      'distance': 0,
      'duration': 0,
      'name': '',
      'geometry': {
        'coordinates': [
          [path.last.longitude, path.last.latitude],
          [path.last.longitude, path.last.latitude],
        ],
      },
      'maneuver': {'type': 'arrive'},
    }),
  ]);
}

void main() {
  final current = road(const [
    origin,
    fork,
    LatLng(6.906, 79.9015),
    LatLng(6.915, 79.9015),
    goal,
  ], 420);
  final direct = road(const [origin, fork, goal], 420);
  final fast = road(const [origin, fork, goal], 260);
  final advisor = LiveRouteAdvisor();
  LiveRouteOffer? offer(
    Drive alternative, {
    LatLng fix = origin,
    int speed = 40,
    int stops = 0,
  }) => advisor.compare(
    current: current,
    progress: current.matchLeg(fix, 0),
    alternative: alternative,
    fix: fix,
    pendingStops: stops,
    speedKmh: speed,
  );
  test('similar ETA and shorter remaining distance produces a clearly labelled offer', () {
    final o = offer(direct)!;
    expect(o.title, 'Shorter route');
    expect(o.timeLabel, 'Similar ETA');
    expect(o.distanceComparison, '−0.2 km');
    expect(o.forkMetres, greaterThan(400));
    expect(o.path.first, origin);
    expect(o.path.last, goal);
  });
  test(
    'after moving compare remaining distance and seconds from the same fix',
    () {
      const position = LatLng(6.9020, 79.9);
      final o = offer(fast, fix: position)!;
      expect(o.match.left, lessThan(fast.metres));
      expect(
        o.distanceDelta,
        closeTo(o.match.left - current.matchLeg(position, 0).left, .0001),
      );
      expect(
        o.secondsDelta,
        closeTo(o.match.seconds - current.matchLeg(position, 0).seconds, .0001),
      );
      expect(o.title, 'Faster route');
      expect(o.timeLabel, startsWith('−'));
      expect(LiveRouteOffer.best([offer(direct)!, o]), o);
    },
  );
  test('no false duplicate, late turn, passed junction, slow detour or missing pending stop', () {
    expect(offer(road(current.path, 220)), isNull);
    expect(offer(direct, fix: const LatLng(6.9058, 79.9)), isNull);
    expect(offer(direct, fix: const LatLng(6.909, 79.9015)), isNull);
    expect(offer(road(direct.path, 800)), isNull);
    expect(offer(direct, stops: 1), isNull);
    expect(
      offer(road(const [origin, fork, LatLng(6.917, 79.903)], 250)),
      isNull,
    );
  });
  test('rate gate needs time and real movement; even failed queries consume cooldown', () {
    final refresh = LiveRouteRefresh(), start = DateTime(2027);
    refresh.start(start, origin);
    expect(refresh.take(start.add(const Duration(seconds: 29)), fork), false);
    expect(refresh.take(start.add(const Duration(seconds: 35)), origin), false);
    expect(refresh.take(start.add(const Duration(seconds: 35)), fork), true);
    expect(refresh.take(start.add(const Duration(seconds: 154)), goal), false);
    expect(refresh.take(start.add(const Duration(seconds: 155)), fork), false);
    expect(refresh.take(start.add(const Duration(seconds: 155)), goal), true);
  });
  testWidgets(
    'small screen badge and card show both differences; only intentional tap selects',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 600);
      addTearDown(t.view.reset);
      final o = offer(direct)!;
      int picks = 0, dismissals = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                RouteOfferCard(o, () => picks++, () => dismissals++),
                SizedBox(
                  width: 124,
                  height: 46,
                  child: RouteOfferBadge(o, () => picks++),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Similar ETA'), findsOneWidget);
      expect(find.text(o.summary), findsOneWidget);
      expect(picks, 0);
      expect(t.takeException(), isNull);
      await t.tap(find.byKey(const ValueKey('use-live-alternative')));
      expect(picks, 1);
      await t.tap(find.byTooltip('Keep current route'));
      expect(dismissals, 1);
      await t.tap(find.byKey(const ValueKey('live-route-map-badge')));
      expect(picks, 2);
    },
  );
}
