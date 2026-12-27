import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'motion.dart';
import 'trips.dart';
import 'logbook.dart';

/// One prompt at most per session and parking record. Input has already
/// passed MotionFilter. Require actual displacement as well as reported speed.
class PickupDetector {
  DateTime? near, last;
  Position? first;
  bool offered = false;
  void pause() {
    near = null;
    last = null;
    first = null;
  }

  bool observe(Position p, LatLng parked) {
    if (offered) return false;
    final now = p.timestamp;
    if (last != null &&
        (now.difference(last!).inMilliseconds > 3000 || !now.isAfter(last!))) {
      pause();
    }
    last = now;
    final gap = metresBetween(pointOf(p), parked);
    if (p.accuracy > 20 || speedKmh(p) == null) {
      pause();
      return false;
    }
    if (gap <= 30 && p.speed < 3) near = now;
    if (near == null ||
        now.difference(near!).inMinutes >= 5 ||
        p.speed <= 15 / 3.6) {
      first = null;
      return false;
    }
    first ??= p;
    if (now.difference(first!.timestamp).inSeconds >= 15 &&
        gap > 45 &&
        metresBetween(pointOf(first!), pointOf(p)) >= 45) {
      offered = true;
      return true;
    }
    return false;
  }
}

String parkingInfo(Json data) => [
  data['floor'],
  data['slot'],
  data['note'],
].whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');

enum ParkAction { clear }

class ParkCard extends StatelessWidget {
  const ParkCard(this.data, this.here, this.now, {super.key});
  final Json data;
  final LatLng? here;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final point = coordinate(data['xy']);
    final time = DateTime.tryParse(data['time'] ?? '')?.toLocal();
    final minutes = time == null
        ? 0
        : math.max(0, now.difference(time).inMinutes);
    final elapsed = minutes < 60
        ? '$minutes min'
        : '${minutes ~/ 60} h ${minutes % 60} min';
    final info = parkingInfo(data);
    final scheme = Theme.of(context).colorScheme;
    void choose(ParkAction a) => Navigator.pop(context, a);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(
                    Icons.local_parking,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    here != null && metresBetween(here!, point) < 25
                        ? 'Near your vehicle'
                        : 'Parking details',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Material(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (data['place'] != null)
                      Text(
                        data['place'],
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    if (time != null) Text('${stamp(time)}  ·  $elapsed ago'),
                    if (here != null)
                      Text(
                        '${distanceLabel(metresBetween(here!, point))} away · straight line',
                      ),
                    if (data['accuracy'] is num)
                      Text('GPS ±${(data['accuracy'] as num).round()} m'),
                    if (info.isNotEmpty)
                      Text(
                        info,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    if (data['photo'] != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            base64Decode(data['photo']),
                            height: 150,
                            errorBuilder: (_, _, _) =>
                                const Text('Photo unavailable'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => choose(ParkAction.clear),
              child: const Text("I've found it"),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Keep looking'),
            ),
          ],
        ),
      ),
    );
  }
}

class VehicleBearing extends StatefulWidget {
  const VehicleBearing(this.here, this.point, this.details, {super.key});
  final LatLng here, point;
  final VoidCallback details;
  @override
  State<VehicleBearing> createState() => _BearingState();
}

class _BearingState extends State<VehicleBearing> {
  static const channel = EventChannel('lk.maga.maga/compass');
  late final stream = channel.receiveBroadcastStream();
  @override
  Widget build(BuildContext context) {
    final angle = const Distance().bearing(widget.here, widget.point);
    final gap = metresBetween(widget.here, widget.point);
    return TextButton.icon(
      onPressed: widget.details,
      icon: StreamBuilder<dynamic>(
        stream: stream,
        builder: (context, s) {
          final heading = s.data as num?;
          if (gap < 3 || heading == null) {
            return const Icon(Icons.local_parking);
          }
          return Transform.rotate(
            angle: (angle - heading) * math.pi / 180,
            child: const Icon(Icons.navigation),
          );
        },
      ),
      label: Text('Parking · ${distanceLabel(gap)} direct · Details'),
    );
  }
}
