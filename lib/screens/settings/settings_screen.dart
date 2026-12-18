import 'package:flutter/material.dart';

import '../../app/app_info.dart';
import '../../app/settings_controller.dart';
import '../../models/app_settings.dart';
import '../../repositories/ui_state_store.dart';
import '../../services/sticky/sticky_sync_service.dart';
import '../../widgets/data/data_section.dart';
import '../../widgets/settings/settings_headings.dart';
import '../../widgets/sticky/sticky_section.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.uiState,
    this.data,
    this.sticky,
    this.appIconFollowsStyle = false,
    this.widgetSettings = false,
  });

  final SettingsController settings;

  /// Remembers the accent row's scroll position across tabs and restarts.
  final UiStateStore uiState;

  /// Export, backup and restore; the section is hidden when null.
  final DataActions? data;

  /// Sticky sync; the section is hidden when null (not Android).
  final StickySyncService? sticky;

  /// Says under Style that the launcher icon follows it (Android only).
  final bool appIconFollowsStyle;

  /// Shows the home-screen widget options (Android only).
  final bool widgetSettings;

  static const accentScrollKey = 'settings.accentScroll';

  /// Whether the Theme group is open ('1') or collapsed ('0').
  static const themeOpenKey = 'settings.themeOpen';

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _accentScroll = ScrollController(
    initialScrollOffset:
        widget.uiState.getDouble(SettingsScreen.accentScrollKey) ?? 0,
  );

  late bool _themeOpen = widget.uiState.get(SettingsScreen.themeOpenKey) != '0';

  void _toggleTheme() {
    setState(() => _themeOpen = !_themeOpen);
    widget.uiState.set(SettingsScreen.themeOpenKey, _themeOpen ? '1' : '0');
  }

  @override
  void dispose() {
    _accentScroll.dispose();
    super.dispose();
  }

  bool _saveAccentScroll(ScrollEndNotification n) {
    widget.uiState.set(
      SettingsScreen.accentScrollKey,
      n.metrics.pixels.toStringAsFixed(1),
    );
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final current = settings.settings;
        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          children: [
            CollapsibleSettingsHeading(
              'Theme',
              key: const Key('theme-section-toggle'),
              open: _themeOpen,
              onToggle: _toggleTheme,
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: !_themeOpen
                  ? const SizedBox(width: double.infinity)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 4),
                        const SettingsSubheading('Appearance'),
                        const SizedBox(height: 12),
                        SegmentedButton<AppearanceMode>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: AppearanceMode.light,
                              label: Text('Light'),
                              icon: Icon(Icons.light_mode_outlined),
                            ),
                            ButtonSegment(
                              value: AppearanceMode.dark,
                              label: Text('Dark'),
                              icon: Icon(Icons.dark_mode_outlined),
                            ),
                            ButtonSegment(
                              value: AppearanceMode.black,
                              label: Text('Black'),
                              icon: Icon(Icons.contrast),
                            ),
                          ],
                          selected: {current.appearance},
                          onSelectionChanged: (s) =>
                              settings.setAppearance(s.single),
                        ),
                        const SizedBox(height: 16),
                        const SettingsSubheading('Style'),
                        const SizedBox(height: 12),
                        SegmentedButton<AppStyle>(
                          key: const Key('style-selector'),
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: AppStyle.flat,
                              label: Text('Flat'),
                              icon: Icon(Icons.square_outlined),
                            ),
                            ButtonSegment(
                              value: AppStyle.neon,
                              label: Text('Neon'),
                              icon: Icon(Icons.auto_awesome_outlined),
                            ),
                            ButtonSegment(
                              value: AppStyle.grayscale,
                              label: Text('Grayscale'),
                              icon: Icon(Icons.gradient),
                            ),
                          ],
                          selected: {current.style},
                          onSelectionChanged: (s) =>
                              settings.setStyle(s.single),
                        ),
                        if (widget.appIconFollowsStyle)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'The app icon follows the style. It changes '
                              'after you leave the app.',
                              key: const Key('icon-follows-style'),
                              style: text.bodySmall,
                            ),
                          ),
                        const SizedBox(height: 16),
                        const SettingsSubheading('Accent colour'),
                        if (current.style.colourless)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Accent colors have no effect with Grayscale. Your choice '
                              'is kept for Flat and Neon.',
                              key: const Key('accent-unused'),
                              style: text.bodySmall,
                            ),
                          ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 76,
                          child: NotificationListener<ScrollEndNotification>(
                            onNotification: _saveAccentScroll,
                            child: ListView.separated(
                              key: const Key('accent-list'),
                              controller: _accentScroll,
                              scrollDirection: Axis.horizontal,
                              itemCount: AccentPalette.values.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 12),
                              itemBuilder: (context, i) {
                                final accent = AccentPalette.values[i];
                                return _AccentSwatch(
                                  accent: accent,
                                  selected: accent == current.accent,
                                  onTap: () => settings.setAccent(accent),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            if (widget.widgetSettings) ...[
              const SizedBox(height: 24),
              const SettingsHeading('Home-screen'),
              const SizedBox(height: 12),
              SwitchListTile(
                key: const Key('widget-timer'),
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Widget timer',
                  style: TextStyle(fontStyle: FontStyle.italic),
                ),
                subtitle: const Text(
                  'Current session and today\'s total above the widget\'s tiles',
                ),
                value: current.widgetTimer,
                onChanged: settings.setWidgetTimer,
              ),
            ],
            if (widget.sticky case final sticky?) ...[
              const SizedBox(height: 24),
              StickySection(sync: sticky),
            ],
            if (widget.data case final data?) ...[
              const SizedBox(height: 24),
              DataSection(actions: data),
            ],
            const SizedBox(height: 32),
            const Divider(),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.info_outline),
              title: Text(appName),
              subtitle: Text(
                'Version $appVersion\nAll data is stored only on this device.',
              ),
              isThreeLine: true,
            ),
          ],
        );
      },
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final AccentPalette accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: accent.label,
      excludeSemantics: true, // the visible label would be read twice
      child: InkResponse(
        onTap: onTap,
        radius: 32,
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: Color(accent.seed),
                shape: BoxShape.circle,
                border: selected
                    ? Border.all(color: scheme.onSurface, width: 3)
                    : null,
              ),
              child: selected
                  ? const Icon(Icons.check, color: Colors.white)
                  : null,
            ),
            const SizedBox(height: 4),
            Text(accent.label, style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}
