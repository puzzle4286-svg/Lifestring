import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:time_tracker/app/settings_controller.dart';
import 'package:time_tracker/models/app_settings.dart';
import 'package:time_tracker/repositories/settings_repository.dart';
import 'package:time_tracker/services/app_icon/app_icon_service.dart';

import '../../support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late SettingsController settings;

  /// Icons sent to android/.../AppIcon.kt, in order.
  late List<String> sent;

  setUp(() async {
    db = await openTestDatabase();
    final repo = SettingsRepository(db);
    settings = SettingsController(repo, await repo.load());
    sent = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppIconService.channel, (call) async {
          if (call.method == 'set') sent.add(call.arguments as String);
          return null;
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppIconService.channel, null);
    await db.close();
  });

  test('every style has its own icon', () {
    expect(AppIconChoice.forStyle(AppStyle.flat), AppIconChoice.flat);
    expect(AppIconChoice.forStyle(AppStyle.neon), AppIconChoice.neon);
    expect(AppIconChoice.forStyle(AppStyle.grayscale), AppIconChoice.grayscale);
  });

  test('the icon follows the style, at start and on every change', () async {
    await settings.setStyle(AppStyle.neon);
    final sync = AppIconSync(settings);
    await pumpEventQueue();
    expect(sent, ['neon']);

    await settings.setStyle(AppStyle.grayscale);
    await pumpEventQueue();
    expect(sent, ['neon', 'grayscale']);

    // Other settings leave the icon alone.
    await settings.setAppearance(AppearanceMode.black);
    await settings.setAccent(AccentPalette.values.last);
    await pumpEventQueue();
    expect(sent, ['neon', 'grayscale']);

    sync.dispose();
    await settings.setStyle(AppStyle.flat);
    await pumpEventQueue();
    expect(sent, ['neon', 'grayscale']);
  });

  test('a failure on the Android side is not fatal', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          AppIconService.channel,
          (call) async => throw PlatformException(code: 'unknown_icon'),
        );
    final sync = AppIconSync(settings);
    await pumpEventQueue();
    await settings.setStyle(AppStyle.neon);
    await pumpEventQueue();
    sync.dispose();
  });
}
