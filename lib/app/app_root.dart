import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../database/seed.dart';
import '../repositories/settings_repository.dart';
import '../repositories/ui_state_store.dart';
import '../services/activities/activity_service.dart';
import '../services/app_icon/app_icon_service.dart';
import '../services/export/backup_files.dart';
import '../services/export/backup_service.dart';
import '../services/goals/goal_service.dart';
import '../services/history/entry_edit_service.dart';
import '../services/history/history_service.dart';
import '../services/sticky/background_sync.dart';
import '../services/sticky/ble_sticky_connector.dart';
import '../services/sticky/obsidian_goal_store.dart';
import '../services/sticky/sticky_sync_service.dart';
import '../services/sticky/vault_settings.dart';
import '../services/tracking/tracking_service.dart';
import '../services/widget/switcher_widget.dart';
import '../util/clock.dart';
import '../widgets/data/data_section.dart';
import 'app.dart';
import 'app_shell.dart';
import 'settings_controller.dart';

/// Every service, loaded from the database.
class AppServices {
  AppServices._({
    required this.settings,
    required this.tracking,
    required this.activities,
    required this.edits,
    required this.goals,
    required this.uiState,
    required this.sticky,
  });

  final SettingsController settings;
  final TrackingService tracking;
  final ActivityService activities;
  final EntryEditService edits;
  final GoalService goals;
  final UiStateStore uiState;

  /// Sync with a Sticky over BLE; null off Android.
  final StickySyncService? sticky;

  static Future<AppServices> load(Database db, Clock clock) async {
    await ensureSeeded(db, clock.now());
    final settingsRepository = SettingsRepository(db);
    final settings = SettingsController(
      settingsRepository,
      await settingsRepository.load(),
    );
    // Split at any midnights missed while the app was not running.
    final tracking = TrackingService(db, clock);
    await tracking.reconcile();
    final activities = ActivityService(db, clock, tracking);
    await activities.load();
    final uiState = await UiStateStore.load(db);
    final vault = StickyVaultSettings(uiState);
    return AppServices._(
      settings: settings,
      tracking: tracking,
      activities: activities,
      edits: EntryEditService(db, clock, tracking),
      goals: GoalService(db, clock),
      uiState: uiState,
      sticky: Platform.isAndroid
          ? StickySyncService(
              db: db,
              clock: clock,
              tracking: tracking,
              activities: activities,
              uiState: uiState,
              connector: const BleStickyConnector(),
              goals: ObsidianGoalStore(vault: () => vault.files),
              vault: vault,
              background: StickyBackground(uiState),
            )
          : null,
    );
  }
}

/// Owns the services. After a restore it loads them again and rebuilds the
/// whole widget tree, so no screen keeps state from the replaced data.
class AppRoot extends StatefulWidget {
  const AppRoot({
    super.key,
    required this.db,
    required this.clock,
    required this.services,
    this.files = const SystemBackupFiles(),
    this.syncWidget = false,
    this.widgetSetUps,
  });

  final Database db;
  final Clock clock;
  final AppServices services;
  final BackupFiles files;

  /// Keep the home-screen switcher (D49) in sync; on for the Android app,
  /// off in tests.
  final bool syncWidget;

  /// Empty widget tiles asking to set up their slot; Android only.
  final WidgetSetUpRequests? widgetSetUps;

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  late AppServices _services = widget.services;
  int _generation = 0;
  GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey();
  late final _backup = BackupService(widget.db, widget.clock);

  /// Keeps the launcher icon matching the style; Android only.
  AppIconSync? _appIcon;

  @override
  void initState() {
    super.initState();
    _listen(_services);
  }

  /// Redraws the switcher whenever what it shows can have changed: the
  /// running activity, the grid, or the look.
  void _listen(AppServices s) {
    if (Platform.isAndroid) _appIcon = AppIconSync(s.settings);
    if (Platform.isAndroid && widget.syncWidget) {
      s.sticky?.background?.schedule();
    }
    if (!widget.syncWidget) return;
    for (final source in [s.tracking, s.activities, s.settings]) {
      source.addListener(_syncWidget);
    }
    _syncWidget();
  }

  void _unlisten(AppServices s) {
    _appIcon?.dispose();
    for (final source in [s.tracking, s.activities, s.settings]) {
      source.removeListener(_syncWidget);
    }
  }

  void _syncWidget() => unawaited(SwitcherWidget.sync(widget.db));

  @override
  void dispose() {
    _unlisten(_services);
    super.dispose();
  }

  Future<void> _reload() async {
    final next = await AppServices.load(widget.db, widget.clock);
    if (!mounted) return;
    // The old services are not disposed: screens being torn down may still
    // have pending callbacks into them. They are simply dropped.
    _unlisten(_services);
    _listen(next);
    setState(() {
      _services = next;
      _generation++;
      _messenger = GlobalKey();
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _messenger.currentState?.showSnackBar(
        const SnackBar(content: Text('Backup restored')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _services;
    return TimeTrackerApp(
      key: ValueKey(_generation),
      settings: s.settings,
      scaffoldMessengerKey: _messenger,
      home: AppShell(
        tracking: s.tracking,
        activities: s.activities,
        settings: s.settings,
        history: HistoryService(widget.db),
        edits: s.edits,
        goals: s.goals,
        uiState: s.uiState,
        db: widget.db,
        clock: widget.clock,
        sticky: s.sticky,
        data: DataActions(
          backup: _backup,
          files: widget.files,
          clock: widget.clock,
          onRestored: _reload,
        ),
        appIconFollowsStyle: Platform.isAndroid,
        widgetSettings: Platform.isAndroid,
        widgetSetUps: widget.widgetSetUps,
      ),
    );
  }
}
