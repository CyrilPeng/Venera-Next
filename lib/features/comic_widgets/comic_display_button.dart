import 'package:flutter/material.dart';
import 'package:venera_next/components/button.dart';
import 'package:venera_next/components/menu.dart';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/global_preference_store.dart';
import 'package:venera_next/foundation/preferences.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/foundation/translations.dart';

class ComicDisplayButton extends StatefulWidget {
  const ComicDisplayButton.history({super.key})
    : displayMode = HistoryPreferences.displayMode,
      galleryColumns = HistoryPreferences.galleryColumns;

  const ComicDisplayButton.favorites({super.key})
    : displayMode = FavoritePreferences.displayMode,
      galleryColumns = FavoritePreferences.galleryColumns;

  final ChoicePreference displayMode;
  final AutoCountPreference galleryColumns;

  @override
  State<ComicDisplayButton> createState() => _ComicDisplayButtonState();
}

class _ComicDisplayButtonState extends SettingsSaveState<ComicDisplayButton>
    with ContextMenuOwner {
  bool get _history => widget.displayMode == HistoryPreferences.displayMode;
  bool get _gallery =>
      GlobalPreferenceStore(appdata.settings).read(widget.displayMode) ==
      'gallery';
  int get _columns =>
      GlobalPreferenceStore(appdata.settings).read(widget.galleryColumns);
  @override
  Object get contextMenuIdentity => (widget.displayMode, _gallery, _columns);
  int _menuGeneration = 0;
  @override
  void initState() {
    appdata.settings.addListener(_onSettingsChanged);
    super.initState();
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    contextMenus.revalidate();
    final gallery = _gallery;
    return protectSettings(
      Button.icon(
        icon: Icon(
          hasSettingsSaveError
              ? Icons.refresh
              : gallery
              ? Icons.grid_view
              : Icons.view_list,
        ),
        isLoading: savingSettings,
        tooltip: hasSettingsSaveError
            ? 'Retry'.tl
            : _history
            ? 'History display mode'.tl
            : 'Favorite display mode'.tl,
        onPressed: () {
          if (hasSettingsSaveError) {
            retrySettingsSave();
          } else {
            _openMenu(gallery);
          }
        },
      ),
    );
  }

  void _openMenu(bool gallery) {
    if (!acceptsSettingsChanges || !NavigationAdmission.allows(context)) return;
    final route = ModalRoute.of(context);
    final generation = ++_menuGeneration;
    final renderBox = context.findRenderObject() as RenderBox;
    final offset = renderBox.localToGlobal(Offset.zero);
    void select<T>(Preference<T> preference, T value) {
      if (!mounted ||
          !acceptsSettingsChanges ||
          generation != _menuGeneration ||
          !identical(ModalRoute.of(context), route) ||
          route?.isCurrent != true ||
          !NavigationAdmission.allows(context)) {
        return;
      }
      saveSetting(
        preference.key,
        () => appdata.updateSettings(
          (draft) => GlobalPreferenceStore(draft).write(preference, value),
        ),
      );
    }

    contextMenus.show(context, offset, _buildEntries(gallery, select));
  }

  List<MenuEntry> _buildEntries(
    bool gallery,
    void Function<T>(Preference<T>, T) select,
  ) {
    final columns = _columns;
    final mode = widget.displayMode;
    final countPreference = widget.galleryColumns;
    return [
      MenuEntry(
        icon: gallery ? Icons.view_list : Icons.check,
        text: _history ? 'Default view'.tl : 'List'.tl,
        onClick: () => select(mode, mode.defaultValue),
      ),
      MenuEntry(
        icon: gallery ? Icons.check : Icons.grid_view,
        text: 'Gallery'.tl,
        onClick: () => select(mode, 'gallery'),
      ),
      if (gallery) ...[
        MenuEntry(
          icon: columns == countPreference.defaultValue
              ? Icons.check
              : Icons.auto_awesome_mosaic_outlined,
          text: 'Auto'.tl,
          onClick: () => select(countPreference, countPreference.defaultValue),
        ),
        for (
          var count = countPreference.min;
          count <= countPreference.max;
          count++
        )
          MenuEntry(
            icon: columns == count ? Icons.check : Icons.grid_view_outlined,
            text: _history
                ? 'Up to @c columns'.tlParams({'c': count})
                : '@c columns'.tlParams({'c': count}),
            onClick: () => select(countPreference, count),
          ),
      ],
    ];
  }
}
