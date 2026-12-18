/// Reading and editing the daily-note goal list that the Sticky shows.
///
/// Today's goals are not in today's note: it embeds `![[yesterday#^tmr]]`, the checkbox list tagged `^tmr`
/// under "Tomorrow's Goals" in the previous day's note. All functions here are pure string work.
library;

import 'dart:convert';

/// One checkbox line of the goal list.
class GoalLine {
  const GoalLine({
    required this.lineIndex,
    required this.done,
    required this.text,
  });

  /// Zero-based line number in the note.
  final int lineIndex;
  final bool done;

  /// Trimmed item text. Never empty: the template's blank placeholder is dropped.
  final String text;
}

final _checkbox = RegExp(r'^\s*[-*+]\s+\[([ xX])\]\s*(.*)$');

String _normalise(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');

/// Returns the index of the `^tmr` block-id line, or -1.
int _tagLine(List<String> lines) => lines.indexWhere((l) => l.trim() == '^tmr');

/// Checkbox lines of the list tagged `^tmr`, including empty ones, as (lineIndex, match).
List<(int, RegExpMatch)> _tagged(List<String> lines) {
  final tag = _tagLine(lines);
  if (tag < 0) return const [];
  final found = <(int, RegExpMatch)>[];
  var i = tag - 1;
  while (i >= 0 && lines[i].trim().isEmpty) {
    i--;
  }
  for (; i >= 0; i--) {
    final m = _checkbox.firstMatch(lines[i]);
    if (m == null) break;
    found.add((i, m));
  }
  return found.reversed.toList();
}

List<String> _split(String note) => note
    .split('\n')
    .map((l) => l.endsWith('\r') ? l.substring(0, l.length - 1) : l)
    .toList();

/// Goals of the list tagged `^tmr` in [note], in order. Items with no text are skipped.
List<GoalLine> parseGoalList(String note) {
  final goals = <GoalLine>[];
  for (final (index, m) in _tagged(_split(note))) {
    final text = _normalise(m.group(2)!);
    if (text.isEmpty) continue;
    goals.add(GoalLine(lineIndex: index, done: m.group(1) != ' ', text: text));
  }
  return goals;
}

/// Returns [note] with the goal whose text is [text] ticked or unticked, changing only the checkbox character.
/// Null when no goal has that text or more than one does. The note is returned unchanged if the state already matches.
String? setGoalDone(String note, String text, bool done) {
  final rawLines = note.split('\n');
  final matches = [
    for (final (index, m) in _tagged(_split(note)))
      if (_normalise(m.group(2)!) == _normalise(text)) (index, m),
  ];
  if (matches.length != 1) return null;
  final (index, m) = matches.single;
  if ((m.group(1) != ' ') == done) return note;
  final line = rawLines[index];
  final at = m.start;
  final box = line.indexOf('[', at);
  rawLines[index] = line.replaceRange(box + 1, box + 2, done ? 'x' : ' ');
  return rawLines.join('\n');
}

/// FNV-1a, 32 bit, over the UTF-8 bytes of [s].
int fnv1a32(String s) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(s)) {
    hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
  }
  return hash;
}

/// Stable id of a goal on the Sticky: its source note date plus whitespace-normalised text.
int goalKey(String sourceDate, String text) =>
    fnv1a32('$sourceDate\n${_normalise(text)}');

/// Date (`yyyy-MM-dd`) of the note holding today's goals: the previous local day of [now].
String goalsSourceDate(DateTime now) {
  final day = DateTime(now.year, now.month, now.day - 1);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${day.year}-${two(day.month)}-${two(day.day)}';
}
