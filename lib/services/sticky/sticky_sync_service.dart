// ignore_for_file: prefer_initializing_formals
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../models/activity.dart';
import '../../models/activity_icons.dart';
import '../../models/time_entry.dart';
import '../../repositories/time_entry_repository.dart';
import '../../repositories/ui_state_store.dart';
import '../../util/clock.dart';
import '../activities/activity_service.dart';
import '../tracking/tracking_service.dart';
import 'activity_merge.dart';
import 'goal_note.dart';
import 'icon_raster.dart';
import 'sticky_protocol.dart';
import 'sticky_transport.dart';
import 'vault_settings.dart';

/// The goals to show on the Sticky today.
class GoalSnapshot {
  const GoalSnapshot({required this.sourceDate, required this.goals});

  /// `yyyy-MM-dd` of the note the goals come from.
  final String sourceDate;
  final List<GoalLine> goals;
}

/// Where today's goals come from and where ticks go (the Obsidian vault; a test stand-in until it exists).
abstract class GoalStore {
  Future<GoalSnapshot> today(DateTime now);

  /// Applies a tick from the Sticky. Returns false if it could not be applied (it is then sent again next time).
  Future<bool> setDone({
    required String sourceDate,
    required String text,
    required bool done,
  });
}

/// Result of one sync, for the Settings screen.
class StickySyncReport {
  StickySyncReport({required this.at});

  final DateTime at;
  int eventsReceived = 0;

  /// Events the Sticky no longer had: its log is a ring of 4096 and overwrote them before they were synced.
  int eventsLost = 0;
  int activitiesApplied = 0;
  int activitiesRedundant = 0;
  final List<String> activitiesSkipped = [];
  int ticksApplied = 0;
  final List<String> ticksSkipped = [];
  int goalsSent = 0;

  String get summary {
    final parts = <String>[
      '$eventsReceived event${eventsReceived == 1 ? '' : 's'} from the Sticky',
      if (activitiesApplied > 0)
        '$activitiesApplied activity switch${activitiesApplied == 1 ? '' : 'es'} applied',
      if (ticksApplied > 0)
        '$ticksApplied tick${ticksApplied == 1 ? '' : 's'} applied',
      'sent $goalsSent goal${goalsSent == 1 ? '' : 's'}',
      if (eventsLost > 0)
        '$eventsLost older event${eventsLost == 1 ? '' : 's'} lost: the Sticky ran out of room',
    ];
    return parts.join(', ');
  }

  List<String> get skipped => [...activitiesSkipped, ...ticksSkipped];
}

enum StickySyncPhase { idle, connecting, syncing }

/// One sync session with the Sticky: pulls its event log into Lifestring and Obsidian, then pushes the
/// activity grid and today's goals back (STICKY_PROTOCOL.md).
class StickySyncService extends ChangeNotifier {
  StickySyncService({
    required Database db,
    required Clock clock,
    required TrackingService tracking,
    required ActivityService activities,
    required UiStateStore uiState,
    required StickyConnector connector,
    required GoalStore goals,
    this.vault,
    IconRasterizer? icons,
  }) : _db = db,
       _clock = clock,
       _tracking = tracking,
       _activities = activities,
       _uiState = uiState,
       _connector = connector,
       _goals = goals,
       _icons = icons ?? FlutterIconRasterizer();

  static const ackedKey = 'sticky.acked';
  static const _step = Duration(seconds: 10);

  final Database _db;
  final Clock _clock;
  final TrackingService _tracking;
  final ActivityService _activities;
  final UiStateStore _uiState;
  final StickyConnector _connector;
  final GoalStore _goals;
  final IconRasterizer _icons;

  /// Vault folder choice shown in Settings; null in tests that bring their own [GoalStore].
  final StickyVaultSettings? vault;

  StickySyncPhase _phase = StickySyncPhase.idle;
  StickySyncPhase get phase => _phase;

  StickySyncReport? _last;
  StickySyncReport? get lastReport => _last;

  String? _error;

  /// Why the last attempt failed, null after a success.
  String? get lastError => _error;

  int get lastAckedSeq => int.tryParse(_uiState.get(ackedKey) ?? '') ?? 0;

  void _setPhase(StickySyncPhase p) {
    _phase = p;
    notifyListeners();
  }

  /// When Lifestring is opened: one quiet try. The Sticky only listens for a minute after OK is pressed on it, so
  /// most of the time it is simply not there; that is not an error worth showing.
  Future<void> syncOnOpen() => syncNow(interactive: false);

  /// Runs one session. Never throws: failures end up in [lastError].
  Future<void> syncNow({bool interactive = true}) async {
    if (_phase != StickySyncPhase.idle) return;
    _error = null;
    _setPhase(StickySyncPhase.connecting);
    StickyTransport? link;
    try {
      link = await _connector.connect(interactive: interactive);
      _setPhase(StickySyncPhase.syncing);
      _last = await _session(link);
    } on StickyUnavailable catch (e) {
      if (interactive) _error = e.message; // a try on open stays silent
    } on TimeoutException {
      _error = 'The Sticky stopped answering.';
    } catch (e) {
      _error = 'Sync failed: $e';
    } finally {
      if (_error != null) debugPrint('Sticky sync: $_error');
      await link?.close();
      _setPhase(StickySyncPhase.idle);
    }
  }

  Future<StickySyncReport> _session(StickyTransport link) async {
    final now = _clock.now();
    final report = StickySyncReport(at: now);

    final inbox = StreamQueue2(link.messages);
    await link.send(
      Hello(
        utc: now.millisecondsSinceEpoch ~/ 1000,
        tzMinutes: now.toLocal().timeZoneOffset.inMinutes,
        lastAckedSeq: lastAckedSeq,
      ),
    );

    // 1. Collect the Sticky's events.
    final events = <StickyEvent>[];
    late final EventsDone done;
    while (true) {
      final m = await inbox.next(_step);
      if (m is StickyEvent) events.add(m);
      if (m is EventsDone) {
        done = m;
        break;
      }
    }
    events.sort((a, b) => a.seq.compareTo(b.seq));
    report.eventsReceived = events.length;
    // The Sticky's log is a ring: when full it overwrites the oldest events. Its numbers have no holes, so a
    // jump past what we acknowledged means the events in between are gone.
    if (events.isNotEmpty && events.first.seq > lastAckedSeq + 1) {
      report.eventsLost = events.first.seq - lastAckedSeq - 1;
    }

    // 2. Apply them. `handled` collects every seq that needs no resend.
    final handled = <int>{};
    final plan = planActivityMerge(
      entries: await _recentEntries(now),
      knownActivityIds: {for (final a in _activities.assignable) a.id},
      events: events,
      now: now,
    );
    for (final a in plan.toApply) {
      try {
        await _tracking.switchAt(a.activityId, a.at);
        report.activitiesApplied++;
      } on ArgumentError catch (e) {
        report.activitiesSkipped.add(
          'switch at ${_hm(a.at)} not applied: ${e.message}',
        );
      }
      handled.add(a.seq);
    }
    report.activitiesRedundant = plan.redundant;
    for (final s in plan.skipped) {
      report.activitiesSkipped.add(
        'switch at ${s.event.ts == 0 ? '?' : _hm(DateTime.fromMillisecondsSinceEpoch(s.event.ts * 1000))}: ${_why(s.reason)}',
      );
      handled.add(s.event.seq);
    }
    for (final e in events.where((e) => e.kind == EventKind.activity)) {
      handled.add(e.seq); // redundant ones too
    }

    final snapshot = await _goals.today(now);
    final byKey = {
      for (final g in snapshot.goals) goalKey(snapshot.sourceDate, g.text): g,
    };
    for (final e in events.where((e) => e.kind == EventKind.checkbox)) {
      final goal = byKey[e.key];
      if (goal == null) {
        report.ticksSkipped.add(
          'a tick for a goal that is no longer in the note',
        );
        handled.add(e.seq);
        continue;
      }
      final ok = await _goals.setDone(
        sourceDate: snapshot.sourceDate,
        text: goal.text,
        done: e.flag != 0,
      );
      if (ok) {
        report.ticksApplied++;
        handled.add(e.seq);
      } else {
        report.ticksSkipped.add(
          'tick on "${goal.text}" not applied, will retry',
        );
      }
    }

    // 3. Acknowledge the contiguous prefix of handled events.
    // If the Sticky's log was reset, its numbers restart below what we acknowledged before.
    var ack = events.isEmpty
        ? (done.lastSeq < lastAckedSeq ? done.lastSeq : lastAckedSeq)
        : events.first.seq - 1;
    for (final e in events) {
      if (!handled.contains(e.seq)) break;
      ack = e.seq;
    }
    await _uiState.set(ackedKey, '$ack');
    await link.send(Ack(seq: ack));

    // 4. Push the grid and today's goals (read again so ticks just applied show).
    await _pushState(link, now, await _goals.today(now), report);
    await inbox.close();
    return report;
  }

  Future<void> _pushState(
    StickyTransport link,
    DateTime now,
    GoalSnapshot snap,
    StickySyncReport report,
  ) async {
    final grid = [..._activities.live]
      ..sort((a, b) => a.position!.compareTo(b.position!));
    final slots = <int, Activity>{
      for (final a in grid)
        if (a.position! >= 1 && a.position! <= 8) a.position! - 1: a,
    };
    final parts = snap.sourceDate.split('-').map(int.parse).toList();
    await link.send(
      StateBegin(
        activeActivityId: _tracking.current.activity.id,
        activityCount: slots.length,
        year: parts[0],
        month: parts[1],
        day: parts[2],
        itemCount: snap.goals.length,
      ),
    );
    for (final e in slots.entries) {
      await link.send(
        StateActivity(index: e.key, id: e.value.id, name: e.value.name),
      );
      final icon = activityIcon(e.value.icon);
      final bits = icon == null ? null : await _icons.rasterize(icon);
      if (bits != null) {
        await link.send(
          StateIcon(
            index: e.key,
            width: stickyIconPx,
            height: stickyIconPx,
            bits: bits,
          ),
        );
      }
    }
    for (final g in snap.goals) {
      await link.send(
        StateItem(
          key: goalKey(snap.sourceDate, g.text),
          done: g.done,
          text: g.text,
        ),
      );
    }
    await link.send(const StateEnd());
    report.goalsSent = snap.goals.length;
  }

  Future<List<TimeEntry>> _recentEntries(DateTime now) async {
    final repo = TimeEntryRepository(_db);
    return repo.overlapping(
      now.subtract(const Duration(days: 30)),
      now.add(const Duration(days: 1)),
    );
  }

  static String _hm(DateTime t) {
    final l = t.toLocal();
    return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  static String _why(SkipReason r) => switch (r) {
    SkipReason.clockNotTrusted => "the Sticky's clock was not set",
    SkipReason.inFuture => 'its time is in the future',
    SkipReason.olderThanPhoneChange => 'you switched on the phone after that',
    SkipReason.unknownActivity => 'the activity no longer exists',
  };
}

/// Minimal async queue over a message stream (no extra package needed).
class StreamQueue2<T> {
  StreamQueue2(Stream<T> stream) {
    _sub = stream.listen(
      (v) {
        if (_waiter != null) {
          final w = _waiter!;
          _waiter = null;
          w.complete(v);
        } else {
          _buffer.add(v);
        }
      },
      onDone: () {
        _done = true;
        _waiter?.completeError(
          const StickyUnavailable('The Sticky disconnected.'),
        );
        _waiter = null;
      },
    );
  }

  late final StreamSubscription<T> _sub;
  final List<T> _buffer = [];
  Completer<T>? _waiter;
  bool _done = false;

  Future<T> next(Duration timeout) {
    if (_buffer.isNotEmpty) return Future.value(_buffer.removeAt(0));
    if (_done) {
      return Future.error(const StickyUnavailable('The Sticky disconnected.'));
    }
    _waiter = Completer<T>();
    return _waiter!.future.timeout(timeout);
  }

  Future<void> close() => _sub.cancel();
}
