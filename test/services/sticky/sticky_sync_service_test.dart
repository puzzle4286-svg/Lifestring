import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:time_tracker/repositories/ui_state_store.dart';
import 'package:time_tracker/services/activities/activity_service.dart';
import 'package:time_tracker/services/sticky/goal_note.dart';
import 'package:time_tracker/services/sticky/icon_raster.dart';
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
  var connects = 0;
  bool? lastInteractive;

  @override
  Future<StickyTransport> connect({bool interactive = true}) async {
    connects++;
    lastInteractive = interactive;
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

/// Stands in for Flutter's renderer: every icon becomes a bitmap whose first byte is its code point's low byte.
class FakeIcons implements IconRasterizer {
  final drawn = <IconData>[];

  @override
  Future<Uint8List?> rasterize(IconData icon) async {
    drawn.add(icon);
    return Uint8List((stickyIconPx + 7) ~/ 8 * stickyIconPx)
      ..[0] = icon.codePoint & 0xFF;
  }
}

void main() {
  final monday9 = DateTime(2026, 11, 9, 9);
  late TrackingFixture f;
  late ActivityService activities;
  late UiStateStore ui;
  late TestGoalStore goals;
  late FakeIcons icons;

  setUp(() async {
    f = await TrackingFixture.create(monday9);
    await f.service.reconcile();
    activities = ActivityService(f.db, f.clock, f.service);
    await activities.load();
    ui = await UiStateStore.load(f.db);
    goals = TestGoalStore();
    icons = FakeIcons();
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
    icons: icons,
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

  test(
    'events the Sticky overwrote before syncing are reported, the rest still apply',
    () async {
      f.clock.set(DateTime(2026, 11, 9, 12));
      // The ring wrapped: seq 1..9 are gone, the Sticky still has 10.
      final sticky = FakeSticky([
        activityEvent(10, DateTime(2026, 11, 9, 10), f.gaming),
      ]);
      final service = serviceFor(sticky);

      await service.syncNow();

      expect(service.lastError, isNull);
      expect(service.lastReport!.eventsLost, 9);
      expect(service.lastReport!.summary, contains('9 older events lost'));
      expect(f.service.current.activity.id, f.gaming);
      expect(service.lastAckedSeq, 10);
    },
  );

  test('a log without holes reports nothing lost', () async {
    f.clock.set(DateTime(2026, 11, 9, 12));
    final sticky = FakeSticky([
      activityEvent(1, DateTime(2026, 11, 9, 10), f.gaming),
    ]);
    final service = serviceFor(sticky);

    await service.syncNow();

    expect(service.lastReport!.eventsLost, 0);
    expect(service.lastReport!.summary, isNot(contains('lost')));
  });

  test('an activity with an icon sends its bitmap after its name', () async {
    f.clock.set(DateTime(2026, 11, 9, 12));
    await activities.update(f.gaming, name: 'Gaming', color: 1, icon: 'gaming');
    final sticky = FakeSticky([]);

    await serviceFor(sticky).syncNow();

    final sent = sticky.received;
    final icon = sent.whereType<StateIcon>().single;
    expect(icon.index, 1); // Gaming sits in grid slot 2
    expect(icon.width, stickyIconPx);
    expect(icon.height, stickyIconPx);
    expect(icon.bits.length, 5 * stickyIconPx);
    expect(icons.drawn, [Icons.sports_esports_outlined]);
    final at = sent.indexWhere((m) => m is StateActivity && m.index == 1);
    expect(sent[at + 1], isA<StateIcon>());
  });

  test('activities without an icon send no bitmap', () async {
    f.clock.set(DateTime(2026, 11, 9, 12));
    final sticky = FakeSticky([]);

    await serviceFor(sticky).syncNow();

    expect(sticky.received.whereType<StateIcon>(), isEmpty);
  });

  group('sync on open', () {
    test('tries once, without pairing', () async {
      final sticky = FakeSticky([]);
      await serviceFor(sticky).syncOnOpen();
      expect(sticky.connects, 1);
      expect(sticky.lastInteractive, isFalse);
    });

    test('a Sticky that is not listening is not an error', () async {
      final sticky = FakeSticky([])..unreachable = true;
      final service = serviceFor(sticky);
      await service.syncOnOpen();
      expect(service.lastError, isNull);
      expect(service.phase, StickySyncPhase.idle);
    });

    test('a requested sync still reports it', () async {
      final sticky = FakeSticky([])..unreachable = true;
      final service = serviceFor(sticky);
      await service.syncNow();
      expect(sticky.lastInteractive, isTrue);
      expect(service.lastError, isNotNull);
    });
  });
}
