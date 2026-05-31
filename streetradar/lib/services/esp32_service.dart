import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../models/radar_data.dart';

enum DeviceConnectionState {
  disconnected,
  scanning,
  connecting,
  connected,
}

class Esp32Service extends ChangeNotifier {
  static const String deviceName = 'StreetRadar';

  // BLE UUIDs — must match the ESP32 firmware
  static final Guid serviceUuid = Guid('f0debc9a-7856-3412-f0de-bc9a78563412');
  static final Guid radarCharUuid = Guid('89674523-01ef-cdab-8967-452301efcdab');

  DeviceConnectionState _connState = DeviceConnectionState.disconnected;
  RadarData? _latestData;
  String? _errorMessage;

  BluetoothDevice? _device;
  StreamSubscription<List<int>>? _notifySub;
  StreamSubscription<BluetoothConnectionState>? _connSub;

  DeviceConnectionState get connState => _connState;
  RadarData? get latestData => _latestData;
  String? get errorMessage => _errorMessage;
  bool get isConnected => _connState == DeviceConnectionState.connected;

  Future<void> connect() async {
    if (_connState != DeviceConnectionState.disconnected) return;

    _setError(null);
    _setState(DeviceConnectionState.scanning);

    try {
      if (await FlutterBluePlus.isSupported == false) {
        _setError('Bluetooth is not supported on this device.');
        _setState(DeviceConnectionState.disconnected);
        return;
      }

      final adapterState = await FlutterBluePlus.adapterState.first;
      if (adapterState != BluetoothAdapterState.on) {
        _setError('Please enable Bluetooth to connect to StreetRadar.');
        _setState(DeviceConnectionState.disconnected);
        return;
      }

      // Disconnect any existing system-level connection to the device
      await _clearExistingBond();

      // Stop any ongoing scan
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }

      // Scan for the StreetRadar device
      BluetoothDevice? found;
      final scanSub = FlutterBluePlus.onScanResults.listen((results) {
        for (final r in results) {
          if (r.advertisementData.advName == deviceName) {
            found = r.device;
            break;
          }
        }
      });

      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 8),
        withServices: [serviceUuid],
      );

      await FlutterBluePlus.stopScan();
      await scanSub.cancel();

      if (found == null) {
        _setError(
          'Could not find "$deviceName" device. '
          'Make sure the device is powered on and nearby.',
        );
        _setState(DeviceConnectionState.disconnected);
        return;
      }

      _device = found;
      _setState(DeviceConnectionState.connecting);

      // Connect directly — no auto-reconnect, no system bonding
      await _device!.connect(
        timeout: const Duration(seconds: 10),
        autoConnect: false,
      );

      // Listen for disconnection before discovering services
      _connSub = _device!.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) {
          _handleDisconnect();
        }
      });

      // Discover services
      final services = await _device!.discoverServices();

      BluetoothCharacteristic? radarChar;
      for (final svc in services) {
        if (svc.uuid == serviceUuid) {
          for (final chr in svc.characteristics) {
            if (chr.uuid == radarCharUuid) {
              radarChar = chr;
              break;
            }
          }
          break;
        }
      }

      if (radarChar == null) {
        _setError('Connected but radar service not found on device.');
        await _device!.disconnect();
        _setState(DeviceConnectionState.disconnected);
        return;
      }

      // Subscribe to radar notifications
      await radarChar.setNotifyValue(true);
      _notifySub = radarChar.onValueReceived.listen(_onRadarData);

      _setState(DeviceConnectionState.connected);
    } catch (e) {
      _setError('Connection failed: $e');
      _cleanupConnection();
      _setState(DeviceConnectionState.disconnected);
    }
  }

  Future<void> disconnect() async {
    _cleanupConnection();
    try {
      await _device?.disconnect();
    } catch (_) {}
    _device = null;
    _setState(DeviceConnectionState.disconnected);
  }

  /// Clear any bond created by connecting through system Bluetooth settings.
  /// This prevents the "remove bond" error when the app connects directly.
  Future<void> _clearExistingBond() async {
    try {
      // On Android, remove any existing bond for previously seen devices
      if (Platform.isAndroid) {
        final connectedDevices = FlutterBluePlus.connectedDevices;
        for (final d in connectedDevices) {
          if (d.platformName == deviceName) {
            await d.disconnect();
          }
        }
      }
    } catch (_) {}
  }

  void _onRadarData(List<int> bytes) {
    try {
      final raw = utf8.decode(bytes);
      final Map<String, dynamic> json = jsonDecode(raw);
      if (json['t'] == 'r') {
        _latestData = RadarData.fromJson(json);
        notifyListeners();
      }
    } catch (_) {}
  }

  void _handleDisconnect() {
    _cleanupConnection();
    _device = null;
    _setState(DeviceConnectionState.disconnected);
    _setError('Connection lost. Tap Connect to retry.');
  }

  void _cleanupConnection() {
    _notifySub?.cancel();
    _notifySub = null;
    _connSub?.cancel();
    _connSub = null;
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
    super.dispose();
  }
}
