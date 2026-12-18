import 'package:flutter_test/flutter_test.dart';
import 'package:time_tracker/models/time_entry.dart';
import 'package:time_tracker/services/sticky/activity_merge.dart';
import 'package:time_tracker/services/sticky/sticky_protocol.dart';

DateTime t(int h, [int m = 0]) => DateTime.utc(2026, 12, 18, h, m);

TimeEntry entry(int id, int activity, DateTime start, [DateTime? end]) =>
    TimeEntry(id: id, activityId: activity, start: start, end: end);

StickyEvent ev(int seq, DateTime? at, int activity) => StickyEvent(
  seq: seq,
  ts: at == null ? 0 : at.millisecondsSinceEpoch ~/ 1000,
  kind: EventKind.activity,
  flag: 0,
  key: activity,
);

void main() {
  // Phone timeline: activity 1 until 10:00, then activity 2 (open since 10:00).
  final entries = [entry(1, 1, t(8), t(10)), entry(2, 2, t(10))];
  const known = {1, 2, 3, 4};
  final now = t(18);

  ActivityMergePlan plan(
    List<StickyEvent> events, {
    List<TimeEntry>? timeline,
  }) => planActivityMerge(
    entries: timeline ?? entries,
    knownActivityIds: known,
    events: events,
    now: now,
  );

  test('applies events newer than the last phone change, in time order', () {
    final p = plan([ev(2, t(13), 4), ev(1, t(11), 3)]);
    expect(p.toApply.map((a) => (a.at, a.activityId)), [
      (t(11), 3),
      (t(13), 4),
    ]);
    expect(p.skipped, isEmpty);
  });

  test('an event exactly at the last phone change still applies', () {
    final p = plan([ev(1, t(10), 3)]);
    expect(p.toApply.single.activityId, 3);
  });

  test('skips an event older than the last phone change: the phone wins', () {
    final p = plan([ev(1, t(9, 30), 3)]);
    expect(p.toApply, isEmpty);
    expect(p.skipped.single.reason, SkipReason.olderThanPhoneChange);
  });

  test(
    'the last phone change is the end of the last closed entry when nothing is open',
    () {
      final closed = [entry(1, 1, t(8), t(10)), entry(2, 2, t(10), t(12))];
      final p = plan([ev(1, t(11), 3), ev(2, t(12, 30), 3)], timeline: closed);
      expect(p.skipped.single.event.seq, 1);
      expect(p.toApply.single.at, t(12, 30));
    },
  );

  test(
    'skips events with an untrusted clock, from the future, or for unknown activities',
    () {
      final p = plan([ev(1, null, 3), ev(2, t(19), 3), ev(3, t(11), 99)]);
      expect(p.toApply, isEmpty);
      expect(
        p.skipped.map((s) => s.reason),
        unorderedEquals([
          SkipReason.clockNotTrusted,
          SkipReason.inFuture,
          SkipReason.unknownActivity,
        ]),
      );
    },
  );

  test(
    'a switch to the activity that is already running is redundant, not applied',
    () {
      final p = plan([ev(1, t(11), 2), ev(2, t(12), 3), ev(3, t(13), 3)]);
      expect(p.toApply.map((a) => a.activityId), [3]);
      expect(p.redundant, 2);
    },
  );

  test('ties in time are ordered by sequence number', () {
    final p = plan([ev(2, t(11), 4), ev(1, t(11), 3)]);
    expect(p.toApply.map((a) => a.activityId), [3, 4]);
  });

  test('checkbox events are not part of the activity plan', () {
    final p = plan([
      const StickyEvent(
        seq: 1,
        ts: 1766000000,
        kind: EventKind.checkbox,
        flag: 1,
        key: 5,
      ),
    ]);
    expect(p.toApply, isEmpty);
    expect(p.skipped, isEmpty);
  });

  test('an empty timeline applies everything that is valid', () {
    final p = plan([ev(1, t(11), 3)], timeline: const []);
    expect(p.toApply.single.activityId, 3);
  });
}
