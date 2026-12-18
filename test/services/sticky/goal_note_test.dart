import 'package:flutter_test/flutter_test.dart';
import 'package:time_tracker/services/sticky/goal_note.dart';

// Shaped like the real daily notes: today's goals are the list tagged ^tmr in the previous day's note.
const _note = '''---
learn: true
cssclasses:
  - clean-daily-embed
---
## Today's Goals
![[2026-12-16#^tmr]]

---
## Tomorrow's Goals
- [x] Create excel sheet.
- [ ] Create proper readme and screenshots of Pomodice.

^tmr

---
[[2026-12-16|Previous day]]
[[2026-12-18|Next day]]''';

void main() {
  group('parseGoalList', () {
    test('reads the list tagged ^tmr with its done state', () {
      final goals = parseGoalList(_note);
      expect(goals.map((g) => g.text), [
        'Create excel sheet.',
        'Create proper readme and screenshots of Pomodice.',
      ]);
      expect(goals.map((g) => g.done), [true, false]);
    });

    test('skips the empty placeholder item of the template', () {
      const note = "## Tomorrow's Goals\n- [ ] \n\n^tmr\n";
      expect(parseGoalList(note), isEmpty);
    });

    test('keeps real items and drops whitespace-only ones', () {
      const note = '- [ ] \n- [ ] Walk\n-   [X]   Read  \n\n^tmr\n';
      final goals = parseGoalList(note);
      expect(goals.map((g) => g.text), ['Walk', 'Read']);
      expect(goals.map((g) => g.done), [false, true]);
    });

    test('a note without ^tmr has no goals', () {
      expect(parseGoalList('- [ ] Not tagged\n'), isEmpty);
    });

    test('ignores checkbox lists that are not the tagged one', () {
      const note = '- [ ] Other list\n\n## Later\n- [ ] Mine\n\n^tmr\n';
      expect(parseGoalList(note).map((g) => g.text), ['Mine']);
    });

    test('tolerates CRLF line endings', () {
      final goals = parseGoalList('- [ ] A\r\n- [x] B\r\n\r\n^tmr\r\n');
      expect(goals.map((g) => g.text), ['A', 'B']);
    });
  });

  group('setGoalDone', () {
    test('flips only the checkbox character of the matching goal', () {
      final out = setGoalDone(
        _note,
        'Create proper readme and screenshots of Pomodice.',
        true,
      );
      expect(
        out,
        _note.replaceFirst('- [ ] Create proper', '- [x] Create proper'),
      );
    });

    test('unticks a done goal', () {
      final out = setGoalDone(_note, 'Create excel sheet.', false);
      expect(
        out,
        _note.replaceFirst('- [x] Create excel', '- [ ] Create excel'),
      );
    });

    test('returns the note unchanged when the state already matches', () {
      expect(setGoalDone(_note, 'Create excel sheet.', true), _note);
    });

    test('returns null when the goal text is not found', () {
      expect(setGoalDone(_note, 'Something else', true), isNull);
    });

    test('returns null when the text is ambiguous', () {
      const note = '- [ ] Same\n- [ ] Same\n\n^tmr\n';
      expect(setGoalDone(note, 'Same', true), isNull);
    });

    test('keeps CRLF line endings', () {
      final out = setGoalDone('- [ ] A\r\n\r\n^tmr\r\n', 'A', true);
      expect(out, '- [x] A\r\n\r\n^tmr\r\n');
    });
  });

  group('keys and dates', () {
    test('fnv1a32 matches the reference vectors', () {
      expect(fnv1a32(''), 0x811c9dc5);
      expect(fnv1a32('a'), 0xe40c292c);
      expect(fnv1a32('foobar'), 0xbf9cf968);
    });

    test('goalKey normalises whitespace and depends on the source date', () {
      expect(
        goalKey('2026-12-17', 'Send   receipt '),
        goalKey('2026-12-17', 'Send receipt'),
      );
      expect(
        goalKey('2026-12-17', 'Send receipt'),
        isNot(goalKey('2026-12-18', 'Send receipt')),
      );
    });

    test('goalsSourceDate is the previous local day', () {
      expect(goalsSourceDate(DateTime(2026, 12, 18, 0, 5)), '2026-12-17');
      expect(goalsSourceDate(DateTime(2027, 1, 1, 23, 59)), '2026-12-31');
    });
  });
}
