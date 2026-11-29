import 'package:venera_next/foundation/application_preferences.dart';
import 'package:flutter/material.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/settings/home_layout.dart';
import 'package:venera_next/features/settings/setting_components.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/routing/app_navigation.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

class AppearanceSettings extends StatefulWidget {
  const AppearanceSettings({super.key});

  @override
  State<AppearanceSettings> createState() => _AppearanceSettingsState();
}

class _AppearanceSettingsState extends State<AppearanceSettings> {
  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(title: Text("Appearance".tl)),
        SelectSetting.preference(
          title: "Theme Mode".tl,
          preference: AppearancePreferences.themeMode,
          optionTranslation: {
            "system": "System".tl,
            "light": "Light".tl,
            "dark": "Dark".tl,
          },
          onChanged: () async {
            appNavigation.forceRebuild();
          },
        ).toSliver(),
        SelectSetting.preference(
          title: "Theme Color".tl,
          preference: AppearancePreferences.color,
          optionTranslation: {
            "system": "System".tl,
            "red": "Red".tl,
            "pink": "Pink".tl,
            "purple": "Purple".tl,
            "green": "Green".tl,
            "orange": "Orange".tl,
            "blue": "Blue".tl,
          },
          onChanged: () async {
            await App.init();
            appNavigation.forceRebuild();
          },
        ).toSliver(),
        ListTile(
          title: Text('Customize home'.tl),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.to(() => const HomeLayoutPage()),
        ).toSliver(),
      ],
    );
  }
}
