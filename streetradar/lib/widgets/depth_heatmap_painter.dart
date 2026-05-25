import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Stateful widget that converts a depth map to a smooth colourised image.
class DepthView extends StatefulWidget {
  final Float64List? depthMap;

  const DepthView({super.key, this.depthMap});

  @override
  State<DepthView> createState() => _DepthViewState();
}

class _DepthViewState extends State<DepthView> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    _updateImage();
  }

  @override
  void didUpdateWidget(DepthView old) {
    super.didUpdateWidget(old);
    if (widget.depthMap != old.depthMap) {
      _updateImage();
    }
  }

  Future<void> _updateImage() async {
    _image = await depthMapToImage(widget.depthMap);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DepthViewPainter(image: _image),
      size: Size.infinite,
    );
  }
}

/// Internal painter that draws the colourised depth image.
class _DepthViewPainter extends CustomPainter {
  final ui.Image? image;

  _DepthViewPainter({this.image});

  @override
  void paint(Canvas canvas, Size size) {
    if (image == null) return;
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    // Blur at screen resolution (matches depth_vis.py GaussianBlur after resize)
    canvas.drawImageRect(
      image!,
      Rect.fromLTWH(0, 0, image!.width.toDouble(), image!.height.toDouble()),
      rect,
      Paint()..filterQuality = FilterQuality.high,
    );
  }

  @override
  bool shouldRepaint(_DepthViewPainter old) => old.image != image;
}

/// Converts a 108x192 depth map into a colourised [ui.Image] (192x108 RGBA).
Future<ui.Image> depthMapToImage(Float64List? depthMap) async {
  if (depthMap == null || depthMap.length != 108 * 192) {
    return _emptyImage();
  }

  // Histogram equalization: map each pixel by rank so full color range is always used
  const N = 108 * 192;
  final sorted = Float64List.fromList(depthMap)..sort();

  // Inferno colormap: black→purple→pink→orange→pale yellow
  const cp = [
    [0, 0, 4],
    [87, 16, 110],
    [188, 55, 84],
    [237, 132, 55],
    [252, 255, 164],
  ];
  int _lerp(int a, int b, double t) => (a + (b - a) * t).round().clamp(0, 255);
  final lut = Uint32List(256);
  for (int i = 0; i < 256; i++) {
    final t = i / 255.0;
    final seg = (t * 4).floor().clamp(0, 3);
    final u = (t * 4) - seg;
    final r = _lerp(cp[seg][0], cp[seg + 1][0], u);
    final g = _lerp(cp[seg][1], cp[seg + 1][1], u);
    final b = _lerp(cp[seg][2], cp[seg + 1][2], u);
    lut[i] = (0xFF << 24) | (b << 16) | (g << 8) | r;
  }

  // near = bright/yellow, far = dark/purple
  const W = 192, H = 108;
  final pixels = Uint8List(W * H * 4);
  for (int i = 0; i < W * H; i++) {
    // Binary search rank in sorted array → equalized norm in [0,1]
    int lo = 0, hi = N - 1;
    final v = depthMap[i];
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (sorted[mid] < v) lo = mid + 1; else hi = mid;
    }
    // Invert: lower depth value (closer) → higher norm → brighter color
    final norm = 1.0 - lo / (N - 1);
    final color = lut[(norm * 255).round()];
    final off = i * 4;
    pixels[off] = color & 0xFF;
    pixels[off + 1] = (color >> 8) & 0xFF;
    pixels[off + 2] = (color >> 16) & 0xFF;
    pixels[off + 3] = 0xFF;
  }

  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(pixels, W, H, ui.PixelFormat.rgba8888, (img) {
    if (!completer.isCompleted) completer.complete(img);
  });
  return completer.future;
}

Future<ui.Image> _emptyImage() async {
  final completer = Completer<ui.Image>();
  final empty = Uint8List(4);
  ui.decodeImageFromPixels(empty, 1, 1, ui.PixelFormat.rgba8888, (img) {
    if (!completer.isCompleted) completer.complete(img);
  });
  return completer.future;
}
