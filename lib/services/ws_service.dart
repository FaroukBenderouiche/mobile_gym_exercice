import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/config.dart';
import '../models/pose_result.dart';

enum WsStatus { disconnected, connecting, connected }

/// Single-frame-at-a-time WebSocket client for the pose server.
///
/// Only one frame is in flight at any moment. While waiting for the reply the
/// next frames are dropped, so the app never builds up latency. If the server
/// stops answering, the in-flight frame times out and streaming resumes.
class WsService {
  final _resultsController = StreamController<PoseResult>.broadcast();
  final _statusController = StreamController<WsStatus>.broadcast();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _replyTimer;

  Uri? _uri;
  WsStatus _status = WsStatus.disconnected;
  bool _busy = false;
  bool _disposed = false;
  int _attempt = 0;

  /// Invoked every time the socket becomes usable, including reconnects.
  ///
  /// The live screen uses it to re-send the session config so the server
  /// keeps the selected exercise and view after a network blip.
  void Function()? onConnected;

  Stream<PoseResult> get results => _resultsController.stream;

  Stream<WsStatus> get status => _statusController.stream;

  WsStatus get currentStatus => _status;

  /// Whether a frame can be sent right now (connected and no frame in flight).
  bool get canSend => !_disposed && _status == WsStatus.connected && !_busy;

  void connect(String url) {
    if (_disposed) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      _emitStatus(WsStatus.disconnected);
      return;
    }
    _uri = uri;
    _attempt = 0;
    unawaited(_open());
  }

  Future<void> _open() async {
    final uri = _uri;
    if (_disposed || uri == null) return;

    _reconnectTimer?.cancel();
    _subscription?.cancel();
    _subscription = null;
    _busy = false;
    _replyTimer?.cancel();
    _emitStatus(WsStatus.connecting);

    // Make sure a previous socket (e.g. from a manual retry) is not leaked.
    final previous = _channel;
    _channel = null;
    if (previous != null) unawaited(previous.sink.close());

    final channel = WebSocketChannel.connect(uri);
    _channel = channel;

    try {
      await channel.ready.timeout(const Duration(seconds: 6));
    } catch (_) {
      if (identical(_channel, channel)) {
        _channel = null;
        _emitStatus(WsStatus.disconnected);
        unawaited(channel.sink.close());
        _scheduleReconnect();
      }
      return;
    }

    if (_disposed || !identical(_channel, channel)) {
      unawaited(channel.sink.close());
      return;
    }

    _attempt = 0;
    _emitStatus(WsStatus.connected);
    try {
      onConnected?.call();
    } catch (_) {
      // A failing callback must not break streaming.
    }
    _subscription = channel.stream.listen(
      _onMessage,
      onError: (Object _) => _onDisconnected(channel),
      onDone: () => _onDisconnected(channel),
      cancelOnError: true,
    );
  }

  void _onMessage(dynamic message) {
    if (message is! String) return;

    Map<String, dynamic>? decoded;
    try {
      final value = jsonDecode(message);
      // The pose reply always carries keypoints. Other text messages (such
      // as the {"status":"configured"} ack) must not release the frame lock
      // while a frame is genuinely still in flight.
      if (value is Map<String, dynamic> && value.containsKey('keypoints')) {
        decoded = value;
      }
    } catch (_) {
      // Ignore a malformed reply; the frame timeout will release the lock.
    }

    if (decoded == null) return;

    _busy = false;
    _replyTimer?.cancel();
    if (!_resultsController.isClosed) {
      _resultsController.add(PoseResult.fromJson(decoded));
    }
  }

  /// Sends [jpeg] unless a frame is already in flight.
  void sendFrame(Uint8List jpeg) {
    final channel = _channel;
    if (_disposed ||
        _busy ||
        _status != WsStatus.connected ||
        channel == null ||
        jpeg.isEmpty) {
      return;
    }

    _busy = true;
    try {
      channel.sink.add(jpeg);
    } catch (_) {
      _busy = false;
      return;
    }

    _replyTimer?.cancel();
    _replyTimer = Timer(AppConfig.frameTimeout, () => _busy = false);
  }

  /// Sends a text control message (e.g. the session config or a reset).
  ///
  /// Does nothing unless the socket is connected. Text messages do not use
  /// the single-frame lock, so they are never dropped by a pending frame.
  void sendText(String message) {
    final channel = _channel;
    if (_disposed || _status != WsStatus.connected || channel == null) return;

    try {
      channel.sink.add(message);
    } catch (_) {
      // The socket is going away; the reconnect loop will take over.
    }
  }

  void _onDisconnected(WebSocketChannel channel) {
    if (!identical(_channel, channel)) return;

    _subscription?.cancel();
    _subscription = null;
    _channel = null;
    _busy = false;
    _replyTimer?.cancel();
    _emitStatus(WsStatus.disconnected);
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _reconnectTimer?.cancel();

    final exponent = _attempt > 4 ? 4 : _attempt;
    final delayMs = 500 * (1 << exponent);
    _attempt++;
    _reconnectTimer = Timer(Duration(milliseconds: delayMs), () {
      unawaited(_open());
    });
  }

  void _emitStatus(WsStatus value) {
    _status = value;
    if (!_statusController.isClosed) _statusController.add(value);
  }

  void close() {
    if (_disposed) return;
    _disposed = true;

    _reconnectTimer?.cancel();
    _replyTimer?.cancel();
    _subscription?.cancel();
    _subscription = null;

    final channel = _channel;
    _channel = null;
    if (channel != null) unawaited(channel.sink.close());

    _busy = false;
    _emitStatus(WsStatus.disconnected);
    unawaited(_resultsController.close());
    unawaited(_statusController.close());
  }
}
