import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../models/detection_models.dart';
import '../models/radar_data.dart';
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
  final classId = cocoClasses.indexOf(className);
  if (classId >= 0 && YoloConfig.relevantClasses.contains(classId)) {
    return classId;
  }

  final idx = result.classIndex;
  if (idx >= 0 &&
      idx < cocoClasses.length &&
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
    case 0:
      return (criticalM: 2.0, warningM: 3.5, infoM: 5.0);
    case 1:
      return (criticalM: 2.5, warningM: 4.0, infoM: 6.0);
    case 5:
    case 7:
      return (criticalM: 4.5, warningM: 7.0, infoM: 10.0);
    default:
      return (criticalM: 3.5, warningM: 5.5, infoM: 8.0);
  }
}

class YoloController extends ChangeNotifier {
  static const String _modelAssetPath = 'assets/yolo/model16.tflite';

  DetectionFrame _frame = DetectionFrame.empty;
  DetectionFrame get frame => _frame;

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
  Esp32Service? _device;
  bool _loopRunning = false;
  bool _shouldRun = false;
  bool _disposed = false;

  Uint8List? _latestFrameBytes;
  int _frameWidth = 0;
  int _frameHeight = 0;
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
      _isInitialized = true;
      _error = null;
    } catch (e) {
      _error = e.toString();
    }

    notifyListeners();
    _handleDeviceChange();
  }

  Future<void> _loadModel() async {
    final modelFile = await _prepareModelFile();
    final yolo = YOLO(
      modelPath: modelFile.path,
      task: YOLOTask.detect,
      useGpu: false,
    );
    final loaded = await yolo.loadModel();
    if (!loaded) {
      throw StateError('Ultralytics model failed to load: ${modelFile.path}');
    }
    _yolo = yolo;
  }

  Future<File> _prepareModelFile() async {
    final data = await rootBundle.load(_modelAssetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/streetradar_model16.tflite');
    if (!await file.exists()) {
      await file.writeAsBytes(bytes, flush: true);
    } else {
      final length = await file.length();
      if (length != bytes.length) {
        await file.writeAsBytes(bytes, flush: true);
      }
    }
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
    if (_loopRunning) {
      if (!_isRunning) {
        _isRunning = true;
        notifyListeners();
      }
      return;
    }

    _loopRunning = true;
    _isRunning = true;
    notifyListeners();
    _frameLoop();
  }

  void _stopLoop({bool clearFrame = false}) {
    _shouldRun = false;
    _isRunning = false;
    if (clearFrame) {
      _frame = DetectionFrame.empty;
      _latestFrameBytes = null;
      _frameWidth = 0;
      _frameHeight = 0;
    }
    notifyListeners();
  }

  // Set to true to re-enable YOLO inference.
  static const bool _inferenceEnabled = false;

  Future<void> _frameLoop() async {
    while (!_disposed &&
        _shouldRun &&
        _yolo != null &&
        _device != null &&
        _device!.isConnected) {
      try {
        await _processRemoteFrame();
        _error = null;
      } catch (e) {
        _error = 'Vision pipeline error: $e';
        notifyListeners();
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }

      if (_inferenceEnabled) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }

    _loopRunning = false;
    if (!_disposed) {
      _isRunning = false;
      notifyListeners();
    }
  }

  Future<void> _processRemoteFrame() async {
    final captureWatch = Stopwatch()..start();
    final bytes = await _device!.fetchCapture();
    captureWatch.stop();

    final imageSize = await _decodeJpegSize(bytes);

    int inferenceMs = 0;
    List<Detection> detections = [];

    if (_inferenceEnabled) {
      final predictWatch = Stopwatch()..start();
      final resultMap = await _yolo!.predict(
        bytes,
        confidenceThreshold: YoloConfig.confThreshold,
        iouThreshold: YoloConfig.iouThreshold,
      );
      predictWatch.stop();

      final results = YOLODetectionResults.fromMap(resultMap);
      inferenceMs = results.processingTimeMs.round() > 0
          ? results.processingTimeMs.round()
          : predictWatch.elapsedMilliseconds;
      detections = fuseRadarDistance(
        mapYoloResultsToDetections(
          results.detections,
          imageSize.width,
          imageSize.height,
          _estimateDistance,
        ),
        _device!.latestData,
      );
      _appendAlerts(detections);
    }

    _latestFrameBytes = bytes;
    _frameWidth = imageSize.width;
    _frameHeight = imageSize.height;
    _frame = DetectionFrame(
      detections: detections,
      inferenceMs: inferenceMs,
      captureMs: captureWatch.elapsedMilliseconds,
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
    super.dispose();
  }
}
