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
  });
}
