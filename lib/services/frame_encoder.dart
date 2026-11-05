import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../core/config.dart';

const int _kindYuv420 = 0;
const int _kindJpeg = 1;

/// Converts a camera frame to an upright JPEG that `cv2.imdecode` can read.
///
/// Android's camera plugin does not deliver JPEG frames for image streaming
/// (CameraX ignores `ImageFormatGroup.jpeg` and returns YUV420), so the raw
/// planes are converted to RGB and encoded here. The work runs in a background
/// isolate via [compute] to keep the UI thread responsive.
///
/// Returns `null` for unsupported formats or if encoding fails.
Future<Uint8List?> encodeFrameToJpeg(
  CameraImage image, {
  required int rotationDegrees,
}) async {
  final request = _buildRequest(image, rotationDegrees);
  if (request == null) return null;

  try {
    return await compute(_encodeFrame, request);
  } catch (_) {
    return null;
  }
}

List<Object?>? _buildRequest(CameraImage image, int rotationDegrees) {
  final format = image.format.group;
  final rotation = ((rotationDegrees % 360) + 360) % 360;

  if (format == ImageFormatGroup.jpeg && image.planes.isNotEmpty) {
    return <Object?>[
      _kindJpeg,
      image.width,
      image.height,
      rotation,
      image.planes[0].bytes,
    ];
  }

  if (format == ImageFormatGroup.yuv420 && image.planes.length >= 3) {
    final y = image.planes[0];
    final u = image.planes[1];
    final v = image.planes[2];
    return <Object?>[
      _kindYuv420,
      image.width,
      image.height,
      rotation,
      y.bytes,
      y.bytesPerRow,
      y.bytesPerPixel ?? 1,
      u.bytes,
      u.bytesPerRow,
      u.bytesPerPixel ?? 1,
      v.bytes,
      v.bytesPerRow,
      v.bytesPerPixel ?? 1,
    ];
  }

  return null;
}

Uint8List? _encodeFrame(List<Object?> request) {
  final kind = request[0] as int;
  final width = request[1] as int;
  final height = request[2] as int;
  final rotation = request[3] as int;

  if (kind == _kindJpeg) {
    final bytes = request[4] as Uint8List;
    if (rotation == 0) return bytes;
    final decoded = img.decodeJpg(bytes);
    if (decoded == null) return null;
    return img.encodeJpg(
      img.copyRotate(decoded, angle: rotation),
      quality: AppConfig.jpegQuality,
    );
  }

  if (kind != _kindYuv420 || width <= 0 || height <= 0) return null;

  return encodeYuv420Frame(
    width: width,
    height: height,
    rotationDegrees: rotation,
    yPlane: request[4] as Uint8List,
    yRowStride: request[5] as int,
    yPixelStride: request[6] as int,
    uPlane: request[7] as Uint8List,
    uRowStride: request[8] as int,
    uPixelStride: request[9] as int,
    vPlane: request[10] as Uint8List,
    vRowStride: request[11] as int,
    vPixelStride: request[12] as int,
  );
}

/// Converts YUV420 planes to an upright JPEG.
///
/// Exposed for tests; [encodeFrameToJpeg] is the production entry point.
Uint8List? encodeYuv420Frame({
  required int width,
  required int height,
  required int rotationDegrees,
  required Uint8List yPlane,
  required int yRowStride,
  int yPixelStride = 1,
  required Uint8List uPlane,
  required int uRowStride,
  int uPixelStride = 2,
  required Uint8List vPlane,
  required int vRowStride,
  int vPixelStride = 2,
}) {
  if (width <= 0 || height <= 0) return null;

  final rgb = Uint8List(width * height * 3);
  var offset = 0;

  for (var y = 0; y < height; y++) {
    final yBase = y * yRowStride;
    final uvRow = y >> 1;
    final uBase = uvRow * uRowStride;
    final vBase = uvRow * vRowStride;

    for (var x = 0; x < width; x++) {
      final yValue = yPlane[yBase + x * yPixelStride];
      final uvColumn = x >> 1;
      final uValue = uPlane[uBase + uvColumn * uPixelStride] - 128;
      final vValue = vPlane[vBase + uvColumn * vPixelStride] - 128;

      rgb[offset++] = _clamp8(yValue + 1.402 * vValue);
      rgb[offset++] = _clamp8(yValue - 0.344136 * uValue - 0.714136 * vValue);
      rgb[offset++] = _clamp8(yValue + 1.772 * uValue);
    }
  }

  var frame = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgb.buffer,
    numChannels: 3,
    order: img.ChannelOrder.rgb,
  );

  final rotation = ((rotationDegrees % 360) + 360) % 360;
  if (rotation != 0) {
    frame = img.copyRotate(frame, angle: rotation);
  }

  return img.encodeJpg(frame, quality: AppConfig.jpegQuality);
}

int _clamp8(double value) {
  if (value <= 0) return 0;
  if (value >= 255) return 255;
  return value.round();
}
