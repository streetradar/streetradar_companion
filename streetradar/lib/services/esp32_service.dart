import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:wifi_iot/wifi_iot.dart';

import '../models/radar_data.dart';

enum DeviceConnectionState {
  disconnected,
  connectingWifi,
  connectingWs,
  connected,
}

class Esp32Service extends ChangeNotifier {
  static const String ssid = 'StreetRadar_AP';
  static const String host = '192.168.4.1';
  static final Uri _wsUri = Uri.parse('ws://$host/ws');
  static final Uri _captureUri = Uri.parse('http://$host/capture.jpg');
  static final Uri _healthUri = Uri.parse('http://$host/health');

  final HttpClient _httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4);

  DeviceConnectionState _connState = DeviceConnectionState.disconnected;
  RadarData? _latestData;
  int _sensitivity = 50;
  String? _errorMessage;
  Map<String, dynamic>? _deviceHealth;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  static const _maxReconnectAttempts = 5;

  DeviceConnectionState get connState => _connState;
  RadarData? get latestData => _latestData;
  int get sensitivity => _sensitivity;
  String? get errorMessage => _errorMessage;
  Map<String, dynamic>? get deviceHealth => _deviceHealth;

  bool get isConnected => _connState == DeviceConnectionState.connected;

  Future<void> connect() async {
    if (_connState != DeviceConnectionState.disconnected) {
      return;
    }

    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _setError(null);
    _setState(DeviceConnectionState.connectingWifi);

    try {
      await WiFiForIoTPlugin.forceWifiUsage(false);
    } catch (_) {}
    try {
      await WiFiForIoTPlugin.disconnect();
    } catch (_) {}

    await Future<void>.delayed(const Duration(milliseconds: 500));

    bool ok = false;
    try {
      ok = await WiFiForIoTPlugin.connect(
        ssid,
        password: '',
        security: NetworkSecurity.NONE,
        withInternet: false,
      );
    } catch (e) {
      _setError('Wi-Fi error: $e');
    }

    if (!ok) {
      _setState(DeviceConnectionState.disconnected);
      _setError(
        'Could not connect to $ssid. Make sure the device is powered on.',
      );
      return;
    }

    try {
      await WiFiForIoTPlugin.forceWifiUsage(true);
    } catch (_) {}

    await Future<void>.delayed(const Duration(seconds: 3));
    _setState(DeviceConnectionState.connectingWs);

    try {
      _channel = WebSocketChannel.connect(_wsUri);
      await _channel!.ready;
    } catch (e) {
      _setError('WebSocket error: $e');
      _cleanupWs();
      _setState(DeviceConnectionState.disconnected);
      return;
    }

    _sub = _channel!.stream.listen(
      _onMessage,
      onError: (_) => _handleWsClose(),
      onDone: _handleWsClose,
    );

    _setState(DeviceConnectionState.connected);
    _sendSensitivity(_sensitivity);
    unawaited(refreshHealth());
  }

  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _cleanupWs();
    _deviceHealth = null;
    _setState(DeviceConnectionState.disconnected);

    try {
      await WiFiForIoTPlugin.forceWifiUsage(false);
    } catch (_) {}
    try {
      await WiFiForIoTPlugin.disconnect();
    } catch (_) {}
  }

  void setSensitivity(int level) {
    _sensitivity = level.clamp(0, 100);
    if (isConnected) {
      _sendSensitivity(_sensitivity);
    }
    notifyListeners();
  }

  Future<Uint8List> fetchCapture() async {
    if (!isConnected) {
      throw StateError('ESP32 is not connected');
    }

    final request = await _httpClient.getUrl(_captureUri);
    request.headers.set(HttpHeaders.acceptHeader, 'image/jpeg');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Capture request failed with ${response.statusCode}',
        uri: _captureUri,
      );
    }

    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<void> refreshHealth() async {
    if (!isConnected) {
      return;
    }

    try {
      final request = await _httpClient.getUrl(_healthUri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        return;
      }
      final body = await utf8.decoder.bind(response).join();
      final json = jsonDecode(body);
      if (json is Map<String, dynamic>) {
        _deviceHealth = json;
        notifyListeners();
      }
    } catch (_) {}
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) {
      return;
    }

    try {
      final Map<String, dynamic> json = jsonDecode(raw);
      if (json['t'] == 'r') {
        _latestData = RadarData.fromJson(json);
        notifyListeners();
      }
    } catch (_) {}
  }

  void _sendSensitivity(int level) {
    _channel?.sink.add('{"t":"s","v":$level}');
  }

  void _handleWsClose() {
    _cleanupWs();

    if (_reconnectAttempts < _maxReconnectAttempts) {
      _reconnectAttempts++;
      _setState(DeviceConnectionState.connectingWs);
      _setError(
        'Connection lost. Reconnecting... ($_reconnectAttempts/$_maxReconnectAttempts)',
      );
      _reconnectTimer = Timer(const Duration(seconds: 2), _reconnectWsOnly);
    } else {
      _reconnectAttempts = 0;
      _deviceHealth = null;
      _setState(DeviceConnectionState.disconnected);
      _setError(
        'Connection lost after $_maxReconnectAttempts attempts. Tap Connect to retry.',
      );
      unawaited(
        WiFiForIoTPlugin.forceWifiUsage(false).catchError((_) => false),
      );
    }
  }

  Future<void> _reconnectWsOnly() async {
    _reconnectTimer = null;
    if (_connState == DeviceConnectionState.disconnected) {
      return;
    }

    try {
      await WiFiForIoTPlugin.forceWifiUsage(true);
    } catch (_) {}

    try {
      _channel = WebSocketChannel.connect(_wsUri);
      await _channel!.ready;
    } catch (_) {
      _handleWsClose();
      return;
    }

    _sub = _channel!.stream.listen(
      _onMessage,
      onError: (_) => _handleWsClose(),
      onDone: _handleWsClose,
    );

    _reconnectAttempts = 0;
    _setError(null);
    _setState(DeviceConnectionState.connected);
    _sendSensitivity(_sensitivity);
    unawaited(refreshHealth());
  }

  void _cleanupWs() {
    _sub?.cancel();
    _channel?.sink.close();
    _sub = null;
    _channel = null;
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
    _reconnectTimer?.cancel();
    _cleanupWs();
    _httpClient.close(force: true);
    super.dispose();
  }
}
