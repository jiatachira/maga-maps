import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;

import 'trip_record.dart';
import 'street_tiles.dart';
import 'trips.dart';

class TripLog {
  TripLog(this.data);
  final Json data;
  DateTime get date => DateTime.parse(data['time']);
  Place get end => Place.fromJson(data['end']);
  bool get bike => data['bike'];
  List<LatLng> get points => [for (final xy in data['path']) coordinate(xy)];
  List<Place> get stops => [for (final s in data['stops']) Place.fromJson(s)];
  factory TripLog.capture(
    TripRecord t,
    DateTime finish,
    Place end,
    List<Place> stops,
    bool bike,
    String profile,
    Vehicle v,
  ) {
    final fuel =
        t.metres / 1000 / v.kmpl + t.stopped.inMilliseconds / 3600000 * v.idle;
    return TripLog({
      'time': finish.toIso8601String(),
      'end': end.toJson(),
      'stops': stops.map((s) => s.toJson()).toList(),
      'bike': bike,
      'profile': profile,
      'km': t.metres / 1000,
      'seconds': t.elapsed(finish).inSeconds,
      'moving': t.moving.inSeconds,
      'idle': t.stopped.inSeconds,
      'fuel': fuel,
      'cost': fuel * v.price,
      'path': [
        for (final p in t.trace) [p.longitude, p.latitude],
      ],
    });
  }
}

class Journal {
  Journal(this.storage);
  final SharedPreferencesAsync storage;
  List<TripLog> trips = [];
  Json? parking;
  Future<void> read() async {
    final values = await storage.getStringList('tripHistory') ?? [];
    trips = [for (final v in values) TripLog(jsonDecode(v))];
    final saved = await storage.getString('parking');
    if (saved != null) parking = jsonDecode(saved);
  }

  Future<void> write() => storage.setStringList('tripHistory', [
    for (final t in trips) jsonEncode(t.data),
  ]);
  Future<void> park(Json? data) async {
    if (data == null) {
      await storage.remove('parking');
    } else {
      await storage.setString('parking', jsonEncode(data));
    }
    parking = data;
  }
}

class TraceMap extends StatelessWidget {
  const TraceMap(this.points, {super.key, this.parking = false});
  final List<LatLng> points;
  final bool parking;
  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) return const Text('No recorded positions');
    final bounds = LatLngBounds.fromPoints(points);
    return SizedBox(
      height: 260,
      child: Stack(
        children: [
          FlutterMap(
            options: MapOptions(
              initialCenter: points.last,
              initialZoom: 17,
              initialCameraFit: points.length > 1
                  ? CameraFit.bounds(
                      bounds: bounds,
                      padding: const EdgeInsets.all(34),
                      maxZoom: 17,
                    )
                  : null,
              maxZoom: 19,
            ),
            children: [
              TileLayer(
                urlTemplate: TripApi.tiles,
                userAgentPackageName: 'lk.maga.maga',
                tileDisplay: const TileDisplay.instantaneous(),
                tileBuilder: streetTile,
              ),
              if (points.length > 1)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: points,
                      color: const Color(0xff3765ef),
                      strokeWidth: 5,
                      borderStrokeWidth: 1.5,
                      borderColor: Colors.white,
                    ),
                  ],
                ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: points.first,
                    child: const Icon(Icons.trip_origin, color: Colors.green),
                  ),
                  Marker(
                    point: points.last,
                    child: Icon(
                      parking ? Icons.local_parking : Icons.flag,
                      color: Colors.red,
                      size: 30,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const Positioned(
            bottom: 3,
            left: 4,
            child: ColoredBox(
              color: Colors.white,
              child: Text(
                '© OpenStreetMap contributors',
                style: TextStyle(fontSize: 11, color: Colors.black),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class HistoryPage extends StatefulWidget {
  const HistoryPage(this.book, {super.key});
  final Journal book;
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  String period = 'Month', vehicle = 'All';
  Future<void> remove(TripLog trip) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this trip?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    final i = widget.book.trips.indexOf(trip);
    if (i < 0) return;
    setState(() => widget.book.trips.removeAt(i));
    try {
      await widget.book.write();
    } catch (_) {
      if (mounted) {
        setState(() => widget.book.trips.insert(i, trip));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Could not delete trip.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), today = DateUtils.dateOnly(DateTime.now());
    final start = switch (period) {
      'Day' => today,
      'Week' => today.subtract(Duration(days: today.weekday - 1)),
      'Month' => DateTime(now.year, now.month),
      _ => DateTime(1970),
    };
    final list = widget.book.trips
        .where(
          (t) =>
              !t.date.isBefore(start) &&
              (vehicle == 'All' || t.bike == (vehicle == 'Bike')),
        )
        .toList();
    double sum(String key) =>
        list.fold(0.0, (a, t) => a + (t.data[key] as num));
    String time(String key) => tripTime(Duration(seconds: sum(key).toInt()));
    return Scaffold(
      appBar: AppBar(title: const Text('Trip history')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 7,
              children: [
                for (final s in ['Day', 'Week', 'Month', 'All'])
                  ChoiceChip(
                    label: Text(s),
                    selected: s == period,
                    onSelected: (_) => setState(() => period = s),
                  ),
              ],
            ),
            SegmentedButton<String>(
              segments: [
                for (final s in ['All', 'Car', 'Bike'])
                  ButtonSegment(value: s, label: Text(s)),
              ],
              selected: {vehicle},
              onSelectionChanged: (s) => setState(() => vehicle = s.first),
            ),
            const SizedBox(height: 14),
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${list.length} trips   ·   ${sum("km").toStringAsFixed(1)} km',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    Text(
                      'Total  ${time("seconds")}\nDriving  ${time("moving")}     Stopped  ${time("idle")}\nEstimated  ${sum("fuel").toStringAsFixed(2)} L  ·  LKR ${sum("cost").round()}',
                    ),
                  ],
                ),
              ),
            ),
            const Text('Current calendar period · Stored on this device'),
            for (final t in list)
              ExpansionTile(
                key: ObjectKey(t),
                leading: Icon(
                  t.bike ? Icons.two_wheeler : Icons.directions_car,
                ),
                title: Text(t.end.name),
                subtitle: Text(
                  '${stamp(t.date)} · ${t.data["profile"]} · ${t.data["km"].toStringAsFixed(2)} km',
                ),
                children: [
                  TraceMap(t.points),
                  Text(
                    'Moving  ${tripTime(Duration(seconds: t.data["moving"]))}   Stopped  ${tripTime(Duration(seconds: t.data["idle"]))}\nEstimate  ${t.data["fuel"].toStringAsFixed(2)} L  ·  LKR ${t.data["cost"].round()}',
                  ),
                  Wrap(
                    children: [
                      TextButton.icon(
                        onPressed: () => Navigator.pop(context, t),
                        icon: const Icon(Icons.replay),
                        label: const Text('Plan again'),
                      ),
                      TextButton.icon(
                        onPressed: () => remove(t),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete'),
                      ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

String stamp(DateTime t) => t.toLocal().toString().substring(0, 16);

class ParkingPage extends StatefulWidget {
  const ParkingPage(this.book, this.locate, {this.point, super.key});
  final Journal book;
  final LatLng? point;
  final Future<LatLng?> Function() locate;
  @override
  State<ParkingPage> createState() => _ParkingState();
}

class _ParkingState extends State<ParkingPage> {
  late final old = widget.point == null ? widget.book.parking : null;
  late final slot = TextEditingController(text: old?['slot']);
  late String? photo = old?['photo'];
  List<LatLng>? path;
  String? status;
  bool busy = false;
  @override
  void dispose() {
    slot.dispose();
    super.dispose();
  }

  Future<void> task(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      status = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(
          () => status = 'Could not complete that action. Please retry.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final point = widget.point ?? (old == null ? null : coordinate(old!['xy']));
    return Scaffold(
      appBar: AppBar(title: const Text('Parking')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (status != null) Text(status!),
            if (point != null) ...[
              if (old != null)
                Text('Parked · ${stamp(DateTime.parse(old!["time"]))}'),
              TraceMap(path ?? [point], parking: true),
              const SizedBox(height: 12),
              TextField(
                controller: slot,
                decoration: const InputDecoration(
                  labelText: 'Floor, slot or landmark',
                ),
              ),
              if (photo != null)
                Image.memory(
                  base64Decode(photo!),
                  height: 180,
                  errorBuilder: (_, _, _) => const Text('Photo unavailable'),
                ),
              Wrap(
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: const Text('Choose photo'),
                    onPressed: () => task(() async {
                      final file = await ImagePicker().pickImage(
                        source: ImageSource.gallery,
                        maxWidth: 960,
                        maxHeight: 960,
                        imageQuality: 72,
                      );
                      if (file != null) {
                        final b = await file.readAsBytes();
                        if (b.length > 1500000) throw const FormatException();
                        if (mounted) setState(() => photo = base64Encode(b));
                      }
                    }),
                  ),
                  if (photo != null)
                    TextButton(
                      onPressed: () => setState(() => photo = null),
                      child: const Text('Remove photo'),
                    ),
                ],
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () => task(() async {
                        await widget.book.park({
                          'xy': [point.longitude, point.latitude],
                          'slot': slot.text,
                          'photo': photo,
                          'time':
                              old?['time'] ?? DateTime.now().toIso8601String(),
                        });
                        if (context.mounted) Navigator.pop(context);
                      }),
                child: Text(
                  old != null
                      ? 'Save changes'
                      : widget.book.parking != null
                      ? 'Replace parked location'
                      : 'Save parking',
                ),
              ),
              if (old != null) ...[
                OutlinedButton.icon(
                  icon: const Icon(Icons.directions_walk),
                  label: const Text('Find my vehicle'),
                  onPressed: () => task(() async {
                    final here = await widget.locate();
                    if (here == null) {
                      status = 'A fresh GPS position is needed.';
                      return;
                    }
                    if (metresBetween(here, point) < 12) {
                      status = 'You are near the parked location.';
                      return;
                    }
                    final walk = await walkingRoute(here, point);
                    path = walk.path;
                    status =
                        'Walk ${distanceLabel(walk.metres)} · ${durationLabel(walk.seconds)}';
                    walkSteps = walk.steps;
                  }),
                ),
                TextButton(
                  onPressed: () => task(() async {
                    await widget.book.park(null);
                    if (context.mounted) Navigator.pop(context);
                  }),
                  child: const Text('Clear parked location'),
                ),
                for (final s in walkSteps)
                  ListTile(
                    title: Text(s.instruction),
                    subtitle: Text(distanceLabel(s.metres)),
                  ),
              ],
            ] else
              const Text('No parking pin saved yet.'),
            if (widget.point == null)
              OutlinedButton(
                onPressed: () => task(() async {
                  final pos = await widget.locate();
                  if (!context.mounted) return;
                  if (pos == null) {
                    status = 'Check precise location access.';
                    return;
                  }
                  await Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          ParkingPage(widget.book, widget.locate, point: pos),
                    ),
                  );
                }),
                child: const Text('Park here using GPS'),
              ),
          ],
        ),
      ),
    );
  }

  List<LegStep> walkSteps = [];
}

Future<Drive> walkingRoute(LatLng here, LatLng parked) async {
  final client = http.Client();
  try {
    return await TripApi(client).walk(here, parked);
  } finally {
    client.close();
  }
}
