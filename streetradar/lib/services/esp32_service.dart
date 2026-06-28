import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/radar_data.dart';

enum DeviceConnectionState { disconnected, scanning, connecting, connected }

class Esp32Service extends ChangeNotifier {
  static const String deviceName = 'StreetRadar';

  DeviceConnectionState _connState = DeviceConnectionState.disconnected;
  RadarData? _latestData;
  String? _errorMessage;

  BluetoothDevice? _device;
  bool _teardownInProgress = false;
  final StringBuffer _jsonBuffer = StringBuffer();
  StreamSubscription<List<int>>? _notifySub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<BluetoothBondState>? _bondSub;
  StreamSubscription<List<ScanResult>>? _scanSub;

  /// Devices discovered during the current scan.
  final List<BluetoothDevice> _scannedDevices = [];

  DeviceConnectionState get connState => _connState;
  RadarData? get latestData => _latestData;
  String? get errorMessage => _errorMessage;
  bool get isConnected => _connState == DeviceConnectionState.connected;
  List<BluetoothDevice> get scannedDevices =>
      List.unmodifiable(_scannedDevices);

  /// Start scanning for StreetRadar devices. Discovered devices are added to
  /// [scannedDevices] and shown in the UI; the user then taps Connect on one.
  Future<void> startScan() async {
    if (_connState == DeviceConnectionState.scanning) return;

    _setError(null);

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

    _cleanupConnection();
    _scannedDevices.clear();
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
          final name = r.advertisementData.advName.isNotEmpty
              ? r.advertisementData.advName
              : r.device.platformName;
          if (kDebugMode) {
            debugPrint('BLE scan: "$name" ${r.device.remoteId}');
          }
          if (name == deviceName && !_scannedDevices.contains(r.device)) {
            _scannedDevices.add(r.device);
            notifyListeners();
          }
        }
      });
      FlutterBluePlus.cancelWhenScanComplete(_scanSub!);

      await FlutterBluePlus.startScan(
        withNames: [deviceName],
        timeout: const Duration(seconds: 10),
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

      await dev.connect(
        timeout: const Duration(seconds: 15),
        autoConnect: false,
        mtu: Platform.isAndroid ? 512 : null,
      );

      await dev.connectionState
          .where((s) => s == BluetoothConnectionState.connected)
          .first
          .timeout(const Duration(seconds: 15));

      // Notifications are capped at MTU-3 (20 bytes until exchange completes).
      try {
        await dev.mtu
            .where((m) => m > 23)
            .first
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
      if (kDebugMode) {
        debugPrint('BLE MTU: ${dev.mtuNow}');
      }

      if (_connState != DeviceConnectionState.connecting) return;

      final services = await dev.discoverServices();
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
        _setError('Connected but radar service not found on device.');
        await _teardownDevice(dev);
        return;
      }

      if (kDebugMode) {
        debugPrint('Radar notify char: ${radarChar.uuid}');
      }

      _notifySub = radarChar.onValueReceived.listen(_onRadarData);
      dev.cancelWhenDisconnected(_notifySub!);
      await radarChar.setNotifyValue(true);

      try {
        final initial = await radarChar.read();
        if (initial.isNotEmpty) _onRadarData(initial);
      } catch (e) {
        if (kDebugMode) debugPrint('Initial radar read failed: $e');
      }

      _setState(DeviceConnectionState.connected);
    } catch (e) {
      _setError('Connection failed: $e');
      await _teardownDevice(dev);
    }
  }

  /// Custom radar service is the only non-standard (non-1800/1801) service with
  /// a notify characteristic. Do not match 128-bit UUID strings — Android
  /// reports them in reversed byte order vs our canonical Guid constants.
  BluetoothCharacteristic? _findRadarCharacteristic(
    List<BluetoothService> services,
  ) {
    for (final svc in services) {
      final short = svc.uuid.str.toLowerCase();
      if (short == '1800' || short == '1801') continue;

      for (final chr in svc.characteristics) {
        if (chr.properties.notify) {
          return chr;
        }
      }
    }
    return null;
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
      if (json['t'] == 'r') {
        _latestData = RadarData.fromJson(json);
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
    _scannedDevices.clear();
    super.dispose();
  }
}
