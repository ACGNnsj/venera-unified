import 'package:flutter/material.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/content_guard.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/translations.dart';

class ContentLevelsSettings extends StatefulWidget {
  const ContentLevelsSettings({super.key});

  @override
  State<ContentLevelsSettings> createState() => _ContentLevelsSettingsState();
}

class _ContentLevelsSettingsState extends State<ContentLevelsSettings> {
  Future<void> _setStrength(String value) {
    return appdata.updateSettings((settings) {
      settings[AppPreferences.contentMaskStrength.key] = value;
    });
  }

  Future<void> _setLevel(String sourceKey, String value) {
    return appdata.updateSettings((settings) {
      final levels = Map<String, String>.from(
        AppPreferences.sourceContentLevels.normalize(
          settings[AppPreferences.sourceContentLevels.key],
        ),
      );
      if (value == 'safe') {
        levels.remove(sourceKey);
      } else {
        levels[sourceKey] = value;
      }
      settings[AppPreferences.sourceContentLevels.key] = levels;
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = GlobalPreferenceStore(appdata.settings);
    final strength = store.read(AppPreferences.contentMaskStrength);
    final levels = store.read(AppPreferences.sourceContentLevels);
    final sources = ComicSource.all()..sort((a, b) => a.name.compareTo(b.name));
    return Scaffold(
      appBar: AppBar(title: Text('Content levels'.tl)),
      body: ListView(
        children: [
          ListTile(
            title: Text('Mask strength'.tl),
            trailing: DropdownButton<String>(
              value: strength,
              items: [
                for (final value in ContentMaskStrength.values)
                  DropdownMenuItem<String>(
                    value: value.name,
                    child: Text(_strengthLabel(value).tl),
                  ),
              ],
              onChanged: (selected) {
                if (selected != null) _setStrength(selected);
              },
            ),
          ),
          const Divider(),
          for (final source in sources)
            ListTile(
              title: Text(source.name),
              trailing: DropdownButton<String>(
                value:
                    (ContentLevel.parse(levels[source.key]) ??
                            ContentLevel.safe)
                        .name,
                items: [
                  for (final level in ContentLevel.values)
                    DropdownMenuItem<String>(
                      value: level.name,
                      child: Text(level.label.tl),
                    ),
                ],
                onChanged: (selected) {
                  if (selected != null) _setLevel(source.key, selected);
                },
              ),
            ),
        ],
      ),
    );
  }

  String _strengthLabel(ContentMaskStrength value) => switch (value) {
    ContentMaskStrength.off => 'Off',
    ContentMaskStrength.blur => 'Blur flagged covers',
    ContentMaskStrength.hide => 'Hide flagged comics',
  };
}
