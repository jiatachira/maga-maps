import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'journey.dart';
import 'catalog.dart';
import 'trips.dart';
import 'panels.dart';
import 'logbook.dart';

typedef StopOption = ({Place place, double ahead, double gap});
List<StopOption> along(
  Journey route,
  double start,
  Iterable<Place> places,
  double until,
) {
  final items = <StopOption>[];
  for (final place in places) {
    double best = double.infinity, where = start;
    for (double at = start; at <= until; at += 40) {
      final d = metresBetween(route.at(at).point, place.point);
      if (d < best) {
        best = d;
        where = at;
      }
    }
    if (best <= 1500 &&
        where > start &&
        !items.any((e) => metresBetween(e.place.point, place.point) < 35)) {
      items.add((place: place, ahead: where - start, gap: best));
    }
  }
  items.sort((a, b) => (a.ahead + a.gap * 2).compareTo(b.ahead + b.gap * 2));
  return items;
}

class AlongPage extends StatefulWidget {
  const AlongPage(
    this.api,
    this.journey,
    this.from,
    this.end,
    this.stops,
    this.mode,
    this.narrow,
    this.preference,
    this.vehicle,
    this.remaining, {
    this.initial,
    this.catalog,
    this.remainingLitres,
    super.key,
  });
  final TripApi api;
  final Journey journey;
  final double from;
  final Place end;
  final List<Place> stops;
  final TravelMode mode;
  final bool narrow;
  final Preference preference;
  final Vehicle vehicle;
  final Progress remaining;
  final Nearby? initial;
  final PlaceCatalog? catalog;
  final double? remainingLitres;
  @override
  State<AlongPage> createState() => _AlongState();
}

class _AlongState extends State<AlongPage> {
  late Nearby selected =
      widget.initial ??
      (widget.mode == TravelMode.walk ? Nearby.food : Nearby.fuel);
  List<StopOption> options = [];
  int epoch = 0;
  double offset = 0;
  String? message;
  bool busy = false;
  double get limit => math.min(
    widget.journey.length,
    widget.from +
        (widget.stops.isEmpty
            ? widget.remaining.left
            : widget
                  .journey
                  .drive
                  .legs[widget.journey.drive.legs.length -
                      widget.stops.length -
                      1]
                  .locate(widget.remaining.snapped)
                  .left),
  );
  @override
  void initState() {
    super.initState();
    search();
  }

  Future<void> search() async {
    final id = ++epoch;
    setState(() {
      busy = true;
      options = [];
      message = null;
    });
    final a = widget.from + offset, b = math.min(limit, a + 6000);
    try {
      final centre = widget.journey.at((a + b) / 2).point;
      final places =
          await widget.catalog?.lookup(
            selected.tag.split(':').last,
            centre,
            radius: 4000,
          ) ??
          <Place>[];
      if (!mounted || epoch != id) return;
      if (places.isNotEmpty) {
        setState(() => options = along(widget.journey, a, places, b));
      }
      try {
        final online = await widget.api.nearby(selected, centre);
        places.addAll(online);
      } catch (_) {
        if (places.isEmpty) rethrow;
      }
      if (!mounted || epoch != id) return;
      options = along(widget.journey, a, places, b);
      if (options.isEmpty) message = 'No matching places on this stretch.';
    } catch (_) {
      if (id == epoch) message = 'Search unavailable. Try again.';
    } finally {
      if (mounted && id == epoch) setState(() => busy = false);
    }
  }

  Future<String> estimate(Place p) async {
    try {
      final roads = await widget.api.routes(
        Place('Here', widget.remaining.snapped),
        widget.end,
        mode: widget.mode,
        avoidNarrow: widget.narrow,
        stops: [p, ...widget.stops],
        explore: false,
      );
      final route = roads[preferred(roads, widget.preference, widget.vehicle)];
      final extra = route.metres - widget.remaining.left;
      final time = (route.seconds - widget.remaining.seconds) / 60;
      final available = widget.remainingLitres;
      String check = '';
      if (selected == Nearby.fuel &&
          available != null &&
          route.legs.length >= 2) {
        final leg = route.legs.first;
        final litres = leg.fuel(widget.vehicle);
        check =
            '${distanceLabel(leg.metres)} to station · ~${litres.toStringAsFixed(2)} L needed\n${litres > available ? "Beyond your estimated fuel range" : "Within estimated range, before reserve"}\n';
      }
      return '${check}Route change  ${extra >= 0 ? "+" : "−"}${distanceLabel(extra.abs())}  ·  ${time >= 0 ? "+" : ""}${time.round()} min';
    } catch (_) {
      return 'Could not calculate a safe route via this stop.';
    }
  }

  Future<void> view(StopOption item) async {
    final change = estimate(item.place);
    final selected = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(item.place.name, style: title),
              Text(item.place.detail),
              TraceMap([item.place.point]),
              FutureBuilder<String>(
                future: change,
                builder: (_, s) => s.hasData
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(s.data!),
                      )
                    : const LinearProgressIndicator(),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Add stop'),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == true && mounted) Navigator.pop(context, item.place);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Along your route')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Wrap(
            spacing: 6,
            children: [
              for (final n in [
                Nearby.fuel,
                Nearby.food,
                Nearby.atm,
                Nearby.repair,
                Nearby.hospital,
                Nearby.parking,
                Nearby.toilets,
              ])
                ChoiceChip(
                  avatar: Icon(n.icon, size: 16),
                  label: Text(n.label),
                  selected: n == selected,
                  onSelected: (_) {
                    selected = n;
                    search();
                  },
                ),
            ],
          ),
          Row(
            children: [
              IconButton(
                tooltip: 'Earlier',
                onPressed: offset == 0
                    ? null
                    : () {
                        offset -= 6000;
                        search();
                      },
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  '${distanceLabel(offset)} – ${distanceLabel(math.max(0, math.min(limit - widget.from, offset + 6000)))} ahead',
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                tooltip: 'Further ahead',
                onPressed: widget.from + offset + 6000 >= limit
                    ? null
                    : () {
                        offset += 6000;
                        search();
                      },
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (selected == Nearby.fuel && widget.remainingLitres != null)
            Text(
              'Estimated range ${(widget.remainingLitres! * widget.vehicle.kmpl).floor()} km · Select a station to check the detour.',
            ),
          if (busy) const LinearProgressIndicator(),
          if (message != null)
            TextButton(onPressed: search, child: Text(message!)),
          for (final item in options)
            ListTile(
              leading: Icon(selected.icon),
              title: Text(item.place.name),
              subtitle: Text(
                '${distanceLabel(item.ahead + offset)} ahead · ${distanceLabel(item.gap)} from route',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => view(item),
            ),
        ],
      ),
    ),
  );
}
