/// Helpers for the editable server address used by the setup screen.
library;

/// Default port used by the coach server when none is typed.
const int defaultServerPort = 8001;

/// Normalises whatever the user typed into `host:port`.
///
/// Accepts `192.168.1.20:8001`, `192.168.1.20` (port defaults to 8001),
/// `ws://192.168.1.20:8001/ws` and `http://host:8001`.
///
/// Returns `null` when the value does not look like a usable host.
String? normalizeServerAddress(String input) {
  var value = input.trim();
  if (value.isEmpty) return null;

  // Strip a scheme if present; the app always talks ws://.
  final schemeIndex = value.indexOf('://');
  if (schemeIndex >= 0) {
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) return null;
    if (!_isValidHost(uri.host)) return null;

    final port = uri.hasPort ? uri.port : defaultServerPort;
    if (!_isValidPort(port)) return null;

    return '${uri.host}:$port';
  }

  // Drop any path such as a trailing `/ws`.
  final slashIndex = value.indexOf('/');
  if (slashIndex >= 0) value = value.substring(0, slashIndex);
  if (value.isEmpty) return null;

  final uri = Uri.tryParse('ws://$value');
  if (uri == null || uri.host.isEmpty) return null;
  if (!_isValidHost(uri.host)) return null;

  final port = uri.hasPort ? uri.port : defaultServerPort;
  if (!_isValidPort(port)) return null;

  return '${uri.host}:$port';
}

/// Builds the WebSocket endpoint from a normalised `host:port` value.
///
/// Returns `null` when [address] is not valid.
String? wsUrlFor(String address, {String path = '/ws'}) {
  final normalized = normalizeServerAddress(address);
  if (normalized == null) return null;

  return 'ws://$normalized$path';
}

/// Extracts `host:port` from a full URL (e.g. the `WS_URL` dart-define).
String? serverAddressFromUrl(String url) => normalizeServerAddress(url);

bool _isValidHost(String host) {
  if (host.isEmpty || host.length > 253) return false;
  // IPv4, hostname, or a bracketed IPv6 literal handled by Uri.
  if (host.contains(':')) return false;

  return RegExp(r'^[A-Za-z0-9]([A-Za-z0-9\-\.]*[A-Za-z0-9])?$').hasMatch(host);
}

bool _isValidPort(int port) => port >= 1 && port <= 65535;
