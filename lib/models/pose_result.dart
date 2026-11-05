import 'dart:ui';

/// One pose as returned by the server.
///
/// The base wire format is a list of `[x, y, confidence]` triplets, where `x`
/// and `y` are normalised to `0..1` relative to the frame that was sent.
///
/// The coach server adds optional coaching fields on top of the keypoints:
/// `exercise`, `reps`, `phase`, `feedback` and `angles`. Parsing stays
/// defensive so an older/basic server (keypoints only) keeps working.
class PoseResult {
  const PoseResult(
    this.points,
    this.confidence, {
    this.exercise = '',
    this.reps = 0,
    this.phase = '',
    this.feedback = '',
    this.angles = const <String, double>{},
  });

  /// COCO keypoint count produced by YOLO11 pose models.
  static const int keypointCount = 17;

  static const PoseResult empty = PoseResult(<Offset>[], <double>[]);

  final List<Offset> points;
  final List<double> confidence;

  /// Exercise detected by the server, e.g. `squat` or `push_up`.
  /// Empty while no result has been received yet.
  final String exercise;

  /// Repetitions completed in this session.
  final int reps;

  /// `up`, `down`, `transition` or `unknown`.
  final String phase;

  /// Short coaching cue produced by the server.
  final String feedback;

  /// Joint angles in degrees, keyed like `knee_left` or `elbow_right`.
  final Map<String, double> angles;

  /// Parses the server payload defensively: malformed entries are skipped
  /// instead of throwing on the camera frame callback.
  factory PoseResult.fromJson(Map<String, dynamic> json) {
    final points = <Offset>[];
    final confidence = <double>[];

    final raw = json['keypoints'];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! List || entry.length < 3) continue;

        final x = entry[0];
        final y = entry[1];
        final score = entry[2];
        if (x is! num || y is! num || score is! num) continue;
        if (!x.isFinite || !y.isFinite || !score.isFinite) continue;

        points.add(Offset(x.toDouble(), y.toDouble()));
        confidence.add(score.toDouble());
      }
    }

    return PoseResult(
      points,
      confidence,
      exercise: _readString(json['exercise']),
      reps: _readInt(json['reps']),
      phase: _readString(json['phase']),
      feedback: _readString(json['feedback']),
      angles: _readAngles(json['angles']),
    );
  }

  bool get isEmpty => points.isEmpty;

  bool get hasAllKeypoints => points.length == keypointCount;

  /// Whether the server reported any coaching data at all.
  bool get hasCoaching =>
      exercise.isNotEmpty ||
      reps > 0 ||
      feedback.isNotEmpty ||
      angles.isNotEmpty;

  /// `push_up` -> `Push Up`, `detecting` -> `Detecting…`.
  String get displayExercise {
    final value = exercise.trim();
    if (value.isEmpty) return '—';
    if (value == 'detecting') return 'Detecting…';
    if (value == 'unknown') return 'Unknown';

    return value
        .split(RegExp(r'[_\s]+'))
        .where((word) => word.isNotEmpty)
        .map((word) => word[0].toUpperCase() + word.substring(1))
        .join(' ');
  }

  /// Average of the available `<joint>_left` / `<joint>_right` angles.
  ///
  /// Returns `null` when neither side is present.
  double? angleFor(String joint) {
    final left = angles['${joint}_left'];
    final right = angles['${joint}_right'];
    if (left != null && right != null) return (left + right) / 2;
    return left ?? right;
  }

  /// Joint the server uses to track the current exercise, if known.
  String? get primaryJoint {
    return switch (exercise) {
      'squat' => 'knee',
      'push_up' || 'bicep_curl' || 'tricep' => 'elbow',
      'shoulder' => 'shoulder',
      'abs' || 'back' => 'hip',
      _ => null,
    };
  }
}

String _readString(Object? value) {
  if (value is String) return value;

  return '';
}

int _readInt(Object? value) {
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();

  return 0;
}

Map<String, double> _readAngles(Object? value) {
  if (value is! Map) return const <String, double>{};

  final angles = <String, double>{};
  value.forEach((key, raw) {
    if (key is! String || raw is! num || !raw.isFinite) return;

    angles[key] = raw.toDouble();
  });

  return angles;
}
