import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:workmanager/workmanager.dart';

import '../../app/app_root.dart';
import '../../database/app_database.dart';
import '../../repositories/ui_state_store.dart';
import '../../util/clock.dart';

/// Automatic sync: when Lifestring is opened, and twice a day in the background (Android WorkManager,
/// no notification). Both only sync if the Sticky is in range; neither ever starts pairing.
class StickyBackground extends ChangeNotifier {
  StickyBackground(this._uiState);

  static const enabledKey = 'sticky.background';
  static const _taskName = 'sticky-sync';
  static const every = Duration(hours: 12);

  final UiStateStore _uiState;

  bool get enabled =>
      _uiState.get(enabledKey) != '0'; // on unless the user turned it off

  Future<void> setEnabled(bool on) async {
    await _uiState.set(enabledKey, on ? '1' : '0');
    notifyListeners();
    await schedule();
  }

  /// Makes the schedule match the setting; safe to call on every start.
  Future<void> schedule() async {
    final wm = Workmanager();
    await wm.initialize(stickyWorkDispatcher);
    if (enabled) {
      await wm.registerPeriodicTask(
        _taskName,
        _taskName,
        frequency: every,
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      );
    } else {
      await wm.cancelByUniqueName(_taskName);
    }
  }
}

/// Entry point of the WorkManager isolate.
@pragma('vm:entry-point')
void stickyWorkDispatcher() {
  Workmanager().executeTask((task, input) async {
    // Own connection, like the home-screen widget's isolate (sqflite would otherwise share the app's).
    final db = await openAppDatabase(
      databaseFactory,
      p.join(await getDatabasesPath(), databaseFileName),
      singleInstance: false,
    );
    try {
      final services = await AppServices.load(db, const SystemClock());
      await services.sticky?.syncIfNeeded(every: Duration.zero);
      return true;
    } catch (e) {
      debugPrint('Sticky background sync failed: $e');
      return false;
    } finally {
      await db.close();
    }
  });
}
