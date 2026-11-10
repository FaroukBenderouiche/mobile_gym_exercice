import 'package:flutter_data_science_app/models/pose_result.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PoseResult.fromJson', () {
    test('reads x, y and confidence', () {
      final pose = PoseResult.fromJson({
        'keypoints': [
          [0.1, 0.2, 0.9],
          [0.3, 0.4, 0.5],
        ],
      });

      expect(pose.points, [const Offset(0.1, 0.2), const Offset(0.3, 0.4)]);
      expect(pose.confidence, [0.9, 0.5]);
      expect(pose.isEmpty, isFalse);
    });

    test('skips malformed entries instead of throwing', () {
      final pose = PoseResult.fromJson({
        'keypoints': [
          null,
          <Object?>[],
          [0.1, 0.2],
          ['a', 0.2, 0.5],
          [0.1, double.nan, 0.5],
          [0.5, 0.6, 0.7],
        ],
      });

      expect(pose.points, [const Offset(0.5, 0.6)]);
      expect(pose.confidence, [0.7]);
    });

    test('returns empty when keypoints are missing or malformed', () {
      expect(PoseResult.fromJson({}).isEmpty, isTrue);
      expect(PoseResult.fromJson({'keypoints': 'nope'}).isEmpty, isTrue);
      expect(PoseResult.fromJson({'keypoints': <Object?>[]}).isEmpty, isTrue);
    });

    test('reads the coaching fields added by the coach server', () {
      final pose = PoseResult.fromJson({
        'keypoints': [
          [0.5, 0.2, 0.9],
        ],
        'exercise': 'push_up',
        'reps': 4,
        'phase': 'down',
        'feedback': 'Go deeper',
        'angles': {'elbow_left': 84.2, 'elbow_right': 86.0, 'knee_left': 171},
      });

      expect(pose.exercise, 'push_up');
      expect(pose.displayExercise, 'Push Up');
      expect(pose.reps, 4);
      expect(pose.phase, 'down');
      expect(pose.feedback, 'Go deeper');
      expect(pose.angles['elbow_left'], 84.2);
      expect(pose.angleFor('elbow'), closeTo(85.1, 0.001));
      expect(pose.angleFor('knee'), 171.0);
      expect(pose.angleFor('hip'), isNull);
      expect(pose.primaryJoint, 'elbow');
      expect(pose.hasCoaching, isTrue);
    });

    test('falls back to defaults for a keypoints-only payload', () {
      final pose = PoseResult.fromJson({
        'keypoints': [
          [0.5, 0.2, 0.9],
        ],
      });

      expect(pose.exercise, isEmpty);
      expect(pose.reps, 0);
      expect(pose.phase, isEmpty);
      expect(pose.feedback, isEmpty);
      expect(pose.angles, isEmpty);
      expect(pose.hasCoaching, isFalse);
      expect(pose.displayExercise, '—');
      expect(pose.primaryJoint, isNull);
    });

    test('ignores malformed coaching fields', () {
      final pose = PoseResult.fromJson({
        'keypoints': <Object?>[],
        'exercise': 42,
        'reps': 'five',
        'phase': null,
        'feedback': <Object?>[],
        'angles': {
          'knee_left': 'nope',
          'knee_right': double.nan,
          'hip_left': 90,
        },
      });

      expect(pose.exercise, isEmpty);
      expect(pose.reps, 0);
      expect(pose.phase, isEmpty);
      expect(pose.feedback, isEmpty);
      expect(pose.angles, {'hip_left': 90.0});
      expect(pose.angleFor('knee'), isNull);
    });

    test('reads the optional coaching extension fields', () {
      final pose = PoseResult.fromJson({
        'keypoints': [
          [0.1, 0.2, 0.9],
        ],
        'view': 'side',
        'exercise_locked': true,
        'form': {
          'score': 78.4,
          'label': 'good',
          'p_good': 0.81,
          'rom_score': 0.92,
          'reps_scored': 3,
        },
        'last_rep': {
          'rep': 4,
          'rom_deg': 96.2,
          'seconds': 2.1,
          'quality': 'good',
        },
        'corrections': ['Go deeper', 'Keep chest up'],
        'voice': 'Go through full range',
        'highlight_kp': [7, 9],
        'rep_highlight_kp': [5, 7],
        'live_alerts': [
          {'id': 'back_rounded', 'text': 'Keep your back straight'},
          {'text': 'Head up'},
        ],
        'live_ok': false,
      });

      expect(pose.view, 'side');
      expect(pose.exerciseLocked, isTrue);
      expect(pose.form, isNotNull);
      expect(pose.form!.score, 78.4);
      expect(pose.form!.label, 'good');
      expect(pose.form!.pGood, 0.81);
      expect(pose.form!.romScore, 0.92);
      expect(pose.form!.repsScored, 3);
      expect(pose.lastRep!.rep, 4);
      expect(pose.lastRep!.romDeg, 96.2);
      expect(pose.lastRep!.seconds, 2.1);
      expect(pose.lastRep!.quality, 'good');
      expect(pose.corrections, ['Go deeper', 'Keep chest up']);
      expect(pose.voice, 'Go through full range');
      expect(pose.highlightKp, [7, 9]);
      expect(pose.paintedHighlightKp, [7, 9]);
      expect(pose.repHighlightKp, [5, 7]);
      expect(pose.liveAlerts, hasLength(2));
      expect(pose.liveAlerts.first.id, 'back_rounded');
      expect(pose.liveAlerts.first.text, 'Keep your back straight');
      // Missing ids fall back to the lower-cased text.
      expect(pose.liveAlerts.last.id, 'head up');
      expect(pose.liveOk, isFalse);
    });

    test('defaults the extension fields for an old server', () {
      final pose = PoseResult.fromJson({
        'keypoints': [
          [0.5, 0.2, 0.9],
        ],
      });

      expect(pose.view, isEmpty);
      expect(pose.exerciseLocked, isFalse);
      expect(pose.form, isNull);
      expect(pose.lastRep, isNull);
      expect(pose.corrections, isEmpty);
      expect(pose.voice, isEmpty);
      expect(pose.highlightKp, isNull);
      expect(pose.paintedHighlightKp, isEmpty);
      expect(pose.repHighlightKp, isNull);
      expect(pose.liveAlerts, isEmpty);
      expect(pose.liveOk, isNull);
    });

    test('ignores malformed extension fields', () {
      final pose = PoseResult.fromJson({
        'keypoints': <Object?>[],
        'view': 7,
        'exercise_locked': 'yes',
        'form': 'bad',
        'last_rep': ['nope'],
        'corrections': 'nope',
        'voice': 42,
        'highlight_kp': {'a': 1},
        'rep_highlight_kp': 'nope',
        'live_alerts': [
          'nope',
          4,
          {'id': 1, 'text': ''},
        ],
        'live_ok': 'true',
      });

      expect(pose.view, isEmpty);
      expect(pose.exerciseLocked, isFalse);
      expect(pose.form, isNull);
      expect(pose.lastRep, isNull);
      expect(pose.corrections, isEmpty);
      expect(pose.voice, isEmpty);
      expect(pose.highlightKp, isNull);
      expect(pose.repHighlightKp, isNull);
      expect(pose.liveAlerts, isEmpty);
      expect(pose.liveOk, isNull);
    });

    test('skips malformed values inside form and last_rep', () {
      final pose = PoseResult.fromJson({
        'keypoints': <Object?>[],
        'form': {
          'score': 'high',
          'label': 3,
          'p_good': double.nan,
          'rom_score': <Object?>[],
          'reps_scored': 'two',
        },
        'last_rep': {
          'rep': 'four',
          'rom_deg': 'far',
          'seconds': null,
          'quality': <Object?>[],
        },
        'highlight_kp': ['a', double.nan, 7],
      });

      expect(pose.form, isNull);
      expect(pose.lastRep, isNull);
      expect(pose.highlightKp, [7]);
    });

    test('clamps the form score to 0..100', () {
      expect(
        PoseResult.fromJson({
          'form': {'score': 150},
        }).form!.score,
        100,
      );
      expect(
        PoseResult.fromJson({
          'form': {'score': -12},
        }).form!.score,
        0,
      );
    });
  });
}
