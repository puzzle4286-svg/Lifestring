import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:time_tracker/repositories/ui_state_store.dart';
import 'package:time_tracker/services/activities/activity_service.dart';
import 'package:time_tracker/services/sticky/goal_note.dart';
import 'package:time_tracker/services/sticky/sticky_protocol.dart';
import 'package:time_tracker/services/sticky/sticky_sync_service.dart';
import 'package:time_tracker/services/sticky/sticky_transport.dart';
import '../../support/test_goal_store.dart';

import '../../support/tracking_fixture.dart';

/// Plays the Sticky's side of a session.
class FakeSticky implements StickyConnector, StickyTransport {
  FakeSticky(this.events);

  final List<StickyEvent> events;
  final received = <StickyMessage>[];
  final _out = StreamController<StickyMessage>.broadcast();
  bool unreachable = false;
  bool? peekResult;
  var connects = 0;

  @override
  Future<bool?> peek() async => peekResult;

  @override
  Future<StickyTransport> connect({bool interactive = true}) async {
    connects++;
    if (unreachable) throw const StickyUnavailable('No Sticky found nearby.');
    return this;
  }

  @override
  Stream<StickyMessage> get messages => _out.stream;

  @override
  Future<void> send(StickyMessage message) async {
    received.add(message);
    if (message is Hello) {
      scheduleMicrotask(() {
        for (final e in events.where((e) => e.seq > message.lastAckedSeq)) {
          _out.add(e);
        }
        _out.add(
          EventsDone(
            lastSeq: events.isEmpty ? 0 : events.last.seq,
            count: events.length,
          ),
        );
      });
    }
  }

  @override
  Future<void> close() async {}
}

StickyEvent activityEvent(int seq, DateTime at, int activity) => StickyEvent(
  seq: seq,
  ts: at.millisecondsSinceEpoch ~/ 1000,
  kind: EventKind.activity,
  flag: 0,
  key: activity,
);

void main() {
  final monday9 = DateTime(2026, 11, 9, 9);
  late TrackingFixture f;
  late ActivityService activities;
  late UiStateStore ui;
  late TestGoalStore goals;

  setUp(() async {
    f = await TrackingFixture.create(monday9);
    await f.service.reconcile();
    activities = ActivityService(f.db, f.clock, f.service);
    await activities.load();
    ui = await UiStateStore.load(f.db);
    goals = TestGoalStore();
  });
  tearDown(() => f.close());

  StickySyncService serviceFor(FakeSticky sticky) => StickySyncService(
    db: f.db,
    clock: f.clock,
    tracking: f.service,
    activities: activities,
    uiState: ui,
    connector: sticky,
    goals: goals,
  );

  test(
    'applies activity switches, acknowledges them and pushes the grid and goals',
    () async {
      f.clock.set(DateTime(2026, 11, 9, 12));
      final sticky = FakeSticky([
        activityEvent(1, DateTime(2026, 11, 9, 10), f.gaming),
      ]);
      final service = serviceFor(sticky);

      await service.syncNow();

      expect(service.lastError, isNull);
      expect(f.service.current.activity.id, f.gaming);
      expect(
        f.service.current.entry.start.toUtc(),
        DateTime(2026, 11, 9, 10).toUtc(),
      );
      expect(service.lastAckedSeq, 1);

      final sent = sticky.received;
      expect(sent.first, isA<Hello>());
      expect(sent.whereType<Ack>().single.seq, 1);
      final begin = sent.whereType<StateBegin>().single;
      expect(begin.activeActivityId, f.gaming);
      expect(begin.itemCount, 3);
      expect(sent.whereType<StateActivity>().map((a) => a.name), [
        'Free Time',
        'Gaming',
        'Study',
      ]);
      expect(sent.last, isA<StateEnd>());
      expect(service.lastReport!.activitiesApplied, 1);
    },
  );

  test(
    'a tick from the Sticky is stored and shows up as done in the pushed state',
    () async {
      f.clock.set(DateTime(2026, 11, 9, 12));
      final today = await goals.today(f.clock.now());
      final target = today.goals.first;
      final sticky = FakeSticky([
        StickyEvent(
          seq: 1,
          ts: 1,
          kind: EventKind.checkbox,
          flag: 1,
          key: goalKey(today.sourceDate, target.text),
        ),
      ]);
      final service = serviceFor(sticky);

      await service.syncNow();

      final items = sticky.received.whereType<StateItem>().toList();
      expect(items.first.done, isTrue);
      expect(items.skip(1).every((i) => !i.done), isTrue);
      expect(service.lastReport!.ticksApplied, 1);
    },
  );

  test('events already acknowledged are not asked for again', () async {
    f.clock.set(DateTime(2026, 11, 9, 12));
    final sticky = FakeSticky([
      activityEvent(1, DateTime(2026, 11, 9, 10), f.gaming),
    ]);
    final service = serviceFor(sticky);
    await service.syncNow();
    sticky.received.clear();

    await service.syncNow();

    expect((sticky.received.first as Hello).lastAckedSeq, 1);
    expect(service.lastReport!.eventsReceived, 0);
  });

  test(
    'a switch older than your own phone switch is skipped but still acknowledged',
    () async {
      f.clock.set(DateTime(2026, 11, 9, 12));
      await f.service.switchAt(
        f.study,
        DateTime(2026, 11, 9, 11),
      ); // phone switch at 11:00
      final sticky = FakeSticky([
        activityEvent(1, DateTime(2026, 11, 9, 10), f.gaming),
      ]);
      final service = serviceFor(sticky);

      await service.syncNow();

      expect(f.service.current.activity.id, f.study);
      expect(service.lastReport!.activitiesSkipped, hasLength(1));
      expect(service.lastAckedSeq, 1);
    },
  );

  test(
    'an unreachable Sticky ends in an error message and changes nothing',
    () async {
      final sticky = FakeSticky([])..unreachable = true;
      final service = serviceFor(sticky);

      await service.syncNow();

      expect(service.lastError, 'No Sticky found nearby.');
      expect(service.phase, StickySyncPhase.idle);
      expect(service.lastAckedSeq, 0);
    },
  );

  group('background sync', () {
    test('does nothing when the Sticky is not in range', () async {
      final sticky = FakeSticky([]);
      await serviceFor(sticky).syncIfNeeded();
      expect(sticky.connects, 0);
    });

    test('syncs when the Sticky has changes waiting', () async {
      final sticky = FakeSticky([])..peekResult = true;
      await serviceFor(sticky).syncIfNeeded();
      expect(sticky.connects, 1);
    });

    test('an idle Sticky is synced once, then only every 15 minutes', () async {
      final sticky = FakeSticky([])..peekResult = false;
      final service = serviceFor(sticky);
      await service.syncIfNeeded();
      expect(sticky.connects, 1);
      f.clock.set(f.clock.now().add(const Duration(minutes: 5)));
      await service.syncIfNeeded();
      expect(sticky.connects, 1);
      f.clock.set(f.clock.now().add(const Duration(minutes: 11)));
      await service.syncIfNeeded();
      expect(sticky.connects, 2);
    });
  });
}
