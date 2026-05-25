import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../models/detection_models.dart';
import '../models/radar_data.dart';
import 'depth_service.dart';
import 'esp32_service.dart';

List<Detection> mapYoloResultsToDetections(
  List<YOLOResult> results,
  int imageWidth,
  int imageHeight,
  double? Function(int classId, double bboxHeightNorm) estimateDistance,
) {
  return [
    for (final result in results)
      if (_classIdForResult(result) case final classId?)
        Detection(
          bbox: _normalizedBox(result, imageWidth, imageHeight),
          classId: classId,
          confidence: result.confidence,
          modelDistanceM: estimateDistance(
            classId,
            _normalizedBox(result, imageWidth, imageHeight).height,
          ),
        ),
  ];
}

List<Detection> fuseRadarDistance(
  List<Detection> detections,
  RadarData? radar,
) {
  final radarDistanceM = _nearestRadarDistanceM(radar);
  if (radarDistanceM == null || detections.isEmpty) {
    return detections;
  }

  int? bestIndex;
  double bestScore = double.negativeInfinity;
  for (int i = 0; i < detections.length; i++) {
    final det = detections[i];
    if (!YoloConfig.relevantClasses.contains(det.classId)) {
      continue;
    }

    final centerX = (det.bbox.left + det.bbox.right) / 2;
    final centerWeight = (1.0 - ((centerX - 0.5).abs() * 2)).clamp(0.0, 1.0);
    final area = (det.bbox.width * det.bbox.height).clamp(0.0, 1.0);
    final score = (det.confidence * 0.6) + (centerWeight * 0.3) + (area * 0.1);
    if (score > bestScore) {
      bestScore = score;
      bestIndex = i;
    }
  }

  if (bestIndex == null) {
    return detections;
  }

  return [
    for (int i = 0; i < detections.length; i++)
      i == bestIndex
          ? detections[i].copyWith(radarDistanceM: radarDistanceM)
          : detections[i],
  ];
}

AlertEvent? alertForDetection(Detection detection, DateTime now) {
  final distanceM = detection.estimatedDistanceM;
  if (distanceM == null || !distanceM.isFinite || distanceM <= 0) {
    return null;
  }

  final thresholds = _classThresholds(detection.classId);
  if (distanceM > thresholds.infoM) {
    return null;
  }

  final severity = distanceM <= thresholds.criticalM
      ? AlertSeverity.critical
      : distanceM <= thresholds.warningM
      ? AlertSeverity.warning
      : AlertSeverity.info;

  return AlertEvent(
    timestamp: now,
    objectLabel: detection.label,
    distanceM: distanceM,
    confidence: detection.confidence,
    usesRadarDistance: detection.isRadarBacked,
    severity: severity,
  );
}

int? _classIdForResult(YOLOResult result) {
  final className = result.className.trim().toLowerCase();
  final numericClassId = int.tryParse(className);
  if (numericClassId != null &&
      numericClassId >= 0 &&
      numericClassId < yoloClasses.length &&
      YoloConfig.relevantClasses.contains(numericClassId)) {
    return numericClassId;
  }

  final classId = yoloClasses.indexOf(className);
  if (classId >= 0 && YoloConfig.relevantClasses.contains(classId)) {
    return classId;
  }

  final idx = result.classIndex;
  if (idx >= 0 &&
      idx < yoloClasses.length &&
      YoloConfig.relevantClasses.contains(idx)) {
    return idx;
  }
  return null;
}

Rect _normalizedBox(YOLOResult result, int imageWidth, int imageHeight) {
  final normalized = result.normalizedBox;
  final looksNormalized =
      normalized.left >= 0 &&
      normalized.top >= 0 &&
      normalized.right <= 1.0 &&
      normalized.bottom <= 1.0 &&
      normalized.width > 0 &&
      normalized.height > 0;
  if (looksNormalized) {
    return normalized;
  }

  final box = result.boundingBox;
  return Rect.fromLTRB(
    (box.left / imageWidth).clamp(0.0, 1.0),
    (box.top / imageHeight).clamp(0.0, 1.0),
    (box.right / imageWidth).clamp(0.0, 1.0),
    (box.bottom / imageHeight).clamp(0.0, 1.0),
  );
}

double? _nearestRadarDistanceM(RadarData? radar) {
  if (radar == null || radar.targetState == TargetState.none) {
    return null;
  }

  if (radar.movingDistCm > 0) {
    return radar.movingDistCm / 100.0;
  }
  if (radar.staticDistCm > 0) {
    return radar.staticDistCm / 100.0;
  }
  return null;
}

({double criticalM, double warningM, double infoM}) _classThresholds(
  int classId,
) {
  switch (classId) {
    case 5: // person
      return (criticalM: 2.0, warningM: 3.5, infoM: 5.0);
    case 2: // bus
      return (criticalM: 4.5, warningM: 7.0, infoM: 10.0);
    default:
      return (criticalM: 3.5, warningM: 5.5, infoM: 8.0);
  }
}

class YoloController extends ChangeNotifier {
  static const String _androidModelAssetPath = 'assets/yolo/model16.tflite';
  static const String _iosModelAssetPath = 'assets/yolo/best.mlpackage';
  static const Duration _captureInterval = Duration(milliseconds: 40);
  static const Duration _inferenceIdleDelay = Duration(milliseconds: 20);

  DetectionFrame _frame = DetectionFrame.empty;
  DetectionFrame get frame => _frame;

  Float64List? _latestDepthMap;
  Float64List? get latestDepthMap => _latestDepthMap;

  final List<CalibrationEntry> _calibrations = [];
  List<CalibrationEntry> get calibrations => List.unmodifiable(_calibrations);

  final List<AlertEvent> _alerts = [];
  List<AlertEvent> get alerts => List.unmodifiable(_alerts);

  bool _isRunning = false;
  bool get isRunning => _isRunning;

  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;

  String? _error;
  String? get error => _error;

  YOLO? _yolo;
  DepthService? _depth;
  bool _depthEnabled = false;
  Esp32Service? _device;
  bool _captureLoopRunning = false;
  bool _inferenceLoopRunning = false;
  bool _shouldRun = false;
  bool _disposed = false;

  Uint8List? _latestFrameBytes;
  int _frameWidth = 0;
  int _frameHeight = 0;
  int _frameSequence = 0;
  int _lastInferredSequence = 0;
  int _lastCaptureMs = 0;
  int _lastInferenceMs = 0;
  final Map<int, DateTime> _lastAlertAtByClass = {};

  Uint8List? get latestFrameBytes => _latestFrameBytes;
  int get frameWidth => _frameWidth;
  int get frameHeight => _frameHeight;
  double get frameAspectRatio =>
      _frameWidth > 0 && _frameHeight > 0 ? _frameWidth / _frameHeight : 4 / 3;

  void attachDevice(Esp32Service device) {
    if (identical(_device, device)) {
      return;
    }
    _device?.removeListener(_handleDeviceChange);
    _device = device;
    _device?.addListener(_handleDeviceChange);
    _handleDeviceChange();
  }

  Future<void> init() async {
    if (_isInitialized || _yolo != null) {
      return;
    }

    try {
      await _loadModel();
      await _initDepth();
      _isInitialized = true;
      _error = null;
    } catch (e) {
      _error = e.toString();
    }

    notifyListeners();
    _handleDeviceChange();
  }

  Future<void> _initDepth() async {
    try {
      _depth = DepthService();
      await _depth!.loadModel();
      _depthEnabled = true;
      debugPrint('Depth model loaded');
    } catch (e) {
      _depthEnabled = false;
      debugPrint('Depth model failed to load: $e (continuing without depth)');
    }
  }

  Future<void> _loadModel() async {
    final modelPath = Platform.isIOS
        ? _iosModelAssetPath
        : (await _prepareModelFile()).path;
    final yolo = YOLO(
      modelPath: 'model16',
      task: YOLOTask.detect,
      useGpu: Platform.isIOS,
    );
    final loaded = await yolo.loadModel();
    if (!loaded) {
      throw StateError('Ultralytics model failed to load: $modelPath');
    }
    _yolo = yolo;
  }

  Future<File> _prepareModelFile() async {
    final data = await rootBundle.load(_androidModelAssetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/streetradar_model16.tflite');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  void _handleDeviceChange() {
    if (_disposed || _yolo == null || _device == null) {
      return;
    }

    if (_device!.isConnected) {
      _startLoop();
    } else {
      _stopLoop(clearFrame: true);
    }
  }

  void _startLoop() {
    _shouldRun = true;
    if (!_isRunning) {
      _isRunning = true;
      notifyListeners();
    }
    _startCaptureLoop();
    _startInferenceLoop();
  }

  void _stopLoop({bool clearFrame = false}) {
    _shouldRun = false;
    _isRunning = false;
    if (clearFrame) {
      _frame = DetectionFrame.empty;
      _latestFrameBytes = null;
      _frameWidth = 0;
      _frameHeight = 0;
      _frameSequence = 0;
      _lastInferredSequence = 0;
      _lastCaptureMs = 0;
      _lastInferenceMs = 0;
    }
    notifyListeners();
  }

  static const bool _inferenceEnabled = true;

  void _startCaptureLoop() {
    if (_captureLoopRunning) {
      return;
    }
    _captureLoopRunning = true;
    unawaited(_captureLoop());
  }

  void _startInferenceLoop() {
    if (_inferenceLoopRunning || !_inferenceEnabled) {
      return;
    }
    _inferenceLoopRunning = true;
    unawaited(_inferenceLoop());
  }

  bool get _canRunPipeline =>
      !_disposed && _shouldRun && _device != null && _device!.isConnected;

  Future<void> _captureLoop() async {
    while (_canRunPipeline) {
      try {
        await _captureRemoteFrame();
        _error = null;
      } catch (e) {
        _error = 'Vision pipeline error: $e';
        notifyListeners();
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }

      await Future<void>.delayed(_captureInterval);
    }

    _captureLoopRunning = false;
    _updateRunningStateAfterLoopExit();
  }

  Future<void> _inferenceLoop() async {
    while (_canRunPipeline) {
      if (_yolo == null || _latestFrameBytes == null) {
        await Future<void>.delayed(_inferenceIdleDelay);
        continue;
      }

      final sequence = _frameSequence;
      if (sequence == _lastInferredSequence) {
        await Future<void>.delayed(_inferenceIdleDelay);
        continue;
      }

      final bytes = _latestFrameBytes!;
      final imageWidth = _frameWidth;
      final imageHeight = _frameHeight;

      try {
        await _runInference(bytes, imageWidth, imageHeight, sequence);
        _error = null;
      } catch (e) {
        _error = 'Vision pipeline error: $e';
        notifyListeners();
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }

    _inferenceLoopRunning = false;
    _updateRunningStateAfterLoopExit();
  }

  void _updateRunningStateAfterLoopExit() {
    if (!_disposed) {
      _isRunning = _captureLoopRunning || _inferenceLoopRunning;
      notifyListeners();
    }
  }

Future<void> _captureRemoteFrame() async {
    final captureWatch = Stopwatch()..start();
    final bytes = await _device!.fetchCapture();
    captureWatch.stop();

    // ONLY DECODE ONCE: If we already have the width/height, skip decoding!
    if (_frameWidth == 0 || _frameHeight == 0) {
      final imageSize = await _decodeJpegSize(bytes);
      _frameWidth = imageSize.width;
      _frameHeight = imageSize.height;
    }

    _latestFrameBytes = bytes;
    _frameSequence++;
    _lastCaptureMs = captureWatch.elapsedMilliseconds;
    
    _frame = DetectionFrame(
      detections: _frame.detections,
      inferenceMs: _lastInferenceMs,
      captureMs: _lastCaptureMs,
      imageWidth: _frameWidth,
      imageHeight: _frameHeight,
    );
    
    notifyListeners();
  }

  Future<void> _runInference(
    Uint8List bytes,
    int imageWidth,
    int imageHeight,
    int sequence,
  ) async {
    if (imageWidth <= 0 || imageHeight <= 0 || _yolo == null) {
      return;
    }

    final predictWatch = Stopwatch()..start();

    // DEBUG: YOLO disabled — only running depth
    final depthFuture = _depthEnabled && _depth != null
        ? _depth!.predict(bytes)
        : Future<Float64List>.value(Float64List(0));

    predictWatch.stop();
    final depthMap = await depthFuture;
    debugPrint('Depth done: len=${depthMap.length} min=${depthMap.isEmpty ? 0 : depthMap.reduce((a,b)=>a<b?a:b)} max=${depthMap.isEmpty ? 0 : depthMap.reduce((a,b)=>a>b?a:b)}');

    _lastInferenceMs = predictWatch.elapsedMilliseconds;

    var detections = <Detection>[];

    // Override modelDistanceM with depth-based distances when available
    if (depthMap.length == 108 * 192) {
      final frameMin = depthMap.reduce(
        (a, b) => a < b ? a : b,
      );
      final frameMax = depthMap.reduce(
        (a, b) => a > b ? a : b,
      );
      detections = [
        for (final det in detections)
          det.copyWith(
            modelDistanceM: DepthService.normalizeToMetric(
              DepthService.depthAtBboxCenter(depthMap, det.bbox),
              frameMin,
              frameMax,
            ),
          ),
      ];
    }

    _latestDepthMap = depthMap.length == 108 * 192 ? depthMap : null;
    detections = fuseRadarDistance(detections, _device!.latestData);
    _appendAlerts(detections);
    _lastInferredSequence = sequence;
    _frame = DetectionFrame(
      detections: detections,
      inferenceMs: _lastInferenceMs,
      captureMs: _lastCaptureMs,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
    notifyListeners();
  }

  Future<({int width, int height})> _decodeJpegSize(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frameInfo = await codec.getNextFrame();
    final image = frameInfo.image;
    final width = image.width;
    final height = image.height;
    image.dispose();
    codec.dispose();
    return (width: width, height: height);
  }

  void calibrate(int classId, double distanceM, double bboxHeightNorm) {
    final ratio = distanceM * bboxHeightNorm;
    _calibrations.removeWhere((entry) => entry.classId == classId);
    _calibrations.add(
      CalibrationEntry(classId: classId, referenceRatio: ratio),
    );
    notifyListeners();
  }

  void removeCalibration(int classId) {
    _calibrations.removeWhere((entry) => entry.classId == classId);
    notifyListeners();
  }

  double? _estimateDistance(int classId, double bboxHeightNorm) {
    if (bboxHeightNorm <= 0) {
      return null;
    }
    final entry = _calibrations.where((e) => e.classId == classId).firstOrNull;
    if (entry == null) {
      return null;
    }
    return entry.referenceRatio / bboxHeightNorm;
  }

  void _appendAlerts(List<Detection> detections) {
    final now = DateTime.now();
    for (final detection in detections) {
      final alert = alertForDetection(detection, now);
      if (alert == null) {
        continue;
      }

      final last = _lastAlertAtByClass[detection.classId];
      final cooldown = detection.isRadarBacked
          ? const Duration(seconds: 3)
          : const Duration(seconds: 6);
      if (last != null && now.difference(last) < cooldown) {
        continue;
      }

      _lastAlertAtByClass[detection.classId] = now;
      _alerts.insert(0, alert);
      if (_alerts.length > 200) {
        _alerts.removeLast();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _shouldRun = false;
    _device?.removeListener(_handleDeviceChange);
    _yolo?.dispose();
    _depth?.dispose();
    _depth = null;
    super.dispose();
  }
}
