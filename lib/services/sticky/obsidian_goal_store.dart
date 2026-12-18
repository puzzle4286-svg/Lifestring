import 'goal_note.dart';
import 'sticky_sync_service.dart';
import 'vault_files.dart';

/// Today's goals from, and ticks into, the Obsidian daily notes.
///
/// Today's goals are the `^tmr` list in the previous day's note (see goal_note.dart). With no vault chosen
/// there are no goals and ticks are not applied, so the Sticky keeps them and offers them again later.
class ObsidianGoalStore implements GoalStore {
  ObsidianGoalStore({required this.vault, this.notesFolder = 'Daily Notes'});

  /// The vault, or null while none is chosen.
  final VaultFiles? Function() vault;
  final String notesFolder;

  List<String> _path(String date) => [notesFolder, '$date.md'];

  @override
  Future<GoalSnapshot> today(DateTime now) async {
    final date = goalsSourceDate(now);
    final note = await vault()?.read(_path(date));
    return GoalSnapshot(
      sourceDate: date,
      goals: note == null ? const [] : parseGoalList(note),
    );
  }

  @override
  Future<bool> setDone({
    required String sourceDate,
    required String text,
    required bool done,
  }) async {
    final files = vault();
    if (files == null) return false;
    final note = await files.read(_path(sourceDate));
    if (note == null) return false;
    final updated = setGoalDone(note, text, done);
    if (updated == null) return false;
    if (updated == note) return true;
    // Obsidian or a sync app may have rewritten the note while we worked; only write over what we read.
    if (await files.read(_path(sourceDate)) != note) return false;
    return files.write(_path(sourceDate), updated);
  }
}
