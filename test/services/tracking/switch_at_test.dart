import 'package:flutter_test/flutter_test.dart';
import 'package:time_tracker/models/time_entry.dart';

import '../../support/matchers.dart';
import '../../support/tracking_fixture.dart';

void main() {
  // Monday 2026-11-09, 09:00 local: Free Time starts running.
  final monday9 = DateTime(2026, 11, 9, 9);
  late TrackingFixture f;

  setUp(() async {
    f = await TrackingFixture.create(monday9);
    await f.service.reconcile();
  });
  tearDown(() => f.close());

  Future<List<TimeEntry>> consistent() async {
    final entries = await f.entries();
    expect(entries.where((e) => e.isOpen), hasLength(1));
    for (var i = 1; i < entries.length; i++) {
      expect(entries[i].start, entries[i - 1].end, reason: 'contiguous at $i');
    }
    return entries;
  }

  test(
    'switches at a moment in the past, keeping the timeline contiguous',
    () async {
      f.clock.advance(const Duration(hours: 1)); // now 10:00
      await f.service.switchAt(
        f.gaming,
        monday9.add(const Duration(minutes: 30)),
      );
      final entries = await consistent();
      expect(entries.map((e) => e.activityId), [f.freeTime, f.gaming]);
      expect(entries[0].end, isMoment(DateTime(2026, 11, 9, 9, 30)));
      expect(entries[1].start, isMoment(DateTime(2026, 11, 9, 9, 30)));
      expect(f.service.current.activity.id, f.gaming);
    },
  );

  test('the already running activity is left alone', () async {
    f.clock.advance(const Duration(hours: 1));
    await f.service.switchAt(f.freeTime, DateTime(2026, 11, 9, 9, 30));
    expect(await consistent(), hasLength(1));
  });

  test(
    'a switch exactly at the open entry start replaces it without an empty entry',
    () async {
      f.clock.advance(const Duration(hours: 1));
      await f.service.switchAt(f.gaming, monday9);
      final entries = await consistent();
      expect(entries.map((e) => e.activityId), [f.gaming]);
      expect(entries.single.start, isMoment(monday9));
    },
  );

  test('refuses a time before the open entry started', () async {
    f.clock.advance(const Duration(hours: 1));
    expect(
      () => f.service.switchAt(
        f.gaming,
        monday9.subtract(const Duration(minutes: 1)),
      ),
      throwsArgumentError,
    );
  });

  test(
    'splits at midnight when the switch is on a later day than the open entry',
    () async {
      f.clock.set(DateTime(2026, 11, 10, 8)); // Tuesday 08:00, never reconciled
      await f.service.switchAt(f.gaming, DateTime(2026, 11, 10, 7));
      final entries = await consistent();
      expect(entries.map((e) => e.activityId), [
        f.freeTime,
        f.freeTime,
        f.gaming,
      ]);
      expect(entries[1].start, isMoment(DateTime(2026, 11, 10)));
      expect(entries[2].start, isMoment(DateTime(2026, 11, 10, 7)));
    },
  );

  test(
    'the new open entry is split at midnights passed since the switch',
    () async {
      f.clock.set(DateTime(2026, 11, 10, 8));
      await f.service.switchAt(f.gaming, DateTime(2026, 11, 9, 23));
      final entries = await consistent();
      expect(entries.map((e) => e.activityId), [
        f.freeTime,
        f.gaming,
        f.gaming,
      ]);
      expect(entries[2].start, isMoment(DateTime(2026, 11, 10)));
    },
  );
}
