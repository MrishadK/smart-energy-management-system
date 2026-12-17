import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/status.dart' as status;

import '../../domain/models/solar_telemetry.dart';

/// State class that combines telemetry data with connection status
class TelemetryState {
  final SolarTelemetry telemetry;
  final ConnectionStatus connectionStatus;

  const TelemetryState({
    required this.telemetry,
    this.connectionStatus = ConnectionStatus.disconnected,
  });

  TelemetryState copyWith({
    SolarTelemetry? telemetry,
    ConnectionStatus? connectionStatus,
  }) {
    return TelemetryState(
      telemetry: telemetry ?? this.telemetry,
      connectionStatus: connectionStatus ?? this.connectionStatus,
    );
  }
}

/// WebSocket service that handles connection, reconnection, and message routing
class WebSocketService extends AsyncNotifier<SolarTelemetry> {
  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _reconnectTimer;
  String _baseUrl = '';
  int _reconnectAttempts = 0;
  static const _maxReconnectAttempts = 10;
  static const _reconnectDelay = Duration(seconds: 2);

  @override
  FutureOr<SolarTelemetry> build() {
    ref.onDispose(() {
      disconnect();
    });
    return const SolarTelemetry();
  }

  /// Connect to the ESP32 WebSocket server
  Future<void> connect(String ipAddress) async {
    if (ipAddress.isEmpty) return;

    // Disconnect any existing connection first
    await disconnect();

    _baseUrl = ipAddress;
    _reconnectAttempts = 0;

    // Set loading state
    state = const AsyncLoading();

    try {
      final wsUrl = 'ws://$ipAddress:81';
      _channel = WebSocketChannel.connect(Uri.parse(wsUrl));

      // Wait for connection to be established
      await _channel!.ready;

      if (!_baseUrl.contains(ipAddress)) return; // Cancelled during connection

      // Update state to connected
      state = const AsyncData(SolarTelemetry());

      _subscription = _channel!.stream.listen(
        _handleMessage,
        onError: _handleError,
        onDone: _handleDone,
      );
    } catch (e) {
      _scheduleReconnect();
      state = AsyncError(SolarTelemetry(), StackTrace.current);
    }
  }

  /// Handle incoming WebSocket messages
  void _handleMessage(dynamic message) {
    try {
      final json = jsonDecode(message as String) as Map<String, dynamic>;
      final telemetry = SolarTelemetry.fromJson(json);
      state = AsyncData(telemetry);
      _reconnectAttempts = 0; // Reset on successful message
    } catch (e) {
      // Ignore malformed messages
    }
  }

  /// Handle WebSocket errors
  void _handleError(dynamic error) {
    _scheduleReconnect();
  }

  /// Handle WebSocket connection close
  void _handleDone() {
    _scheduleReconnect();
  }

  /// Schedule automatic reconnection
  void _scheduleReconnect() {
    if (_reconnectAttempts >= _maxReconnectAttempts) return;

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_reconnectDelay, () {
      if (_baseUrl.isNotEmpty && _channel == null) {
        // Check if still disconnected before reconnecting
        connect(_baseUrl);
      }
    });
    _reconnectAttempts++;
  }

  /// Send relay command to ESP32
  void sendRelayCommand(bool state) {
    if (_channel == null) return;

    final command = RelayCommand(command: 'SET_RELAY', state: state);
    try {
      _channel!.sink.add(jsonEncode(command.toJson()));
    } catch (e) {
      // Silently handle send errors
    }
  }

  /// Disconnect from WebSocket server
  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _subscription?.cancel();
    _subscription = null;
    await _channel?.sink.close(status.goingAway);
    _channel = null;
    _reconnectAttempts = 0;
    // Reset to default state when disconnected
    state = const AsyncData(SolarTelemetry());
  }

  /// Update the server IP address
  void updateIpAddress(String ipAddress) {
    if (_baseUrl != ipAddress) {
      disconnect();
      connect(ipAddress);
    }
  }

  /// Get current connection status
  bool get isConnected => _channel != null;
}

/// Provider for WebSocket service
final webSocketServiceProvider =
    AsyncNotifierProvider<WebSocketService, SolarTelemetry>(
      WebSocketService.new,
    );

/// Provider for connection status based on WebSocket state
final connectionStatusProvider = Provider<ConnectionStatus>((ref) {
  final telemetryAsync = ref.watch(webSocketServiceProvider);
  final service = ref.read(webSocketServiceProvider.notifier);

  if (telemetryAsync.hasError || !service.isConnected) {
    return ConnectionStatus.disconnected;
  }

  if (telemetryAsync.isLoading) {
    return ConnectionStatus.connecting;
  }

  return ConnectionStatus.connected;
});

/// Provider for WebSocket service notifier (for direct method access)
final webSocketServiceNotifierProvider = Provider<WebSocketService>((ref) {
  return ref.read(webSocketServiceProvider.notifier);
});
