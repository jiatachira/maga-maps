import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import 'trips.dart';

ui.FragmentProgram? _streetProgram;

Future<void> loadStreetStyle() async {
  if (TripApi.tiles != 'https://tile.openstreetmap.org/{z}/{x}/{y}.png') return;
  try {
    _streetProgram = await ui.FragmentProgram.fromAsset('shaders/streets.frag');
  } catch (_) {
    // Keep the map usable on renderers without runtime effects.
    debugPrint('Using standard map colours.');
  }
}

Widget streetTile(BuildContext context, Widget original, TileImage tile) {
  final image = tile.imageInfo?.image;
  final program = _streetProgram;
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (tile.loadError || image == null || program == null) {
    return dark ? darkModeTileBuilder(context, original, tile) : original;
  }
  return CustomPaint(painter: _StreetPainter(program, image, dark));
}

class _StreetPainter extends CustomPainter {
  const _StreetPainter(this.program, this.image, this.dark);
  final ui.FragmentProgram program;
  final ui.Image image;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = program.fragmentShader()
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, dark ? 1 : 0)
      ..setImageSampler(0, image);
    try {
      canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    } finally {
      shader.dispose();
    }
  }

  @override
  bool shouldRepaint(_StreetPainter old) =>
      old.image != image || old.dark != dark;
}
