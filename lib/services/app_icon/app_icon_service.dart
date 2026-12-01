import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../app/settings_controller.dart';
import '../../models/app_settings.dart';

/// Launcher icons (D50, D60). [name] is shared with android/.../AppIcon.kt.
/// The icon follows the Style setting (D63).
enum AppIconChoice {
  flat('flat'),
  neon('neon'),
  grayscale('grayscale');

  const AppIconChoice(this.name);

  final String name;

  static AppIconChoice forStyle(AppStyle style) => switch (style) {
    AppStyle.flat => flat,
    AppStyle.neon => neon,
    AppStyle.grayscale => grayscale,
  };
}

/// Switches the launcher icon. Android only: Android itself keeps the
/// choice (which launcher entry is enabled), and applies it once the app is
/// in the background.
class AppIconService {
  const AppIconService();

  static const channel = MethodChannel('time_tracker/app_icon');

  Future<void> set(AppIconChoice icon) =>
      channel.invokeMethod<void>('set', icon.name);
}

/// Keeps the launcher icon matching the Style setting: once at start (also
/// after a restore or an update from a version with a separate icon
/// setting) and whenever the style changes.
class AppIconSync {
  AppIconSync(this._settings, [this._service = const AppIconService()]) {
    _settings.addListener(_onChange);
    _apply();
  }

  final SettingsController _settings;
  final AppIconService _service;
  late AppStyle _style;

  void _onChange() {
    if (_settings.settings.style != _style) _apply();
  }

  void _apply() {
    _style = _settings.settings.style;
    unawaited(
      _service
          .set(AppIconChoice.forStyle(_style))
          .catchError((Object e) => debugPrint('App icon not changed: $e')),
    );
  }

  void dispose() => _settings.removeListener(_onChange);
}
