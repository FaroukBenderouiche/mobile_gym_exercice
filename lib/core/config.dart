/// App-wide configuration.
class AppConfig {
  AppConfig._();

  /// Compile-time override passed with `--dart-define=WS_URL=...`.
  ///
  /// Empty when the app was built without it.
  static const String wsUrlOverride = String.fromEnvironment('WS_URL');

  /// Fallback used when no `--dart-define` was supplied.
  ///
  /// The setup screen lets the user type and save the server address, so a
  /// DHCP change does not require editing this file or rebuilding.
  static const String _fallbackWsUrl = 'ws://172.18.5.211:8001/ws';

  /// WebSocket endpoint of the pose server on the PC.
  static const String wsUrl = wsUrlOverride == ''
      ? _fallbackWsUrl
      : wsUrlOverride;

  /// Whether the endpoint came from `--dart-define=WS_URL`.
  static bool get hasWsUrlOverride => wsUrlOverride.isNotEmpty;

  /// Upper bound on frames sent to the server per second.
  ///
  /// Frames are dropped (never queued) while the server is busy.
  static const int maxFps = 15;

  /// Minimum time between two captured frames.
  static const int frameIntervalMs = 1000 ~/ maxFps;

  /// If the server does not answer within this window, the in-flight frame is
  /// abandoned so streaming can continue instead of stalling forever.
  static const Duration frameTimeout = Duration(seconds: 2);

  /// JPEG quality used when encoding frames on the device.
  static const int jpegQuality = 75;
}
