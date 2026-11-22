import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/radar_data.dart';
import 'radar_logger.dart';
import 'target_tracker.dart';

enum DeviceConnectionState { disconnected, scanning, connecting, connected }

class Esp32Service extends ChangeNotifier {
  static const String deviceName = 'StreetRadar';

  /// ESP32 bridge GATT service (also checked in advertisements when name is blank).
  static final Guid radarServiceUuid = Guid(
    '12345678-9abc-def0-3412-7856f0debc9a',
  );

  /// Names the LD2451 module advertises over its own BLE (Hi-Link firmware).
  static const ld2451NamePrefix = 'HLK-LD2451';

  DeviceConnectionState _connState = DeviceConnectionState.disconnected;
  RadarData? _rawData;
  RadarData? _smoothedData;
  String? _errorMessage;

  final TargetTracker _tracker = TargetTracker();
  final RadarLogger _logger = RadarLogger();
  bool _smoothingEnabled = true;

  BluetoothDevice? _device;
  bool _teardownInProgress = false;
  final StringBuffer _jsonBuffer = StringBuffer();
  StreamSubscription<List<int>>? _notifySub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<BluetoothBondState>? _bondSub;
  StreamSubscription<List<ScanResult>>? _scanSub;

  /// Devices discovered during the current scan.
  final List<BluetoothDevice> _scannedDevices = [];

  /// Best-known label from the last scan packet (adv name often blank on Linux).
  final Map<String, String> _deviceLabels = {};

  DeviceConnectionState get connState => _connState;

  /// Data for the UI/alerts: tracked + smoothed, or raw when smoothing is off.
  RadarData? get latestData => _smoothingEnabled ? _smoothedData : _rawData;

  /// Exactly what the ESP32 sent in the last packet (no filtering).
  RadarData? get rawData => _rawData;

  bool get smoothingEnabled => _smoothingEnabled;
  set smoothingEnabled(bool value) {
    if (value == _smoothingEnabled) return;
    _smoothingEnabled = value;
    notifyListeners();
  }

  bool get isRecording => _logger.isRecording;
  String? get recordingPath => _logger.path;
  int get recordedFrames => _logger.lineCount;
  String? get recordingError => _logger.lastError;

  Future<void> setRecording(bool on) async {
    if (on) {
      await _logger.start();
    } else {
      await _logger.stop();
    }
    notifyListeners();
  }

  String? get errorMessage => _errorMessage;
  bool get isConnected => _connState == DeviceConnectionState.connected;
  List<BluetoothDevice> get scannedDevices =>
      List.unmodifiable(_scannedDevices);

  /// Label shown in the device picker (adv name from scan, else platform name).
  String labelFor(BluetoothDevice device) {
    final id = device.remoteId.str;
    if (_deviceLabels.containsKey(id)) return _deviceLabels[id]!;
    if (device.platformName.isNotEmpty) return device.platformName;
    return id;
  }

  static bool get _needsRuntimeBlePermissions =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static String _scanName(ScanResult r) {
    if (r.advertisementData.advName.isNotEmpty) {
      return r.advertisementData.advName;
    }
    if (r.device.platformName.isNotEmpty) return r.device.platformName;
    return '';
  }

  static bool _nameMatches(String name) {
    if (name.isEmpty) return false;
    if (name == deviceName) return true;
    if (name.startsWith(ld2451NamePrefix)) return true;
    if (name.startsWith('LD2451')) return true;
    return false;
  }

  static bool _advertisesRadarService(ScanResult r) {
    for (final uuid in r.advertisementData.serviceUuids) {
      if (_uuidMatchesRadarService(uuid)) return true;
    }
    return false;
  }

  /// Match canonical or Android byte-reversed 128-bit service UUID.
  static bool _uuidMatchesRadarService(Guid uuid) {
    final compact = uuid.str.toLowerCase().replaceAll('-', '');
    const canonical = '123456789abcdef034127856f0debc9a';
    const reversed = 'bc9a7856f0de3412f0debc9a56781234';
    return compact == canonical || compact == reversed;
  }

  bool _isTargetDevice(ScanResult r) {
    final name = _scanName(r);
    if (_nameMatches(name)) return true;
    if (_advertisesRadarService(r)) return true;
    return false;
  }

  void _rememberDevice(ScanResult r) {
    if (_scannedDevices.contains(r.device)) return;
    final name = _scanName(r);
    _deviceLabels[r.device.remoteId.str] = name.isNotEmpty
        ? name
        : (_advertisesRadarService(r) ? deviceName : r.device.remoteId.str);
    _scannedDevices.add(r.device);
    notifyListeners();
  }

  /// Start scanning for StreetRadar devices. Discovered devices are added to
  /// [scannedDevices] and shown in the UI; the user then taps Connect on one.
  Future<void> startScan() async {
    if (_connState == DeviceConnectionState.scanning) return;

    _setError(null);

    // Mobile-only: Android/iOS need runtime BLE (+ location on Android) grants.
    // Desktop (Linux/macOS/Windows) never touches permission_handler.
    if (_needsRuntimeBlePermissions) {
      final results = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();
      if (results.values.any((s) => s.isDenied)) {
        _setError(
          'Bluetooth and location permissions are required to scan for devices.',
        );
        _setState(DeviceConnectionState.disconnected);
        return;
      }
    }

    _cleanupConnection();
    _scannedDevices.clear();
    _deviceLabels.clear();
    _setState(DeviceConnectionState.scanning);

    try {
      if (await FlutterBluePlus.isSupported == false) {
        _setError('Bluetooth is not supported on this device.');
        _setState(DeviceConnectionState.disconnected);
        return;
      }

      final adapterState = await FlutterBluePlus.adapterState
          .where((s) => s == BluetoothAdapterState.on)
          .first;
      if (adapterState != BluetoothAdapterState.on) {
        _setError('Please enable Bluetooth to connect to StreetRadar.');
        _setState(DeviceConnectionState.disconnected);
        return;
      }

      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }

      _scanSub = FlutterBluePlus.onScanResults.listen((results) {
        for (final r in results) {
          final name = _scanName(r);
          if (kDebugMode) {
            debugPrint('BLE scan: "$name" ${r.device.remoteId}');
          }
          if (_isTargetDevice(r)) {
            _rememberDevice(r);
          }
        }
      });
      FlutterBluePlus.cancelWhenScanComplete(_scanSub!);

      // Do not use withNames on desktop — BlueZ often hides devices or drops
      // names like HLK-LD2451_xxxx. Filter in software instead.
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 10),
        androidUsesFineLocation: _needsRuntimeBlePermissions,
      );

      // When the timeout expires the scan stops automatically. Return to the
      // disconnected state so the user can retry, but keep the list visible.
      if (_connState == DeviceConnectionState.scanning) {
        _setState(DeviceConnectionState.disconnected);
      }
    } catch (e) {
      _setError('Scan failed: $e');
      _setState(DeviceConnectionState.disconnected);
    }
  }

  Future<void> stopScan() async {
    try {
      await _scanSub?.cancel();
      _scanSub = null;
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }
    } catch (_) {}
    if (_connState == DeviceConnectionState.scanning) {
      _setState(DeviceConnectionState.disconnected);
    }
  }

  /// Connect to a specific device selected from the scan list.
  Future<void> connectToDevice(BluetoothDevice device) async {
    if (_connState != DeviceConnectionState.scanning &&
        _connState != DeviceConnectionState.disconnected) {
      return;
    }

    final label = labelFor(device);
    // Native Hi-Link BLE is not the ESP32 GATT bridge — refuse early.
    if (label.startsWith(ld2451NamePrefix) || label.startsWith('LD2451')) {
      _setError(
        'That is the LD2451 module\'s own BLE ($label). '
        'Connect to "$deviceName" (the ESP32 bridge) instead.',
      );
      return;
    }

    await stopScan();
    _setError(null);
    _setState(DeviceConnectionState.connecting);
    _device = device;

    // Use a local reference so an asynchronous disconnection callback cannot
    // invalidate _device while this method is still running.
    final dev = _device!;

    try {
      _connSub = dev.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected &&
            !_teardownInProgress) {
          _handleDisconnect();
        }
      });
      dev.cancelWhenDisconnected(_connSub!, delayed: true, next: true);

      _bondSub = dev.bondState.listen((state) {
        if (kDebugMode) {
          debugPrint('StreetRadar bond state: $state');
        }
      });
      dev.cancelWhenDisconnected(_bondSub!);

      await dev
          .connect(
            timeout: const Duration(seconds: 15),
            autoConnect: false,
            mtu: Platform.isAndroid ? 512 : null,
          )
          .timeout(
            const Duration(seconds: 20),
            onTimeout: () =>
                throw TimeoutException('BLE connect timed out after 20s'),
          );

      await dev.connectionState
          .where((s) => s == BluetoothConnectionState.connected)
          .first
          .timeout(const Duration(seconds: 15));

      // Notifications are capped at MTU-3 (20 bytes until exchange completes).
      // Linux/BlueZ often never raises MTU above 23 — don't block on it.
      if (Platform.isAndroid || Platform.isIOS) {
        try {
          await dev.mtu
              .where((m) => m > 23)
              .first
              .timeout(const Duration(seconds: 5));
        } catch (_) {}
      }
      if (kDebugMode) {
        debugPrint('BLE MTU: ${dev.mtuNow}');
      }

      if (_connState != DeviceConnectionState.connecting) return;

      // discoverServices() can hang forever on BlueZ without a timeout.
      final services = await dev.discoverServices().timeout(
        const Duration(seconds: 15),
        onTimeout: () => throw TimeoutException(
          'GATT discovery timed out — is this "$deviceName"?',
        ),
      );
      if (kDebugMode) {
        for (final svc in services) {
          debugPrint('BLE service ${svc.uuid}');
          for (final chr in svc.characteristics) {
            debugPrint('  char ${chr.uuid} notify=${chr.properties.notify}');
          }
        }
      }

      final radarChar = _findRadarCharacteristic(services);

      if (radarChar == null) {
        _setError(
          'Connected to $label but radar service not found. '
          'Use the ESP32 bridge that advertises "$deviceName".',
        );
        await _teardownDevice(dev);
        return;
      }

      if (kDebugMode) {
        debugPrint('Radar notify char: ${radarChar.uuid}');
      }

      _notifySub = radarChar.onValueReceived.listen(_onRadarData);
      dev.cancelWhenDisconnected(_notifySub!);
      await radarChar
          .setNotifyValue(true)
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () =>
                throw TimeoutException('Enabling notifications timed out'),
          );

      try {
        final initial = await radarChar.read().timeout(
          const Duration(seconds: 5),
        );
        if (initial.isNotEmpty) _onRadarData(initial);
      } catch (e) {
        if (kDebugMode) debugPrint('Initial radar read failed: $e');
      }

      _setState(DeviceConnectionState.connected);
    } catch (e) {
      // User cancelled via Cancel/Disconnect — don't overwrite with a failure banner.
      if (_connState != DeviceConnectionState.connecting) return;
      _setError('Connection failed: $e');
      await _teardownDevice(dev);
    }
  }

  /// Prefer our radar service UUID; fall back to any non-GAP notify characteristic.
  /// Android often reverses 128-bit UUID byte order vs our canonical Guid.
  BluetoothCharacteristic? _findRadarCharacteristic(
    List<BluetoothService> services,
  ) {
    BluetoothCharacteristic? fallback;
    for (final svc in services) {
      final short = svc.uuid.str.toLowerCase();
      if (short == '1800' || short == '1801') continue;

      final isRadarSvc = _uuidMatchesRadarService(svc.uuid);
      for (final chr in svc.characteristics) {
        if (!chr.properties.notify) continue;
        if (isRadarSvc) return chr;
        fallback ??= chr;
      }
    }
    return fallback;
  }

  Future<void> _teardownDevice(BluetoothDevice dev) async {
    _teardownInProgress = true;
    _cleanupConnection();
    try {
      await dev.disconnect();
    } catch (_) {}
    _teardownInProgress = false;
    _device = null;
    _setState(DeviceConnectionState.disconnected);
  }

  void _cleanupConnection() {
    _jsonBuffer.clear();
    _tracker.reset();
    _notifySub?.cancel();
    _notifySub = null;
    _connSub?.cancel();
    _connSub = null;
    _bondSub?.cancel();
    _bondSub = null;
    _scanSub?.cancel();
    _scanSub = null;
  }

  Future<void> disconnect() async {
    final dev = _device;
    if (dev != null) {
      await _teardownDevice(dev);
    } else {
      _cleanupConnection();
      _setState(DeviceConnectionState.disconnected);
    }
  }

  void _onRadarData(List<int> bytes) {
    if (bytes.isEmpty) return;
    try {
      _jsonBuffer.write(utf8.decode(bytes));
      final buf = _jsonBuffer.toString();
      final end = buf.lastIndexOf('}');
      if (end < 0) return;

      final start = buf.indexOf('{');
      if (start < 0 || end <= start) {
        _jsonBuffer.clear();
        return;
      }

      final raw = buf.substring(start, end + 1);
      _jsonBuffer.clear();
      // Keep any bytes after this JSON object for the next packet.
      if (end + 1 < buf.length) {
        _jsonBuffer.write(buf.substring(end + 1));
      }

      final Map<String, dynamic> json = jsonDecode(raw) as Map<String, dynamic>;
      // "v" = LD2451 vehicle radar; "r" = legacy presence radar.
      if (json['t'] == 'v' || json['t'] == 'r') {
        final now = DateTime.now();
        _logger.log(json, now);
        _rawData = RadarData.fromJson(json);
        // Always run the tracker so toggling smoothing on has warm state.
        _smoothedData = _tracker.update(_rawData!, now);
        notifyListeners();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Radar parse error: $e (${bytes.length} bytes)');
      }
      // Drop a corrupted partial buffer so the next notify can resync.
      if (!_jsonBuffer.toString().contains('{')) {
        _jsonBuffer.clear();
      }
    }
  }

  void _handleDisconnect() {
    if (_connState != DeviceConnectionState.connected) return;
    _cleanupConnection();
    _device = null;
    _setState(DeviceConnectionState.disconnected);
    _setError('Connection lost. Tap Connect to retry.');
  }

  void _setState(DeviceConnectionState state) {
    _connState = state;
    notifyListeners();
  }

  void _setError(String? msg) {
    _errorMessage = msg;
    notifyListeners();
  }

  @override
  void dispose() {
    _cleanupConnection();
    _logger.stop(); // flush any open recording; fire-and-forget
    _scannedDevices.clear();
    _deviceLabels.clear();
    super.dispose();
  }
}
