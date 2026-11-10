import 'package:flutter/material.dart';

import '../models/pose_result.dart';

/// COCO-17 skeleton edges (same keypoint order as YOLO pose models).
const List<List<int>> _skeletonEdges = <List<int>>[
  <int>[5, 7], <int>[7, 9], // left arm
  <int>[6, 8], <int>[8, 10], // right arm
  <int>[5, 6], <int>[11, 12], // shoulders, hips
  <int>[5, 11], <int>[6, 12], // torso
  <int>[11, 13], <int>[13, 15], // left leg
  <int>[12, 14], <int>[14, 16], // right leg
  <int>[0, 1], <int>[0, 2], // nose to eyes
  <int>[1, 3], <int>[2, 4], // eyes to ears
];

class SkeletonPainter extends CustomPainter {
  SkeletonPainter(this.pose, {this.minConfidence = 0.4});

  final PoseResult? pose;
  final double minConfidence;

  static const Color _lineColor = Color(0xFF69F0AE);
  static const Color _jointColor = Color(0xFFFF5252);
  static const Color _highlightColor = Color(0xFFFFAB40);

  @override
  void paint(Canvas canvas, Size size) {
    final result = pose;
    if (result == null || result.isEmpty || size.isEmpty) return;

    final pointCount = result.points.length;
    if (pointCount == 0) return;

    final highlighted = result.paintedHighlightKp.toSet();

    final linePaint = Paint()
      ..color = _lineColor
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final highlightedLinePaint = Paint()
      ..color = _highlightColor
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    final jointPaint = Paint()..color = _jointColor;
    final highlightedJointPaint = Paint()..color = _highlightColor;

    Offset pointAt(int index) => Offset(
      result.points[index].dx * size.width,
      result.points[index].dy * size.height,
    );

    bool isVisible(int index) =>
        index >= 0 &&
        index < pointCount &&
        index < result.confidence.length &&
        result.confidence[index] >= minConfidence;

    for (final edge in _skeletonEdges) {
      final a = edge[0];
      final b = edge[1];
      if (!isVisible(a) || !isVisible(b)) continue;

      // Any edge touching a highlighted joint is drawn in the alert colour.
      final paint = highlighted.contains(a) || highlighted.contains(b)
          ? highlightedLinePaint
          : linePaint;
      canvas.drawLine(pointAt(a), pointAt(b), paint);
    }

    for (var i = 0; i < pointCount; i++) {
      if (!isVisible(i)) continue;

      final isHighlighted = highlighted.contains(i);
      canvas.drawCircle(
        pointAt(i),
        isHighlighted ? 7 : 5,
        isHighlighted ? highlightedJointPaint : jointPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant SkeletonPainter oldDelegate) =>
      !identical(oldDelegate.pose, pose) ||
      oldDelegate.minConfidence != minConfidence;
}
