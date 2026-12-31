import 'dart:async';
import 'dart:math' as math;
import 'package:venera_next/foundation/application_preferences.dart';

import 'package:flutter/material.dart';
import 'package:venera_next/components/changelog_markdown.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/settings/setting_components.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/app_profile.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';
import 'package:venera_next/components/application_update_prompt.dart';

import 'changelog_document.dart';

class AboutSettings extends StatefulWidget {
  const AboutSettings({super.key});

  @override
  State<AboutSettings> createState() => _AboutSettingsState();
}

class _AboutSettingsState extends State<AboutSettings> {
  ApplicationUpdatePrompt? _checking;
  bool _checkingNetwork = false;

  Future<void> _checkUpdate() async {
    if (_checking != null) return;
    final prompt = ApplicationUpdatePrompt(
      context: context,
      service: ApplicationUpdateScope.of(context),
    );
    setState(() {
      _checking = prompt;
      _checkingNetwork = true;
    });
    try {
      await prompt.check(
        onChecked: () {
          if (mounted && identical(_checking, prompt)) {
            setState(() => _checkingNetwork = false);
          }
        },
      );
    } finally {
      if (mounted && identical(_checking, prompt)) {
        setState(() {
          _checking = null;
          _checkingNetwork = false;
        });
      }
    }
  }

  @override
  void dispose() {
    unawaited(_checking?.closeAndWait());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(title: Text("About".tl)),
        SizedBox(
          height: 112,
          width: double.infinity,
          child: Center(
            child: Container(
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(136),
              ),
              clipBehavior: Clip.antiAlias,
              child: const Image(
                image: AssetImage("assets/app_icon.png"),
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ).paddingTop(16).toSliver(),
        Column(
          children: [
            const SizedBox(height: 8),
            Text(
              'V${AppProfile.current.displayVersion(App.version)}',
              style: const TextStyle(fontSize: 16),
              textAlign: TextAlign.center,
            ),
            Text(
              "VeneraNext is a free and open-source app for comic reading.".tl,
            ),
            const SizedBox(height: 8),
          ],
        ).toSliver(),
        ListTile(
          title: Text("Check for updates".tl),
          trailing: FilledButton(
            onPressed: _checking == null ? _checkUpdate : null,
            child: _checkingNetwork
                ? SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: 'Check for updates'.tl,
                    ),
                  )
                : Text('Check'.tl),
          ),
        ).toSliver(),
        ListTile(
          title: Text("Changelog".tl),
          trailing: const Icon(Icons.keyboard_arrow_right),
          onTap: () {
            context.to(() => const ChangelogPage());
          },
        ).toSliver(),
        SwitchSetting.preference(
          title: 'Notify about updates on startup'.tl,
          preference: AppPreferences.notifyUpdateOnStart,
        ).toSliver(),
        if (AppProfile.current.isTv)
          ListTile(
            leading: const Icon(Icons.tv),
            title: const Text('Android TV'),
            subtitle: Text(
              'TV updates are published alongside mobile releases. Choose an android-tv APK; mobile and TV apps keep separate data.'
                  .tl,
            ),
          ).toSliver(),
        ListTile(
          title: const Text("Github"),
          trailing: const Icon(Icons.open_in_new),
          onTap: () {
            launchUrlString("https://github.com/CyrilPeng/venera-next");
          },
        ).toSliver(),
      ],
    );
  }
}

class ChangelogPage extends StatefulWidget {
  const ChangelogPage({this.initialVersion, super.key});

  final String? initialVersion;

  @override
  State<ChangelogPage> createState() => _ChangelogPageState();
}

class _ChangelogPageState extends State<ChangelogPage> {
  AssetBundle? _bundle;
  late Future<List<ChangelogSection>> _changelog;

  Future<List<ChangelogSection>> _load({bool cache = true}) =>
      _bundle!.loadString('CHANGELOG.md', cache: cache).then(parseChangelog);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bundle = DefaultAssetBundle.of(context);
    if (identical(bundle, _bundle)) return;
    _bundle = bundle;
    _changelog = _load();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      child: Column(
        children: [
          Appbar(title: Text("Changelog".tl)),
          Expanded(
            child: FutureBuilder(
              future: _changelog,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Error'.tl),
                        TextButton(
                          onPressed: () => setState(() {
                            _changelog = _load(cache: false);
                          }),
                          child: Text('Retry'.tl),
                        ),
                      ],
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final sections = snapshot.data!;
                if (sections.isEmpty) {
                  return Center(child: Text('No changelog available'.tl));
                }
                return _ChangelogVersions(
                  key: ObjectKey(sections),
                  sections: sections,
                  initialVersion: widget.initialVersion,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ChangelogVersions extends StatefulWidget {
  const _ChangelogVersions({
    required this.sections,
    this.initialVersion,
    super.key,
  });

  final List<ChangelogSection> sections;
  final String? initialVersion;

  @override
  State<_ChangelogVersions> createState() => _ChangelogVersionsState();
}

class _ChangelogVersionsState extends State<_ChangelogVersions> {
  var _selected = 0;

  @override
  void initState() {
    super.initState();
    _selectInitialVersion();
  }

  @override
  void didUpdateWidget(_ChangelogVersions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialVersion != widget.initialVersion) {
      _selectInitialVersion();
    }
  }

  void _selectInitialVersion() {
    _selected = widget.initialVersion == null
        ? 0
        : findChangelogVersion(widget.sections, widget.initialVersion!) ?? -1;
  }

  String _title(ChangelogSection section) => section.isUnreleased
      ? 'Unreleased'.tl
      : section.title == 'Changelog'
      ? 'Changelog'.tl
      : section.title;

  @override
  Widget build(BuildContext context) {
    final section = _selected < 0 ? null : widget.sections[_selected];
    final tabHeight = math.max(
      64.0,
      MediaQuery.textScalerOf(context).scale(16) * 1.5 + 32,
    );
    return SafeArea(
      top: false,
      bottom: false,
      child: Column(
        children: [
          SizedBox(
            height: tabHeight,
            child: ListView.separated(
              key: const ValueKey('changelog-versions'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: widget.sections.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final title = _title(widget.sections[index]);
                return Center(
                  child: Tooltip(
                    message: title,
                    child: ChoiceChip(
                      key: ValueKey('changelog-version-$index'),
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 280),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      selected: index == _selected,
                      onSelected: (_) {
                        if (index != _selected) {
                          setState(() => _selected = index);
                        }
                      },
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: section == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No release notes available for @version.'.tlParams({
                          'version': widget.initialVersion!,
                        }),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) => SelectionArea(
                      // A new scroll owner resets position without keeping old pages
                      // alive. Both the version strip and body are lazily constructed.
                      key: ValueKey(_selected),
                      child: SmoothCustomScrollView(
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.symmetric(
                              horizontal: math.max(
                                16,
                                (constraints.maxWidth - 960) / 2,
                              ),
                              vertical: 16,
                            ),
                            sliver: SliverList.builder(
                              itemCount: section.lines.length + 1,
                              addAutomaticKeepAlives: false,
                              itemBuilder: (context, index) {
                                if (index > 0) {
                                  return ChangelogMarkdownBlock(
                                    section.lines[index - 1],
                                  );
                                }
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    ChangelogMarkdownBlock(
                                      '## ${_title(section)}',
                                    ),
                                    if (section.greeting.isNotEmpty)
                                      ChangelogGreeting(section.greeting),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
