import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path_provider/path_provider.dart';

class DepthService {
  static const double _nearM = 2.0;
  static const double _farM = 15.0;

  OnnxRuntime? _ort;
  OrtSession? _session;
  bool _loaded = false;

  bool get isLoaded => _loaded;

  Future<void> loadModel() async {
    _ort = OnnxRuntime();
    // Delete stale cached model from previous builds (external-data version)
    final dir = await getTemporaryDirectory();
    final cached = File('${dir.path}${Platform.pathSeparator}depth_student_mobilenetv2.onnx');
    if (await cached.exists()) {
      await cached.delete();
      print('Depth model: deleted stale cache');
    }
    _session = await _ort!.createSessionFromAsset(
      'assets/depth/depth_student_mobilenetv2.onnx',
    );
    _loaded = true;
  }

  /// Run depth inference on a JPEG image.
  /// Returns a flat float array [108 * 192] in row-major order.
  Future<Float64List> predict(Uint8List jpegBytes) async {
    if (_session == null) {
      throw StateError('Depth model not loaded');
    }

    try {
      // decode + resize to 384x216 (using the same tolerant decoder as Image.memory)
      final codec = await ui.instantiateImageCodec(
        jpegBytes,
        targetWidth: 384,
        targetHeight: 216,
      );
      final frame = await codec.getNextFrame();
      final image = frame.image;

      // read RGBA pixels
      final byteData = (await image.toByteData())!;
      final pixels = byteData.buffer.asUint8List();

      // ImageNet normalization + NCHW layout — must be float32 to match ONNX model input
      const mean = <double>[0.485, 0.456, 0.406];
      const std = <double>[0.229, 0.224, 0.225];
      final nchw = Float32List(3 * 216 * 384);

      for (int y = 0; y < 216; y++) {
        for (int x = 0; x < 384; x++) {
          final offset = (y * 384 + x) * 4;
          final r = pixels[offset] / 255.0;
          final g = pixels[offset + 1] / 255.0;
          final b = pixels[offset + 2] / 255.0;
          nchw[0 * 216 * 384 + y * 384 + x] = (r - mean[0]) / std[0];
          nchw[1 * 216 * 384 + y * 384 + x] = (g - mean[1]) / std[1];
          nchw[2 * 216 * 384 + y * 384 + x] = (b - mean[2]) / std[2];
        }
      }

      // ONNX inference
      final inputTensor = await OrtValue.fromList(
        nchw,
        [1, 3, 216, 384],
      );
      final outputs = await _session!.run({'input': inputTensor});
      final depthTensor = outputs['depth']!;
      final depthNested = await depthTensor.asList();

      inputTensor.dispose();
      for (final v in outputs.values) {
        v.dispose();
      }

      // Flatten nested list from 4D tensor [1,1,54,96] into flat array
      final flat = Float64List(108 * 192);
      _flatten(depthNested, flat, 0);
      return flat;
    } catch (e) {
      debugPrint('Depth predict failed: $e');
      return Float64List(0);
    }
  }

  /// Extract depth at a normalized bbox center from a 54x96 depth map.
  static double depthAtBboxCenter(
    Float64List depthMap,
    ui.Rect bbox,
  ) {
    final cx = (bbox.left + bbox.right) / 2;
    final cy = (bbox.top + bbox.bottom) / 2;
    final col = (cx * 192).round().clamp(0, 191);
    final row = (cy * 108).round().clamp(0, 107);
    return depthMap[row * 192 + col];
  }

  /// Normalize a depth value from a frame's min/max and map to metric range.
  static double normalizeToMetric(
    double rawDepth,
    double frameMin,
    double frameMax, {
    double nearM = _nearM,
    double farM = _farM,
  }) {
    if (frameMax <= frameMin) return farM;
    final normed = (rawDepth - frameMin) / (frameMax - frameMin);
    return farM - normed * (farM - nearM);
  }

  /// Recursively flatten a nested list from ONNX tensor output into [buffer].
  static int _flatten(dynamic list, Float64List buffer, int index) {
    if (list is List<dynamic>) {
      for (final item in list) {
        index = _flatten(item, buffer, index);
      }
    } else if (list is num) {
      buffer[index++] = list.toDouble();
    }
    return index;
  }

  void dispose() {
    _session?.close();
    _session = null;
    _ort = null;
    _loaded = false;
  }
}
