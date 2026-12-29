import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' as geo;
import 'package:maplibre_gl/maplibre_gl.dart' as ml;

import 'trips.dart';
import 'travel_tools.dart';

ml.LatLng _pos(geo.LatLng p) => ml.LatLng(p.latitude, p.longitude);

/// Navigation keeps the same matched route in 2D and in the vector renderer.
class CityMap extends StatefulWidget {
  const CityMap({
    super.key,
    required this.point,
    required this.route,
    required this.bearing,
    this.heading = 0,
    this.mode = TravelMode.car,
    required this.zoom,
    required this.speed,
    required this.follow,
    required this.dark,
    required this.fail,
    this.next,
  });
  final geo.LatLng point;
  final Drive? route;
  final TravelMode mode;
  final geo.LatLng? next;
  final double bearing, zoom, heading;
  final int speed;
  final bool follow, dark;
  final VoidCallback fail;
  @override
  State<CityMap> createState() => _CityState();
}

class _CityState extends State<CityMap> {
  ml.MapLibreMapController? controller;
  ml.Circle? car, turn;
  Timer? timeout;
  bool ready = false, busy = false;
  late final Timer timer;
  ml.CameraPosition get camera => ml.CameraPosition(
    target: _pos(widget.point),
    zoom: (widget.zoom - 1).clamp(12, 18),
    bearing: widget.bearing,
    tilt: 42 + (widget.speed / 6).clamp(0, 15),
  );
  @override
  void initState() {
    super.initState();
    timeout = Timer(const Duration(seconds: 18), () {
      if (mounted && !ready) widget.fail();
    });
    timer = Timer.periodic(const Duration(milliseconds: 32), (_) => tick());
  }

  @override
  void dispose() {
    timer.cancel();
    timeout?.cancel();
    super.dispose();
  }

  Future<void> loaded() async {
    final map = controller;
    if (map == null || !mounted) return;
    try {
      if (widget.dark) {
        await map.addFillExtrusionLayer(
          'openmaptiles',
          'maga-buildings',
          ml.FillExtrusionLayerProperties(
            fillExtrusionColor: '#37465c',
            fillExtrusionHeight: ['get', 'render_height'],
            fillExtrusionBase: ['get', 'render_min_height'],
            fillExtrusionOpacity: .84,
          ),
          sourceLayer: 'building',
          minzoom: 14,
          enableInteraction: false,
        );
      }
      if (!mounted) return;
      final route = widget.route;
      if (route != null) {
        final geometry = route.path.map(_pos).toList();
        await map.addLine(
          ml.LineOptions(
            geometry: geometry,
            lineColor: '#ffffff',
            lineWidth: 10,
            lineOpacity: .9,
          ),
        );
        if (!mounted) return;
        await map.addLine(
          ml.LineOptions(
            geometry: geometry,
            lineColor: '#3369ef',
            lineWidth: 7,
          ),
        );
        if (!mounted) return;
        await map.addCircle(
          ml.CircleOptions(
            geometry: geometry.last,
            circleRadius: 8,
            circleColor: '#e44b52',
            circleStrokeWidth: 3,
            circleStrokeColor: '#ffffff',
          ),
        );
        if (!mounted) return;
        turn = await map.addCircle(
          ml.CircleOptions(
            geometry: _pos(widget.next ?? route.path.last),
            circleRadius: 6,
            circleColor: '#17254f',
            circleStrokeWidth: 3,
            circleStrokeColor: '#ffffff',
          ),
        );
      }
      if (!mounted) return;
      car = await map.addCircle(
        ml.CircleOptions(
          geometry: _pos(widget.point),
          circleRadius: 10,
          circleOpacity: widget.follow ? 0 : 1,
          circleStrokeOpacity: widget.follow ? 0 : 1,
          circleColor: '#2075ff',
          circleStrokeWidth: 4,
          circleStrokeColor: '#ffffff',
        ),
      );
      if (mounted) {
        setState(() => ready = true);
        tick();
      }
    } catch (_) {
      if (mounted) widget.fail();
    }
  }

  bool? hidden;
  geo.LatLng? last, lastTurn;
  ml.CameraPosition? lastCamera;
  Future<void> tick() async {
    if (!mounted || !ready || busy || widget.route == null) return;
    final map = controller!;
    busy = true;
    try {
      final target = camera;
      if (widget.follow && lastCamera != target) {
        lastCamera = target;
        await map.moveCamera(ml.CameraUpdate.newCameraPosition(target));
      } else if (!widget.follow) {
        lastCamera = null;
      }
      if (mounted &&
          (hidden != widget.follow ||
              (!widget.follow && last != widget.point))) {
        hidden = widget.follow;
        last = widget.point;
        await map.updateCircle(
          car!,
          ml.CircleOptions(
            geometry: _pos(last!),
            circleOpacity: widget.follow ? 0 : 1,
            circleStrokeOpacity: widget.follow ? 0 : 1,
          ),
        );
      }
      if (mounted && lastTurn != widget.next) {
        lastTurn = widget.next;
        await map.updateCircle(
          turn!,
          ml.CircleOptions(
            geometry: _pos(widget.next ?? widget.route!.path.last),
          ),
        );
      }
    } catch (_) {
      if (mounted) widget.fail();
    } finally {
      busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      AnimatedOpacity(
        opacity: ready ? 1 : 0.01,
        duration: const Duration(milliseconds: 340),
        child: ml.MapLibreMap(
          initialCameraPosition: camera,
          compassEnabled: false,
          styleString:
              'https://tiles.openfreemap.org/styles/${widget.dark ? "dark" : "liberty"}',
          onMapCreated: (c) => controller = c,
          onStyleLoadedCallback: loaded,
        ),
      ),
      if (!ready)
        const IgnorePointer(child: Center(child: CircularProgressIndicator())),
      if (ready && widget.follow && widget.route != null)
        IgnorePointer(
          child: Center(
            child: TravelMarker(
              widget.mode,
              bearing: widget.heading - widget.bearing,
            ),
          ),
        ),
      const Positioned(
        bottom: 2,
        left: 4,
        child: IgnorePointer(
          child: ColoredBox(
            color: Colors.white,
            child: Text(
              'OpenFreeMap · © OpenMapTiles · © OpenStreetMap',
              style: TextStyle(fontSize: 10, color: Colors.black),
            ),
          ),
        ),
      ),
    ],
  );
}
