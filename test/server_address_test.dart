import 'package:flutter_data_science_app/core/server_address.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('server address helpers', () {
    test('normalises common ways of typing the address', () {
      expect(normalizeServerAddress('192.168.1.20:8001'), '192.168.1.20:8001');
      expect(normalizeServerAddress(' 192.168.1.20 '), '192.168.1.20:8001');
      expect(
        normalizeServerAddress('192.168.1.20:8001/ws'),
        '192.168.1.20:8001',
      );
      expect(
        normalizeServerAddress('ws://192.168.1.20:8001/ws'),
        '192.168.1.20:8001',
      );
      expect(normalizeServerAddress('http://my-pc:9000'), 'my-pc:9000');
    });

    test('rejects unusable input', () {
      expect(normalizeServerAddress(''), isNull);
      expect(normalizeServerAddress('   '), isNull);
      expect(normalizeServerAddress('ws://'), isNull);
      expect(normalizeServerAddress('not a host!'), isNull);
      expect(normalizeServerAddress('192.168.1.20:99999'), isNull);
    });

    test('builds the WebSocket endpoint', () {
      expect(wsUrlFor('192.168.1.20:8001'), 'ws://192.168.1.20:8001/ws');
      expect(wsUrlFor('bad host'), isNull);
    });

    test('extracts host and port from a full URL', () {
      expect(
        serverAddressFromUrl('ws://172.18.5.211:8001/ws'),
        '172.18.5.211:8001',
      );
      expect(serverAddressFromUrl('not a url'), isNull);
    });
  });
}
