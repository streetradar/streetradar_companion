import 'dart:async';
import 'dart:convert';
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
  static const _ssid   = 'StreetRadar_AP';
  static const _wsUrl  = 'ws://192.168.4.1/ws';

  DeviceConnectionState _connState = DeviceConnectionState.disconnected;
  RadarData?   _latestData;
  int          _sensitivity = 50;
  String?      _errorMessage;
  final List<AlertEvent> _alerts = [];

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer?  _reconnectTimer;
  int     _reconnectAttempts = 0;
  static const _maxReconnectAttempts = 5;

  // ---- Getters -------------------------------------------------------
  DeviceConnectionState get connState   => _connState;
  RadarData?            get latestData  => _latestData;
  int                   get sensitivity => _sensitivity;
  String?               get errorMessage => _errorMessage;
  List<AlertEvent>      get alerts       => List.unmodifiable(_alerts);

  bool get isConnected => _connState == DeviceConnectionState.connected;

  // ---- Connect -------------------------------------------------------
  Future<void> connect() async {
    if (_connState != DeviceConnectionState.disconnected) return;

    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _setError(null);
    _setState(DeviceConnectionState.connectingWifi);

    // Release any leftover Wi-Fi binding from a previous session so Android
    // doesn't treat the network as "already connected" and refuse to rejoin.
    try { await WiFiForIoTPlugin.forceWifiUsage(false); } catch (_) {}
    try { await WiFiForIoTPlugin.disconnect(); } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 500));

    // Connect the phone's Wi-Fi to the ESP32 access point.
    // withInternet: false prevents Android from switching back to cellular
    // just because the hotspot has no internet.
    bool ok = false;
    try {
      ok = await WiFiForIoTPlugin.connect(
        _ssid,
        password: '',
        security: NetworkSecurity.NONE,
        withInternet: false,
      ) ?? false;
    } catch (e) {
      _setError('Wi-Fi error: $e');
    }

    if (!ok) {
      _setState(DeviceConnectionState.disconnected);
      _setError('Could not connect to $_ssid. Make sure the device is powered on.');
      return;
    }

    // Force ALL socket traffic (including Dart's dart:io sockets) through the
    // ESP32 Wi-Fi network. On Android 10+, bindProcessToNetwork is required
    // or the OS routes WebSocket traffic through the default network (cellular).
    try {
      await WiFiForIoTPlugin.forceWifiUsage(true);
    } catch (_) {}

    // Give the DHCP client time to obtain 192.168.4.x (ESP32 DHCP can be slow).
    await Future<void>.delayed(const Duration(seconds: 3));

    _setState(DeviceConnectionState.connectingWs);

    try {
      _channel = WebSocketChannel.connect(Uri.parse(_wsUrl));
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
      onDone:  _handleWsClose,
    );

    _setState(DeviceConnectionState.connected);
    _sendSensitivity(_sensitivity); // sync slider to device
  }

  // ---- Disconnect ----------------------------------------------------
  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _cleanupWs();
    _setState(DeviceConnectionState.disconnected);
    try {
      await WiFiForIoTPlugin.forceWifiUsage(false); // restore default routing
    } catch (_) {}
    try {
      await WiFiForIoTPlugin.disconnect();
    } catch (_) {}
  }

  // ---- Sensitivity ---------------------------------------------------
  void setSensitivity(int level) {
    _sensitivity = level.clamp(0, 100);
    if (isConnected) _sendSensitivity(_sensitivity);
    notifyListeners();
  }

  // ---- Internal ------------------------------------------------------
  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final Map<String, dynamic> json = jsonDecode(raw);
      if (json['t'] == 'r') {
        _latestData = RadarData.fromJson(json);
        _checkAlerts(_latestData!);
        notifyListeners();
      }
    } catch (_) {}
  }

  void _checkAlerts(RadarData data) {
    if (data.targetState == TargetState.none) return;

    final distCm = data.movingDistCm > 0 ? data.movingDistCm : data.staticDistCm;
    if (distCm <= 0) return;

    // Alert threshold scales with sensitivity: at 100% alert up to 5 m,
    // at 0% only alert within 0.5 m.
    final thresholdCm = 50 + (_sensitivity * 450 ~/ 100);
    if (distCm > thresholdCm) return;

    final severity = distCm < 100
        ? AlertSeverity.critical
        : distCm < 200
            ? AlertSeverity.warning
            : AlertSeverity.info;

    _alerts.insert(
      0,
      AlertEvent(
        timestamp: DateTime.now(),
        distanceCm: distCm,
        isMoving: data.hasMovingTarget,
        severity: severity,
      ),
    );
    if (_alerts.length > 200) _alerts.removeLast();
    notifyListeners();
  }

  void _sendSensitivity(int level) {
    _channel?.sink.add('{"t":"s","v":$level}');
  }

  void _handleWsClose() {
    _cleanupWs();

    if (_reconnectAttempts < _maxReconnectAttempts) {
      // Keep the Wi-Fi association; just reconnect the WebSocket after a short
      // pause. This recovers from ECONNRESET (Android Doze / battery opt.)
      // without the full 3-second DHCP wait.
      _reconnectAttempts++;
      _setState(DeviceConnectionState.connectingWs);
      _setError('Connection lost. Reconnecting… ($_reconnectAttempts/$_maxReconnectAttempts)');
      _reconnectTimer = Timer(const Duration(seconds: 2), _reconnectWsOnly);
    } else {
      // Gave up after _maxReconnectAttempts – let the user decide.
      _reconnectAttempts = 0;
      _setState(DeviceConnectionState.disconnected);
      _setError('Connection lost after $_maxReconnectAttempts attempts. Tap Connect to retry.');
      // Release the process-level Wi-Fi binding now that we're fully giving up.
      WiFiForIoTPlugin.forceWifiUsage(false).catchError((_) {});
    }
  }

  Future<void> _reconnectWsOnly() async {
    _reconnectTimer = null;
    // Guard: user may have called disconnect() while timer was pending.
    if (_connState == DeviceConnectionState.disconnected) return;

    // Re-apply network binding in case Android dropped it during the reset.
    try { await WiFiForIoTPlugin.forceWifiUsage(true); } catch (_) {}

    try {
      _channel = WebSocketChannel.connect(Uri.parse(_wsUrl));
      await _channel!.ready;
    } catch (_) {
      _handleWsClose(); // increments counter and schedules next retry
      return;
    }

    _sub = _channel!.stream.listen(
      _onMessage,
      onError: (_) => _handleWsClose(),
      onDone:  _handleWsClose,
    );

    _reconnectAttempts = 0;
    _setError(null);
    _setState(DeviceConnectionState.connected);
    _sendSensitivity(_sensitivity);
  }

  void _cleanupWs() {
    _sub?.cancel();
    _channel?.sink.close();
    _sub = null;
    _channel = null;
  }

  void _setState(DeviceConnectionState s) {
    _connState = s;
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
    super.dispose();
  }
}
