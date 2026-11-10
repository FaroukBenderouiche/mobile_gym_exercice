/// Holds the correction lines shown after a completed rep and expires them
/// after [hold] so the HUD can fade them out.
///
/// Pure logic with an injectable clock, so the 4 s behaviour is unit tested
/// without widget timers.
class CorrectionWindow {
  CorrectionWindow({this.hold = const Duration(seconds: 4)});

  /// How long the lines stay visible after a rep.
  final Duration hold;

  /// Maximum number of lines to keep.
  static const int maxLines = 2;

  List<String> _lines = const <String>[];
  DateTime? _shownAt;

  List<String> get lines => _lines;

  /// Starts a new window with [corrections] (trimmed, capped at [maxLines]).
  ///
  /// An empty list clears the window immediately.
  void show(List<String> corrections, DateTime now) {
    final cleaned = corrections
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(maxLines)
        .toList(growable: false);

    if (cleaned.isEmpty) {
      clear();
      return;
    }

    _lines = cleaned;
    _shownAt = now;
  }

  void clear() {
    _lines = const <String>[];
    _shownAt = null;
  }

  /// Whether the lines should still be drawn at [now].
  bool isVisibleAt(DateTime now) {
    final shownAt = _shownAt;
    if (shownAt == null || _lines.isEmpty) return false;

    return now.difference(shownAt) < hold;
  }

  /// Lines to draw at [now] (empty once the window expired).
  List<String> linesAt(DateTime now) => isVisibleAt(now) ? _lines : const [];
}
