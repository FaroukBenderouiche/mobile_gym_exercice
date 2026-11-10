/// One completed repetition recorded during a session.
class RepRecord {
  const RepRecord({
    required this.rep,
    this.score,
    this.romDeg,
    this.quality = '',
    this.corrections = const <String>[],
  });

  final int rep;
  final double? score;
  final double? romDeg;
  final String quality;
  final List<String> corrections;
}

/// A correction string and how many reps it appeared in.
class CorrectionCount {
  const CorrectionCount({required this.text, required this.count});

  final String text;
  final int count;
}

/// In-memory aggregation for one workout session.
///
/// Nothing is persisted or uploaded; the summary screen reads this object
/// after the session ends.
class SessionStats {
  SessionStats({
    required this.exercise,
    required this.view,
    DateTime? startedAt,
  }) : startedAt = startedAt ?? DateTime.now();

  final String exercise;
  final String view;
  final DateTime startedAt;

  DateTime? endedAt;

  final List<RepRecord> reps = <RepRecord>[];

  final Map<String, int> _corrections = <String, int>{};

  int get totalReps => reps.length;

  Duration get duration {
    final end = endedAt ?? DateTime.now();
    final value = end.difference(startedAt);
    return value.isNegative ? Duration.zero : value;
  }

  /// Average of the per-rep scores the server reported.
  double? get averageScore {
    final scores = reps
        .map((rep) => rep.score)
        .whereType<double>()
        .toList(growable: false);
    if (scores.isEmpty) return null;

    return scores.reduce((a, b) => a + b) / scores.length;
  }

  /// Rep with the highest score. Falls back to range of motion when the
  /// server did not score individual reps.
  RepRecord? get bestRep => _extremeRep(best: true);

  /// Rep with the lowest score (or smallest range of motion as fallback).
  RepRecord? get worstRep => _extremeRep(best: false);

  /// The most frequent corrections, highest count first.
  List<CorrectionCount> topCorrections([int limit = 3]) {
    final entries = _corrections.entries.toList(growable: false);
    // Dart's sort is not stable: keep the first-seen order as tie breaker.
    final firstSeen = <String, int>{};
    for (var i = 0; i < entries.length; i++) {
      firstSeen[entries[i].key] = i;
    }

    entries.sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      if (byCount != 0) return byCount;
      return (firstSeen[a.key] ?? 0).compareTo(firstSeen[b.key] ?? 0);
    });

    return entries
        .take(limit)
        .map((entry) => CorrectionCount(text: entry.key, count: entry.value))
        .toList(growable: false);
  }

  /// Records a completed rep. Repeated rep numbers are ignored so a
  /// re-sent `last_rep` payload cannot inflate the totals.
  void recordRep({
    required int rep,
    double? score,
    double? romDeg,
    String quality = '',
    List<String> corrections = const <String>[],
  }) {
    if (rep <= 0) return;
    if (reps.any((record) => record.rep == rep)) return;

    final cleaned = <String>[];
    for (final correction in corrections) {
      final text = correction.trim();
      if (text.isEmpty) continue;

      cleaned.add(text);
      _corrections[text] = (_corrections[text] ?? 0) + 1;
    }

    reps.add(
      RepRecord(
        rep: rep,
        score: score,
        romDeg: romDeg,
        quality: quality,
        corrections: List<String>.unmodifiable(cleaned),
      ),
    );
  }

  /// Marks the session as finished; [duration] stops growing.
  void finish({DateTime? at}) {
    endedAt ??= at ?? DateTime.now();
  }

  RepRecord? _extremeRep({required bool best}) {
    if (reps.isEmpty) return null;

    RepRecord? winner;
    for (final rep in reps) {
      if (winner == null || _isBetter(rep, winner, best: best)) winner = rep;
    }

    return winner;
  }

  bool _isBetter(RepRecord candidate, RepRecord current, {required bool best}) {
    final candidateScore = candidate.score;
    final currentScore = current.score;

    if (candidateScore != null && currentScore != null) {
      return best
          ? candidateScore > currentScore
          : candidateScore < currentScore;
    }

    // Mixed or missing scores: fall back to range of motion.
    final candidateRom = candidate.romDeg ?? double.negativeInfinity;
    final currentRom = current.romDeg ?? double.negativeInfinity;
    if (candidateRom == currentRom) return false;

    return best ? candidateRom > currentRom : candidateRom < currentRom;
  }
}
