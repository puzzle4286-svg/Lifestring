/// Decides which Sticky activity switches may be applied to the phone's timeline.
///
/// Sticky events say "from [ts] on, activity X". The phone timeline wins whenever it changed after that moment,
/// so a switch made on both devices never silently rewrites history. Pure: writing the result to the database is
/// the sync service's job.
library;

import '../../models/time_entry.dart';
import 'sticky_protocol.dart';

enum SkipReason {
  /// The Sticky's clock was not set, so the event has no usable time.
  clockNotTrusted,

  /// The event is later than the phone's clock (beyond a small tolerance).
  inFuture,

  /// The phone timeline changed after the event: the phone wins.
  olderThanPhoneChange,

  /// The activity does not exist (or was deleted) on the phone.
  unknownActivity,
}

class ActivityAssertion {
  const ActivityAssertion({
    required this.at,
    required this.activityId,
    required this.seq,
  });
  final DateTime at;
  final int activityId;
  final int seq;
}

class SkippedEvent {
  const SkippedEvent(this.event, this.reason);
  final StickyEvent event;
  final SkipReason reason;
}

class ActivityMergePlan {
  const ActivityMergePlan({
    required this.toApply,
    required this.skipped,
    required this.redundant,
  });

  /// Switches to apply, oldest first.
  final List<ActivityAssertion> toApply;
  final List<SkippedEvent> skipped;

  /// Events that asked for the activity that was already running.
  final int redundant;
}

/// Tolerance for a Sticky clock that runs slightly ahead of the phone's.
const futureTolerance = Duration(minutes: 1);

ActivityMergePlan planActivityMerge({
  required List<TimeEntry> entries,
  required Set<int> knownActivityIds,
  required List<StickyEvent> events,
  required DateTime now,
}) {
  // The phone's latest change: the end of the last closed entry or the start of the open one.
  DateTime? lastChange;
  TimeEntry? latest;
  for (final e in entries) {
    final moment = e.end ?? e.start;
    if (lastChange == null || moment.isAfter(lastChange)) lastChange = moment;
    if (latest == null || e.start.isAfter(latest.start)) latest = e;
  }
  int? current = latest?.activityId;

  final sorted = events.where((e) => e.kind == EventKind.activity).toList()
    ..sort(
      (a, b) => a.ts != b.ts ? a.ts.compareTo(b.ts) : a.seq.compareTo(b.seq),
    );

  final toApply = <ActivityAssertion>[];
  final skipped = <SkippedEvent>[];
  var redundant = 0;
  for (final event in sorted) {
    if (event.ts == 0) {
      skipped.add(SkippedEvent(event, SkipReason.clockNotTrusted));
      continue;
    }
    final at = DateTime.fromMillisecondsSinceEpoch(
      event.ts * 1000,
      isUtc: true,
    );
    if (at.isAfter(now.add(futureTolerance))) {
      skipped.add(SkippedEvent(event, SkipReason.inFuture));
    } else if (!knownActivityIds.contains(event.key)) {
      skipped.add(SkippedEvent(event, SkipReason.unknownActivity));
    } else if (lastChange != null && at.isBefore(lastChange)) {
      skipped.add(SkippedEvent(event, SkipReason.olderThanPhoneChange));
    } else if (event.key == current) {
      redundant++;
    } else {
      toApply.add(
        ActivityAssertion(at: at, activityId: event.key, seq: event.seq),
      );
      current = event.key;
    }
  }
  return ActivityMergePlan(
    toApply: toApply,
    skipped: skipped,
    redundant: redundant,
  );
}
