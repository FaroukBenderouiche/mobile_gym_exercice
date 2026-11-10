import 'package:flutter_data_science_app/models/correction_window.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CorrectionWindow', () {
    final t0 = DateTime(2026, 1, 1, 10);

    test('shows up to two lines for four seconds, then hides them', () {
      final window = CorrectionWindow();

      window.show(['Go deeper', 'Keep chest up', 'Third line'], t0);

      expect(window.lines, ['Go deeper', 'Keep chest up']);
      expect(window.linesAt(t0), ['Go deeper', 'Keep chest up']);
      expect(window.linesAt(t0.add(const Duration(milliseconds: 3900))), [
        'Go deeper',
        'Keep chest up',
      ]);
      expect(window.isVisibleAt(t0.add(const Duration(seconds: 4))), isFalse);
      expect(window.linesAt(t0.add(const Duration(seconds: 4))), isEmpty);
    });

    test('a new rep restarts the four-second window', () {
      final window = CorrectionWindow();

      window.show(['First'], t0);
      final t1 = t0.add(const Duration(seconds: 3));
      window.show(['Second'], t1);

      expect(window.linesAt(t1), ['Second']);
      expect(window.linesAt(t1.add(const Duration(milliseconds: 3999))), [
        'Second',
      ]);
      expect(window.linesAt(t1.add(const Duration(seconds: 4))), isEmpty);
    });

    test('empty corrections clear the window immediately', () {
      final window = CorrectionWindow();

      window.show(['Go deeper'], t0);
      window.show(['   '], t0.add(const Duration(seconds: 1)));

      expect(window.lines, isEmpty);
      expect(window.linesAt(t0.add(const Duration(seconds: 1))), isEmpty);
    });

    test('trims entries and drops blank lines', () {
      final window = CorrectionWindow();

      window.show(['  Go deeper  ', '', '   '], t0);

      expect(window.lines, ['Go deeper']);
    });
  });
}
