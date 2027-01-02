import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'journey.dart';
import 'trips.dart';

/// A suggestion compares two remaining paths from the same accepted GPS fix.
/// It never changes the selected route; the driver explicitly accepts it.
class LiveRouteOffer {
  const LiveRouteOffer({
    required this.drive,
    required this.match,
    required this.path,
    required this.labelPoint,
    required this.forkMetres,
    required this.distanceDelta,
    required this.secondsDelta,
  });

  final Drive drive;
  final Progress match;
  final List<LatLng> path;
  final LatLng labelPoint;
  final double forkMetres, distanceDelta, secondsDelta;

  bool get faster => secondsDelta <= -60;
  String get title => faster ? 'Faster route' : 'Shorter route';
  String get timeLabel {
    final mins = (secondsDelta / 60).round();
    return mins == 0
        ? 'Similar ETA'
        : '${mins < 0 ? '−' : '+'}${mins.abs()} min';
  }

  String get distanceComparison {
    final km = (distanceDelta.abs() / 1000).toStringAsFixed(1);
    if (km == '0.0') return 'Similar distance';
    return '${distanceDelta < 0 ? '−' : '+'}$km km';
  }

  String get summary => '$timeLabel · $distanceComparison';

  // Rank genuinely faster options first, then shorter options with comparable
  // ETA. The app shows both deltas rather than equating distance with time.
  static LiveRouteOffer? best(Iterable<LiveRouteOffer> offers) {
    final sorted = offers.toList()
      ..sort((a, b) {
        if (a.faster != b.faster) return a.faster ? -1 : 1;
        final first = a.faster
            ? a.secondsDelta.compareTo(b.secondsDelta)
            : a.distanceDelta.compareTo(b.distanceDelta);
        if (first != 0) return first;
        return a.faster
            ? a.distanceDelta.compareTo(b.distanceDelta)
            : a.secondsDelta.compareTo(b.secondsDelta);
      });
    return sorted.firstOrNull;
  }
}

class LiveRouteAdvisor {
  final _journeys = Expando<Journey>();
  Journey journey(Drive d) => _journeys[d] ??= Journey(d);

  LiveRouteOffer? compare({
    required Drive current,
    required Progress progress,
    required Drive alternative,
    required LatLng fix,
    required int pendingStops,
    required int speedKmh,
    bool walking = false,
  }) {
    if (identical(current, alternative) ||
        progress.offRoute ||
        progress.arrived ||
        progress.left < 250 ||
        alternative.path.length < 2 ||
        alternative.steps.isEmpty ||
        alternative.legs.length != pendingStops + 1 ||
        metresBetween(current.path.last, alternative.path.last) > 45) {
      return null;
    }
    final match = alternative.matchLeg(fix, 0, walking: walking);
    if (match.offRoute ||
        match.arrived ||
        match.gap > 30 ||
        metresBetween(progress.snapped, match.snapped) > 30 ||
        ((match.heading - progress.heading + 540) % 360 - 180).abs() > 60) {
      return null;
    }
    final delta = match.left - progress.left,
        seconds = match.seconds - progress.seconds;
    if (!delta.isFinite ||
        !seconds.isFinite ||
        (seconds > -60 && (delta > -150 || seconds > 120))) {
      return null;
    }

    final a = journey(current), b = journey(alternative);
    final offsetA = a.project(progress), offsetB = b.project(match);
    final horizon = math.min(
      2500.0,
      math.min(a.length - offsetA, b.length - offsetB),
    );
    final safeAdvance = math.max(walking ? 45.0 : 100.0, speedKmh / 3.6 * 7);
    if (horizon < safeAdvance + 90) return null;
    // Compare equal distances from each snapped fix: only show a sustained
    // branch ahead, not the same geometry with different provider estimates,
    // a parallel road behind us, or a last-second turn.
    double gap(double metres) => Journey.distance(
      a.at(offsetA + metres).point,
      b.at(offsetB + metres).point,
    );
    if (gap(0) > 30 || gap(20) > 35) return null;
    double? fork;
    for (double m = 20; m + 60 <= horizon; m += 20) {
      if (gap(m) > 30 && gap(m + 30) > 35 && gap(m + 60) > 40) {
        fork = math.max(0, m - 60);
        break;
      }
    }
    if (fork == null || fork < safeAdvance) return null;
    final point = b.at(offsetB + fork + 110);
    return LiveRouteOffer(
      drive: alternative,
      match: match,
      path: [match.snapped, ...b.points.skip(b.at(offsetB).edge)],
      labelPoint: point.point,
      forkMetres: fork,
      distanceDelta: delta,
      secondsDelta: seconds,
    );
  }
}

/// Limits public routing requests during guidance. A stationary user will not
/// generate repeated calls; failures also consume the cooldown interval.
class LiveRouteRefresh {
  DateTime? _started, _last;
  LatLng? _point;
  bool get started => _started != null;
  void reset() {
    _started = null;
    _last = null;
    _point = null;
  }

  void start(DateTime now, LatLng point) {
    reset();
    _started = now;
    _point = point;
  }

  bool take(DateTime now, LatLng point) {
    if (_started == null || _point == null) {
      start(now, point);
      return false;
    }
    final last = _last;
    final interval = last == null
        ? const Duration(seconds: 30)
        : const Duration(minutes: 2);
    final movement = last == null ? 180 : 400;
    if (now.difference(last ?? _started!) < interval ||
        metresBetween(_point!, point) < movement) {
      return false;
    }
    _last = now;
    _point = point;
    return true;
  }
}

class RouteOfferBadge extends StatelessWidget {
  const RouteOfferBadge(this.offer, this.onSelect, {super.key});
  final LiveRouteOffer offer;
  final VoidCallback onSelect;
  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xff17675a),
    borderRadius: BorderRadius.circular(13),
    elevation: 4,
    child: InkWell(
      key: const ValueKey('live-route-map-badge'),
      borderRadius: BorderRadius.circular(13),
      onTap: onSelect,
      child: Semantics(
        button: true,
        label: '${offer.title}, ${offer.summary}. Use alternative route',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                offer.timeLabel,
                maxLines: 1,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                offer.distanceComparison,
                maxLines: 1,
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class RouteOfferCard extends StatelessWidget {
  const RouteOfferCard(this.offer, this.onSelect, this.onDismiss, {super.key});
  final LiveRouteOffer offer;
  final VoidCallback onSelect, onDismiss;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          const Icon(Icons.alt_route_rounded, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  offer.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
                Text(
                  offer.summary,
                  style: const TextStyle(fontSize: 12),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onSelect,
            key: const ValueKey('use-live-alternative'),
            child: const Text('Use route'),
          ),
          IconButton(
            onPressed: onDismiss,
            tooltip: 'Keep current route',
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }
}
