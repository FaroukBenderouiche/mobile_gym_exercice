import 'dart:typed_data';

import 'package:flutter_data_science_app/services/frame_encoder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  group('encodeYuv420Frame', () {
    test('produces a decodable JPEG with the source dimensions', () {
      final jpeg = _encodeGray(width: 8, height: 4, rotation: 0);

      expect(jpeg, isNotNull);
      final decoded = img.decodeJpg(jpeg!)!;
      expect(decoded.width, 8);
      expect(decoded.height, 4);
    });

    test('rotates clockwise by the camera sensor orientation', () {
      final jpeg = _encodeGray(width: 8, height: 4, rotation: 90);

      expect(jpeg, isNotNull);
      final decoded = img.decodeJpg(jpeg!)!;
      // A 90 degree rotation swaps width and height.
      expect(decoded.width, 4);
      expect(decoded.height, 8);
    });

    test('rejects invalid dimensions', () {
      expect(
        encodeYuv420Frame(
          width: 0,
          height: 4,
          rotationDegrees: 0,
          yPlane: Uint8List(0),
          yRowStride: 1,
          uPlane: Uint8List(0),
          uRowStride: 1,
          vPlane: Uint8List(0),
          vRowStride: 1,
        ),
        isNull,
      );
    });
  });
}

Uint8List? _encodeGray({
  required int width,
  required int height,
  required int rotation,
}) {
  final yLength = width * height;
  final uvLength = width * ((height + 1) ~/ 2);

  return encodeYuv420Frame(
    width: width,
    height: height,
    rotationDegrees: rotation,
    yPlane: Uint8List.fromList(List<int>.filled(yLength, 128)),
    yRowStride: width,
    uPlane: Uint8List.fromList(List<int>.filled(uvLength, 128)),
    uRowStride: width,
    vPlane: Uint8List.fromList(List<int>.filled(uvLength, 128)),
    vRowStride: width,
  );
}
