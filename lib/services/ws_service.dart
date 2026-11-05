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
    _subscription = channel.stream.listen(
      _onMessage,
      onError: (Object _) => _onDisconnected(channel),
      onDone: () => _onDisconnected(channel),
      cancelOnError: true,
    );
  }

  void _onMessage(dynamic message) {
    _busy = false;
    _replyTimer?.cancel();

    if (message is! String) return;
    try {
      final decoded = jsonDecode(message);
      if (decoded is! Map<String, dynamic>) return;
      if (!_resultsController.isClosed) {
        _resultsController.add(PoseResult.fromJson(decoded));
      }
    } catch (_) {
      // Ignore a malformed reply; the next frame will be sent shortly.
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
