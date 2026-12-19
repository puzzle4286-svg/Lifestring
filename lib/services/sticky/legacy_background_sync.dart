import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

/// Lifestring used to check for the Sticky twice a day in the background (WorkManager). It no longer does: the
/// Sticky's radio is only on for a minute after OK is pressed on it. Builds that ran the old version still have the
/// job registered, so cancel it. Drop this file and the `workmanager` dependency once no such build is left.
Future<void> cancelLegacyBackgroundSync() async {
  try {
    await Workmanager().cancelByUniqueName('sticky-sync');
  } catch (e) {
    debugPrint('Cancelling the old Sticky background job failed: $e');
  }
}
