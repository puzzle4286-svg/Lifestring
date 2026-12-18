import 'package:time_tracker/services/sticky/goal_note.dart';
import 'package:time_tracker/services/sticky/sticky_sync_service.dart';

/// Stand-in for the Obsidian vault until file access exists: a fixed list of goals whose ticks are kept in
/// memory (lost when the app restarts). The goals are clearly fake so nobody mistakes them for real notes.
class TestGoalStore implements GoalStore {
  final Map<String, bool> _done = {};

  static const _texts = [
    'Test goal: tick me on the Sticky',
    'Test goal: another one',
    'Test goal: a very long goal that does not fit on one line of the Sticky screen at all',
  ];

  @override
  Future<GoalSnapshot> today(DateTime now) async => GoalSnapshot(
    sourceDate: goalsSourceDate(now),
    goals: [
      for (var i = 0; i < _texts.length; i++)
        GoalLine(
          lineIndex: i,
          done: _done[_texts[i]] ?? false,
          text: _texts[i],
        ),
    ],
  );

  @override
  Future<bool> setDone({
    required String sourceDate,
    required String text,
    required bool done,
  }) async {
    _done[text] = done;
    return true;
  }
}
