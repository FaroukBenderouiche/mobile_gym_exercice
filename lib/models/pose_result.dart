import 'dart:ui';

/// One pose as returned by the server.
///
/// The base wire format is a list of `[x, y, confidence]` triplets, where `x`
/// and `y` are normalised to `0..1` relative to the frame that was sent.
///
/// The coach server adds optional coaching fields on top of the keypoints:
/// `exercise`, `reps`, `phase`, `feedback`, `angles`, `view`,
/// `exercise_locked`, `form`, `last_rep`, `corrections`, `voice`,
/// `highlight_kp`, `rep_highlight_kp`, `live_alerts` and `live_ok`.
/// Parsing stays defensive so an older/basic server (keypoints only) keeps
/// working and a malformed field never throws on the camera callback.
class PoseResult {
  const PoseResult(
    this.points,
    this.confidence, {
    this.exercise = '',
    this.reps = 0,
    this.phase = '',
    this.feedback = '',
    this.angles = const <String, double>{},
    this.view = '',
    this.exerciseLocked = false,
    this.form,
    this.lastRep,
    this.corrections = const <String>[],
    this.voice = '',
    this.highlightKp,
    this.repHighlightKp,
    this.liveAlerts = const <LiveAlert>[],
    this.liveOk,
  });

  /// COCO keypoint count produced by YOLO11 pose models.
  static const int keypointCount = 17;

  static const PoseResult empty = PoseResult(<Offset>[], <double>[]);

  final List<Offset> points;
  final List<double> confidence;

  /// Exercise detected by the server, e.g. `squat` or `push_up`.
  final String exercise;

  /// Repetitions completed in this session.
  final int reps;

  /// `up`, `down`, `transition` or `unknown`.
  final String phase;

  /// Short coaching cue produced by the server.
  final String feedback;

  /// Joint angles in degrees, keyed like `knee_left` or `elbow_right`.
  final Map<String, double> angles;

  /// Camera view requested for the session: `side`, `front` or `diagonal`.
  final String view;

  /// True when the server stopped auto-detecting and locked the exercise.
  final bool exerciseLocked;

  /// Live form score. `null` until enough reps have been scored.
  final FormScore? form;

  /// Data for the most recently completed repetition.
  final LastRep? lastRep;

  /// Corrections to show after a completed rep (server sends up to a few).
  final List<String> corrections;

  /// Cue to speak once for the completed rep.
  final String voice;

  /// COCO indices the server wants highlighted right now (`highlight_kp`).
  ///
  /// `null` when the field is absent (old server / nothing to highlight);
  /// an empty list means "explicitly nothing highlighted".
  final List<int>? highlightKp;

  /// COCO indices associated with the last rep (`rep_highlight_kp`).
  ///
  /// Reserved for the per-rep display; live painting uses [highlightKp].
  final List<int>? repHighlightKp;

  /// Posture alerts to show while they stay active (`live_alerts`).
  final List<LiveAlert> liveAlerts;

  /// Overall posture state (`live_ok`). `null` when the server omits it.
  final bool? liveOk;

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
      view: _readString(json['view']),
      exerciseLocked: _readBool(json['exercise_locked']) ?? false,
      form: _readForm(json['form']),
      lastRep: _readLastRep(json['last_rep']),
      corrections: _readStringList(json['corrections']),
      voice: _readString(json['voice']),
      highlightKp: _readIntList(json['highlight_kp']),
      repHighlightKp: _readIntList(json['rep_highlight_kp']),
      liveAlerts: _readAlerts(json['live_alerts']),
      liveOk: _readBool(json['live_ok']),
    );
  }

  bool get isEmpty => points.isEmpty;

  bool get hasAllKeypoints => points.length == keypointCount;

  /// Whether the server reported any coaching data at all.
  bool get hasCoaching =>
      exercise.isNotEmpty ||
      reps > 0 ||
      feedback.isNotEmpty ||
      angles.isNotEmpty ||
      form != null ||
      lastRep != null ||
      corrections.isNotEmpty ||
      liveAlerts.isNotEmpty;

  /// `push_up` -> `Push Up`, `detecting` -> `Detecting…`.
  String get displayExercise => formatExerciseName(exercise);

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

  /// Indices to paint as alerts right now.
  List<int> get paintedHighlightKp => highlightKp ?? const <int>[];
}

/// Formats a server exercise key for display: `push_up` -> `Push Up`.
String formatExerciseName(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '—';
  if (trimmed == 'detecting') return 'Detecting…';
  if (trimmed == 'unknown') return 'Unknown';

  return trimmed
      .split(RegExp(r'[_\s]+'))
      .where((word) => word.isNotEmpty)
      .map((word) => word[0].toUpperCase() + word.substring(1))
      .join(' ');
}

/// Exercise score for the current set (`form`).
class FormScore {
  const FormScore({
    this.score,
    this.label = '',
    this.pGood,
    this.romScore,
    this.repsScored = 0,
  });

  /// 0..100 form score.
  final double? score;

  /// `good`, `needs_work` or `bad`.
  final String label;

  /// Probability the form is good (0..1).
  final double? pGood;

  /// Range-of-motion score (0..1).
  final double? romScore;

  /// How many reps are included in the score.
  final int repsScored;

  bool get hasScore => score != null;
}

/// Data for the last completed repetition (`last_rep`).
class LastRep {
  const LastRep({this.rep = 0, this.romDeg, this.seconds, this.quality = ''});

  /// Rep number assigned by the server.
  final int rep;

  /// Range of motion measured for this rep, in degrees.
  final double? romDeg;

  /// Duration of the rep, in seconds.
  final double? seconds;

  /// `good`, `needs_work` or `bad`.
  final String quality;
}

/// One active posture alert (`live_alerts`).
class LiveAlert {
  const LiveAlert({required this.id, required this.text});

  /// Stable identifier used for speech de-duplication.
  final String id;

  /// Message shown in the banner.
  final String text;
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

double? _readDouble(Object? value) {
  if (value is num && value.isFinite) return value.toDouble();

  return null;
}

bool? _readBool(Object? value) {
  if (value is bool) return value;

  return null;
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

List<String> _readStringList(Object? value) {
  if (value is! List) return const <String>[];

  return value.whereType<String>().toList(growable: false);
}

/// Returns `null` when the field is absent or not a list.
List<int>? _readIntList(Object? value) {
  if (value is! List) return null;

  return value
      .whereType<num>()
      .where((index) => index.isFinite)
      .map((index) => index.toInt())
      .toList(growable: false);
}

FormScore? _readForm(Object? value) {
  if (value is! Map) return null;

  final rawScore = _readDouble(value['score']);
  final label = _readString(value['label']);
  final pGood = _readDouble(value['p_good']);
  final romScore = _readDouble(value['rom_score']);
  final repsScored = _readInt(value['reps_scored']);

  if (rawScore == null &&
      label.isEmpty &&
      pGood == null &&
      romScore == null &&
      repsScored == 0) {
    return null;
  }

  return FormScore(
    score: rawScore?.clamp(0, 100).toDouble(),
    label: label,
    pGood: pGood,
    romScore: romScore,
    repsScored: repsScored,
  );
}

LastRep? _readLastRep(Object? value) {
  if (value is! Map) return null;

  final rep = _readInt(value['rep']);
  final romDeg = _readDouble(value['rom_deg']);
  final seconds = _readDouble(value['seconds']);
  final quality = _readString(value['quality']);

  if (rep == 0 && romDeg == null && seconds == null && quality.isEmpty) {
    return null;
  }

  return LastRep(rep: rep, romDeg: romDeg, seconds: seconds, quality: quality);
}

List<LiveAlert> _readAlerts(Object? value) {
  if (value is! List) return const <LiveAlert>[];

  final alerts = <LiveAlert>[];
  for (final entry in value) {
    if (entry is! Map) continue;

    final text = _readString(entry['text']);
    if (text.isEmpty) continue;

    final rawId = entry['id'];
    final id = rawId is String && rawId.isNotEmpty ? rawId : text.toLowerCase();

    alerts.add(LiveAlert(id: id, text: text));
  }

  return alerts;
}
