import 'package:flutter_data_science_app/models/session_stats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SessionStats', () {
    test('aggregates reps, scores, extremes and corrections', () {
      final stats = SessionStats(
        exercise: 'squat',
        view: 'side',
        startedAt: DateTime(2026, 1, 1, 10),
      );

      stats.recordRep(
        rep: 1,
        score: 70,
        romDeg: 90,
        quality: 'good',
        corrections: ['Go deeper'],
      );
      stats.recordRep(
        rep: 2,
        score: 90,
        romDeg: 100,
        quality: 'good',
        corrections: ['Go deeper', 'Keep chest up'],
      );
      // A re-sent rep number must not inflate the totals.
      stats.recordRep(rep: 2, score: 10, corrections: ['Ignored']);
      stats.recordRep(
        rep: 3,
        score: 60,
        romDeg: 80,
        quality: 'needs_work',
        corrections: ['Keep chest up'],
      );

      stats.finish(at: DateTime(2026, 1, 1, 10, 1, 30));

      expect(stats.totalReps, 3);
      expect(stats.averageScore, closeTo(73.33, 0.01));
      expect(stats.bestRep!.rep, 2);
      expect(stats.worstRep!.rep, 3);
      expect(stats.duration, const Duration(seconds: 90));

      final top = stats.topCorrections();
      expect(top, hasLength(2));
      expect(top[0].text, 'Go deeper');
      expect(top[0].count, 2);
      expect(top[1].text, 'Keep chest up');
      expect(top[1].count, 2);
    });

    test('falls back to range of motion when reps are not scored', () {
      final stats = SessionStats(exercise: 'push_up', view: 'front');

      stats.recordRep(rep: 1, romDeg: 80);
      stats.recordRep(rep: 2, romDeg: 110);

      expect(stats.averageScore, isNull);
      expect(stats.bestRep!.rep, 2);
      expect(stats.worstRep!.rep, 1);
    });

    test('an empty session has no summary values', () {
      final stats = SessionStats(exercise: 'auto', view: 'side');

      expect(stats.totalReps, 0);
      expect(stats.averageScore, isNull);
      expect(stats.bestRep, isNull);
      expect(stats.worstRep, isNull);
      expect(stats.topCorrections(), isEmpty);
    });

    test('ignores invalid rep numbers and blank corrections', () {
      final stats = SessionStats(exercise: 'abs', view: 'side');

      stats.recordRep(rep: 0, corrections: ['   ']);
      stats.recordRep(rep: -2, corrections: ['Real']);
      stats.recordRep(rep: 1, corrections: ['   ', 'Real']);

      expect(stats.totalReps, 1);
      expect(stats.topCorrections(), hasLength(1));
      expect(stats.topCorrections().first.text, 'Real');
      expect(stats.topCorrections().first.count, 1);
    });

    test('limits the correction list to three entries', () {
      final stats = SessionStats(exercise: 'squat', view: 'side');
      stats.recordRep(rep: 1, corrections: ['a', 'b', 'c', 'd']);

      expect(stats.topCorrections().map((entry) => entry.text), [
        'a',
        'b',
        'c',
      ]);
    });
  });
}
