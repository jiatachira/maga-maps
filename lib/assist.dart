import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' hide Path;

import 'journey.dart';
import 'trips.dart';

enum Aid {
  split('Route splits', Icons.alt_route_rounded),
  lamps('Headlights', Icons.highlight_outlined),
  rain('Rain awareness', Icons.water_drop_outlined),
  rest('Break reminders', Icons.coffee_outlined),
  fuel('Fuel range', Icons.local_gas_station_outlined),
  power('Battery', Icons.battery_2_bar),
  bend('Sharp bends', Icons.turn_sharp_left),
  night('Adaptive night theme', Icons.nights_stay_outlined),
  gps('GPS status', Icons.satellite_alt),
  arrival('Arrival animation', Icons.check_circle_outline),
  signal('Mapped traffic lights', Icons.traffic_outlined),
  heat('Device temperature', Icons.thermostat),
  reroute('Route changes', Icons.alt_route);

  const Aid(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum ActionLink { eco, fuel, rest }

class Tip {
  const Tip(
    this.kind,
    this.title,
    this.detail, {
    this.action,
    this.success = false,
    this.right = false,
  });
  final Aid kind;
  final String title, detail;
  final ActionLink? action;
  final bool success, right;
  bool get urgent => kind == Aid.gps || kind == Aid.reroute;
  int get priority => urgent
      ? 4
      : kind == Aid.bend || kind == Aid.split
      ? 3
      : kind == Aid.signal
      ? 1
      : 2;
}

/// Approximate apparent solar altitude using the day angle and equation of time.
bool solarNight(DateTime local, LatLng? point) {
  if (point == null) return local.hour >= 18 || local.hour < 6;
  final t = local.toUtc();
  final a =
      2 *
      math.pi /
      365 *
      (t.difference(DateTime.utc(t.year)).inDays + (t.hour - 12) / 24);
  final eq =
      229.18 *
      (.000075 +
          .001868 * math.cos(a) -
          .032077 * math.sin(a) -
          .014615 * math.cos(2 * a) -
          .040849 * math.sin(2 * a));
  final dec =
      .006918 -
      .399912 * math.cos(a) +
      .070257 * math.sin(a) -
      .006758 * math.cos(2 * a) +
      .000907 * math.sin(2 * a) -
      .002697 * math.cos(3 * a) +
      .00148 * math.sin(3 * a);
  final lat = point.latitude * math.pi / 180;
  final h =
      ((t.hour * 60 + t.minute + eq) / 4 + point.longitude - 180) *
      math.pi /
      180;
  return math.sin(lat) * math.sin(dec) +
          math.cos(lat) * math.cos(dec) * math.cos(h) <
      -.01454;
}

class Ambient {
  DateTime? since;
  bool dark = false;
  bool update(double? lux, DateTime now) {
    if (lux == null || lux < 0 || !lux.isFinite) {
      since = null;
      return dark = false;
    }
    if (dark ? lux > 75 : lux < 18) {
      since ??= now;
      if (now.difference(since!).inSeconds >= (dark ? 10 : 18)) {
        dark = !dark;
        since = null;
      }
    } else {
      since = null;
    }
    return dark;
  }
}

class DriveAssist {
  final ambient = Ambient();
  final shown = <Aid, DateTime>{};
  final queue = <Tip>[];
  Duration driven = Duration.zero, stopped = Duration.zero;
  DateTime? last, weather;
  bool low = false;
  void movement(DateTime time, int? speed) {
    final dt = last == null ? Duration.zero : time.difference(last!);
    last = time;
    if (dt <= Duration.zero || dt.inSeconds > 5 || speed == null) {
      stopped = Duration.zero;
      return;
    }
    if (speed == 0) {
      stopped += dt;
      if (stopped.inMinutes >= 10) {
        driven = Duration.zero;
        queue.removeWhere((e) => e.kind == Aid.rest);
      }
    } else {
      stopped = Duration.zero;
      driven += dt;
    }
    if (driven.inMinutes >= 120) {
      add(
        const Tip(
          Aid.rest,
          'Time for a break?',
          'Two hours of driving',
          action: ActionLink.rest,
        ),
      );
      driven = Duration.zero;
    }
  }

  void add(Tip t) {
    queue.removeWhere((e) => e.kind == t.kind);
    queue.add(t);
  }

  Tip? next(DateTime time, bool turning, Set<Aid> disabled) {
    queue.removeWhere((e) => disabled.contains(e.kind));
    queue.sort((a, b) => b.priority.compareTo(a.priority));
    for (final t in [...queue]) {
      if (turning && !t.urgent) continue;
      final before = shown[t.kind];
      final cooldown = switch (t.kind) {
        Aid.gps || Aid.reroute => 0,
        Aid.signal => 180,
        Aid.split => 35,
        Aid.bend => 60,
        Aid.rest => 600,
        _ => 999999,
      };
      queue.remove(t);
      if (before != null && time.difference(before).inSeconds < cooldown) {
        continue;
      }
      shown[t.kind] = time;
      return t;
    }
    return null;
  }

  void sensors(Map data, DateTime now, bool night, bool motor, bool eco) {
    final lux = (data['lux'] as num?)?.toDouble();
    final dark = ambient.update(lux, now);
    queue.removeWhere((e) => [Aid.lamps, Aid.power, Aid.heat].contains(e.kind));
    if (motor &&
        (dark || (lux == null && night && data['lightSensor'] != true))) {
      add(const Tip(Aid.lamps, "It's getting dark", 'Check your headlights'));
    }
    final charge = data['percent'] as int? ?? -1;
    if (!eco && (data['thermal'] as int? ?? 0) >= 2) {
      add(
        const Tip(
          Aid.heat,
          'Device getting warm',
          'Reduce map effects',
          action: ActionLink.eco,
        ),
      );
    }
    if (!eco && charge >= 0 && charge <= 20 && data['charging'] == false) {
      add(
        Tip(
          Aid.power,
          'Battery running low',
          '$charge% remaining',
          action: ActionLink.eco,
        ),
      );
    }
  }

  void range(double remaining, double? available) {
    queue.removeWhere((e) => e.kind == Aid.fuel);
    if (available != null && available < remaining) {
      add(
        Tip(
          Aid.fuel,
          'You may need fuel',
          '~${distanceLabel(available)} range · ${distanceLabel(remaining)} left',
          action: ActionLink.fuel,
        ),
      );
    }
  }
}

/// Compare two approaches around the same curve, excluding mapped turns.
Tip? bendAhead(Journey j, double offset, double toTurn) {
  for (
    double ahead = 65;
    ahead <= 145 && ahead + 40 < toTurn && offset + ahead + 25 < j.length;
    ahead += 15
  ) {
    final p = j.at(offset + ahead).point;
    final a = Journey.distance.bearing(j.at(offset + ahead - 25).point, p);
    final b = Journey.distance.bearing(p, j.at(offset + ahead + 25).point);
    final delta = (b - a + 540) % 360 - 180;
    if (delta.abs() >= 55 && delta.abs() < 155) {
      return Tip(
        Aid.bend,
        'Sharp ${delta < 0 ? "left" : "right"} bend',
        'About ${distanceLabel(ahead)} ahead',
        right: delta > 0,
      );
    }
  }
  return null;
}

Future<bool> rainAt(http.Client client, LatLng p) async {
  final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
    'latitude': p.latitude.toStringAsFixed(2),
    'longitude': p.longitude.toStringAsFixed(2),
    'current': 'rain,showers',
  });
  final r = await client.get(uri).timeout(const Duration(seconds: 8));
  if (r.statusCode != 200) return false;
  final data = jsonDecode(r.body)['current'];
  return ((data['rain'] ?? 0) + (data['showers'] ?? 0)) > 0;
}

class AssistBanner extends StatelessWidget {
  const AssistBanner(this.tip, this.bike, this.action, {super.key});
  final Tip tip;
  final bool bike;
  final VoidCallback action;
  @override
  Widget build(BuildContext context) {
    final tint = tip.success
        ? const Color(0xff88f4c9)
        : tip.urgent
        ? const Color(0xff8ecaff)
        : const Color(0xffffcc76);
    return Material(
      color: const Color(0xf3152339),
      borderRadius: BorderRadius.circular(22),
      elevation: 5,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            TweenAnimationBuilder<double>(
              duration: const Duration(milliseconds: 1250),
              tween: Tween(begin: 0, end: 1),
              curve: Curves.easeOut,
              builder: (_, v, child) => CustomPaint(
                foregroundPainter: _Glow(v, tip.kind, bike, tint),
                child: SizedBox.square(
                  dimension: 48,
                  child: Center(
                    child: Transform.scale(scale: .72 + .28 * v, child: child),
                  ),
                ),
              ),
              child: Icon(
                tip.success
                    ? Icons.check_circle
                    : tip.kind == Aid.lamps
                    ? (bike ? Icons.two_wheeler : Icons.directions_car_filled)
                    : tip.right
                    ? Icons.turn_sharp_right
                    : tip.kind.icon,
                color: tint,
                size: 26,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tip.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  Text(
                    tip.detail,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (tip.action != null)
              TextButton(
                onPressed: action,
                child: Text(switch (tip.action!) {
                  ActionLink.eco => 'Eco View',
                  ActionLink.fuel => 'Fuel',
                  ActionLink.rest => 'Stops',
                }, style: TextStyle(color: tint)),
              ),
          ],
        ),
      ),
    );
  }
}

class _Glow extends CustomPainter {
  _Glow(this.v, this.kind, this.bike, this.tint);
  final double v;
  final Aid kind;
  final bool bike;
  final Color tint;
  @override
  void paint(Canvas c, Size size) {
    final pen = Paint()..color = tint.withValues(alpha: v);
    if (kind == Aid.lamps) {
      for (final x in bike ? [34.0] : [17.0, 31.0]) {
        final a = Offset(x, bike ? 21 : 26),
            b =
                a +
                (bike ? Offset(15 * v, 5 * v) : Offset((x - 24) * v, 19 * v));
        pen.shader =
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white.withValues(alpha: v),
                tint.withValues(alpha: 0),
              ],
            ).createShader(
              Rect.fromPoints(a - const Offset(2, 1), b + const Offset(2, 1)),
            );
        c.drawPath(
          Path()
            ..moveTo(a.dx, a.dy)
            ..lineTo(b.dx - 7, b.dy)
            ..lineTo(b.dx + 7, b.dy)
            ..close(),
          pen,
        );
        pen.shader = null;
        c.drawCircle(a, 2, pen);
      }
    } else if (kind == Aid.rain || kind == Aid.rest) {
      for (int i = 0; i < 4; i++) {
        final y = (i * 11 + v * 42) % 42;
        c.drawCircle(
          Offset(5 + 12.0 * i, kind == Aid.rest ? 42 - y : y),
          1.7,
          pen..color = tint.withValues(alpha: 1 - v),
        );
      }
    } else {
      c.drawCircle(
        const Offset(24, 24),
        14 + 9 * v,
        pen
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = tint.withValues(alpha: 1 - v),
      );
    }
  }

  @override
  bool shouldRepaint(_Glow old) => v != old.v || kind != old.kind;
}
