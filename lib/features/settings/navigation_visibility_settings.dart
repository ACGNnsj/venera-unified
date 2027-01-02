import 'package:flutter/material.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/navigation_visibility.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

class NavigationVisibilitySettings extends StatefulWidget {
  const NavigationVisibilitySettings({super.key});

  @override
  State<NavigationVisibilitySettings> createState() =>
      _NavigationVisibilitySettingsState();
}

class _NavigationVisibilitySettingsState
    extends SettingsSaveState<NavigationVisibilitySettings> {
  Widget _entry(NavigationEntry entry, String title) {
    final visible = isNavigationEntryVisible(entry);
    final canToggle = !visible || canHideNavigationEntry(entry);
    return SwitchListTile(
      key: ValueKey('navigation-entry-${entry.name}'),
      title: Text(title.tl),
      value: visible,
      onChanged: canToggle
          ? (next) {
              saveSetting((
                'navigationVisibility',
                entry,
              ), () => setNavigationEntryVisible(entry, next));
            }
          : null,
    ).toSliver();
  }

  @override
  Widget build(BuildContext context) => protectSettings(
    Scaffold(
      body: ListenableBuilder(
        listenable: appdata.settings,
        builder: (context, _) => SmoothCustomScrollView(
          slivers: [
            SliverAppbar(title: Text('Navigation entry management'.tl)),
            settingsSaveStatus.toSliver(),
            SettingPartTitle(
              title: 'Primary navigation'.tl,
              icon: Icons.navigation_outlined,
            ),
            _entry(NavigationEntry.home, 'Home'),
            _entry(NavigationEntry.favorites, 'Favorites'),
            _entry(NavigationEntry.explore, 'Explore'),
            _entry(NavigationEntry.categories, 'Categories'),
            SettingPartTitle(title: 'Navigation actions'.tl, icon: Icons.tune),
            _entry(NavigationEntry.search, 'Search'),
            _entry(NavigationEntry.tasks, 'Tasks'),
            _entry(NavigationEntry.toolbox, 'Toolbox'),
            ListTile(
              title: Text('Settings'.tl),
              subtitle: Text('Always visible'.tl),
            ).toSliver(),
          ],
        ),
      ),
    ),
  );
}
