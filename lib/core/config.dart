/// App-wide configuration.
class AppConfig {
  AppConfig._();

  /// WebSocket endpoint of the pose server on the PC.
  ///
  /// `ipconfig` changes this whenever the router hands the PC a new address.
  /// Override without editing this file:
  /// `flutter run --dart-define=WS_URL=ws://192.168.1.50:8001/ws`
  static const String wsUrl = String.fromEnvironment(
    'WS_URL',
    defaultValue: 'ws://192.168.1.20:8001/ws',
  );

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
