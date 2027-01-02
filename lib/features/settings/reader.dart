import 'package:venera_next/foundation/global_preference_store.dart';
import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/preferences.dart';
import 'package:venera_next/foundation/reader_preferences.dart';
import 'package:venera_next/foundation/reader_preference_store.dart';
import 'package:venera_next/foundation/reader_border_crop.dart';
import 'package:flutter/material.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/code.dart';
import 'package:venera_next/components/layout.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/ocr/ocr_lab.dart';
import 'package:venera_next/features/reader/brightness.dart';
import 'package:venera_next/features/settings/setting_components.dart';
import 'package:venera_next/features/settings/reader_mode.dart';
import 'package:venera_next/features/settings/reader_brightness.dart';
import 'reader_image_save.dart';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/app_profile.dart';
import 'package:venera_next/foundation/tv_reader_policy.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

class ReaderSettings extends StatefulWidget {
  const ReaderSettings({
    super.key,
    this.onChanged,
    this.comicId,
    this.comicSource,
    this.sourceName,
    this.currentReaderMode,
    this.isDetectingLayout,
    this.onDetectLayout,
    this.brightnessPreview,
    this.editManualCrop,
    this.isCropTargetCurrent,
    this.onConfigureMenuLock,
  });

  final void Function(String key)? onChanged;
  final String? comicId;
  final String? comicSource;
  final String? sourceName;
  final String Function()? currentReaderMode;
  final bool Function()? isDetectingLayout;
  final Future<void> Function()? onDetectLayout;
  final ReaderBrightnessPreview? brightnessPreview;
  final Future<ReaderBorderCrop?> Function(BuildContext, ReaderBorderCrop)?
  editManualCrop;
  final bool Function()? isCropTargetCurrent;
  final VoidCallback? onConfigureMenuLock;

  @override
  State<ReaderSettings> createState() => _ReaderSettingsState();
}

class _ReaderSettingsState extends SettingsSaveState<ReaderSettings> {
  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(_refresh);
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  ReaderPreferenceStore get _store => ReaderPreferenceStore(
    settings: appdata.settings,
    comicId: widget.comicId,
    sourceKey: widget.comicSource,
  );

  T _value<T extends Object>(Preference<T> preference) {
    if (widget.comicId != null &&
        widget.comicSource != null &&
        identical(preference, ReaderPreferences.readerMode) &&
        widget.currentReaderMode != null) {
      return preference.normalize(widget.currentReaderMode!());
    }
    return _store.read(preference);
  }

  T _deviceValue<T extends Object>(Preference<T> preference) =>
      ReaderPreferenceStore(
        settings: appdata.settings,
        scope: ReaderPreferenceScope.device,
      ).read(preference);

  String get _activeReaderMode => _value(ReaderPreferences.readerMode);

  bool _usesMode(bool Function(String mode) matches) {
    if (matches(_activeReaderMode)) return true;
    if (widget.comicId != null ||
        _deviceValue(ReaderPreferences.autoReaderMode) != true) {
      return false;
    }
    return matches(_deviceValue(ReaderPreferences.pagedReaderMode)) ||
        matches(_deviceValue(ReaderPreferences.longStripReaderMode));
  }

  bool get _isVerticalFlowMode => _usesMode(
    (mode) => mode == 'waterfallTopToBottom' || mode == 'continuousTopToBottom',
  );

  bool _isChapterCommentsAtEndSupported() =>
      _value(ReaderPreferences.showChapterComments) == true &&
      _usesMode(
        (mode) => mode == 'galleryLeftToRight' || mode == 'galleryRightToLeft',
      );

  void _onShowChapterCommentsChanged() {
    setState(() {});
    widget.onChanged?.call('showChapterComments');
  }

  Future<bool> _saveScope(Object key, void Function(Settings) edit) {
    final target = (widget.comicId, widget.comicSource);
    return saveSetting(
      key,
      () => appdata.updateSettings(edit),
      onSaved: () => widget.onChanged?.call('readerMode'),
      isCurrent: () => target == (widget.comicId, widget.comicSource),
    );
  }

  ({String source, int? count})? _preloadPreview;
  int _preloadRevision = 0;

  Future<void> _saveSourcePreload(String source, int? count) async {
    if (!acceptsSettingsChanges || widget.comicSource != source) return;
    final revision = ++_preloadRevision;
    setState(() => _preloadPreview = (source: source, count: count));
    await saveSetting(
      (source, ReaderPreferences.preloadImageCount.key),
      () => appdata.updateSettings(
        (draft) => draft.setSourcePreloadCount(source, count),
      ),
      onSaved: () =>
          widget.onChanged?.call(ReaderPreferences.preloadImageCount.key),
      isCurrent: () =>
          widget.comicSource == source && revision == _preloadRevision,
    );
    if (mounted && revision == _preloadRevision) {
      setState(() => _preloadPreview = null);
    }
  }

  Widget _sourcePreloadControl(String sourceKey, String sourceName) {
    const preference = ReaderPreferences.preloadImageCount;
    final preview = _preloadPreview;
    final count = preview != null && preview.source == sourceKey
        ? preview.count
        : appdata.settings.sourcePreloadCount(sourceKey);
    final label = 'Customize preloading for @source'.tlParams({
      'source': sourceName,
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('source-preload-toggle'),
          title: Text(label),
          value: count != null,
          onChanged: (enabled) => _saveSourcePreload(
            sourceKey,
            enabled ? _deviceValue(preference).toInt() : null,
          ),
        ),
        if (count != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 16, end: 24),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    label: label,
                    child: Slider(
                      key: const ValueKey('source-preload-count'),
                      value: count.toDouble(),
                      min: preference.min,
                      max: preference.max,
                      divisions:
                          ((preference.max - preference.min) / preference.step)
                              .round(),
                      label: count.toString(),
                      onChanged: (value) =>
                          _saveSourcePreload(sourceKey, value.round()),
                    ),
                  ),
                ),
                Text(count.toString()),
              ],
            ),
          ),
      ],
    );
  }

  String _cropLabel(ReaderBorderCropMode mode) => switch (mode) {
    ReaderBorderCropMode.off => 'Off'.tl,
    ReaderBorderCropMode.manual => 'Manual'.tl,
  };

  Widget _comicCropSetting(String comicId, String sourceKey) {
    final crop = appdata.settings.readerSettings(comicId, sourceKey).borderCrop;
    bool isCurrent() =>
        mounted &&
        widget.comicId == comicId &&
        widget.comicSource == sourceKey &&
        (widget.isCropTargetCurrent?.call() ?? true);
    return PopupMenuButton<ReaderBorderCropMode>(
      enabled: !savingSettings && acceptsSettingsChanges && isCurrent(),
      initialValue: crop.mode,
      itemBuilder: (_) => [
        for (final mode in ReaderBorderCropMode.values)
          PopupMenuItem(value: mode, child: Text(_cropLabel(mode))),
      ],
      onSelected: (mode) async {
        if (!isCurrent()) return;
        final edited = mode == ReaderBorderCropMode.manual
            ? await widget.editManualCrop!(context, crop)
            : crop.withMode(mode);
        if (edited == null || !isCurrent()) return;
        await saveSetting(
          (comicId, sourceKey, ReaderBorderCrop.overrideKey),
          () => appdata.updateSettings(
            (draft) =>
                draft.setComicReaderBorderCrop(comicId, sourceKey, edited),
          ),
          onSaved: () => widget.onChanged?.call(ReaderBorderCrop.overrideKey),
          isCurrent: isCurrent,
        );
      },
      child: ListTile(
        title: Text('Crop white side borders'.tl),
        subtitle: Text(_cropLabel(crop.mode)),
        trailing: const Icon(Icons.arrow_drop_down),
      ),
    );
  }

  Widget _modeSettings() => appdata.settings.tvLowMemoryEnabled
      ? ListTile(
          leading: const Icon(Icons.tv),
          title: Text('TV low-memory mode'.tl),
          subtitle: Text(
            'Single-page reading is active. Turn off TV low-memory mode to use other reading modes.'
                .tl,
          ),
        ).toSliver()
      : ReaderModeSettings(
          comicId: widget.comicId,
          sourceKey: widget.comicSource,
          currentMode: widget.currentReaderMode,
          isDetecting: widget.isDetectingLayout,
          onDetect: widget.onDetectLayout,
          onChanged: () {
            widget.onChanged?.call('readerMode');
            _refresh();
          },
        ).toSliver();

  @override
  Widget build(BuildContext context) {
    final comicId = widget.comicId;
    final sourceKey = widget.comicSource;
    final sourceName = widget.sourceName?.trim();
    final hasReaderSource =
        comicId != null &&
        sourceKey != null &&
        sourceKey.isNotEmpty &&
        sourceKey != 'local' &&
        sourceName != null &&
        sourceName.isNotEmpty;
    final showSourcePreload =
        hasReaderSource && !appdata.settings.tvLowMemoryEnabled;
    final key = "$comicId@$sourceKey";

    bool isEnabledSpecificSettings =
        comicId != null &&
        appdata.settings.isComicSpecificSettingsEnabled(comicId, sourceKey);
    bool useDeviceSpecificSettings =
        !isEnabledSpecificSettings &&
        appdata.settings.isDeviceSpecificSettingsEnabled();

    return protectSettings(
      SmoothCustomScrollView(
        slivers: [
          SliverAppbar(title: Text("Reading".tl)),
          settingsSaveStatus.toSliver(),
          if (AppProfile.current.isTv)
            SwitchSetting.preference(
              title: 'TV low-memory mode'.tl,
              subtitle:
                  'Device-only: single page, one-page preloading, 64 MiB image cache and limited image decoding. Long strips and zoom may lose detail. Original files are not changed.'
                      .tl,
              preference: TvReaderPolicy.lowMemory,
              onChanged: () => widget.onChanged?.call('readerMode'),
            ).toSliver(),
          if (comicId != null) _modeSettings(),
          if (widget.onConfigureMenuLock != null)
            ListTile(
              key: const ValueKey('reader-menu-lock-position-setting'),
              leading: const Icon(Icons.lock_outline),
              title: Text('Menu lock position'.tl),
              subtitle: Text(
                'Hold the lock to move it. Release to snap to an edge.'.tl,
              ),
              onTap: acceptsSettingsChanges ? widget.onConfigureMenuLock : null,
            ).toSliver(),
          if (comicId != null && sourceKey != null)
            SliverMainAxisGroup(
              slivers: [
                SwitchListTile(
                  title: Text('Customize other settings for this comic'.tl),
                  value: isEnabledSpecificSettings,
                  onChanged: (b) {
                    _saveScope((comicId, sourceKey, 'scope'), (draft) {
                      draft.setEnabledComicSpecificSettings(
                        comicId,
                        sourceKey,
                        b,
                      );
                    });
                  },
                ).toSliver(),
                if (isEnabledSpecificSettings)
                  Center(
                    child: TextButton(
                      onPressed: () {
                        _saveScope((comicId, sourceKey, 'scope'), (draft) {
                          draft.resetComicReaderSettings(key);
                        });
                      },
                      child: Text('Reset all settings for this comic'.tl),
                    ),
                  ).toSliver(),
                Divider().toSliver(),
              ],
            ),
          if (comicId == null)
            SliverMainAxisGroup(
              slivers: [
                SwitchListTile(
                  title: Text("Enable device specific settings".tl),
                  value: useDeviceSpecificSettings,
                  onChanged: (b) {
                    _saveScope('deviceScope', (draft) {
                      draft.setEnabledDeviceSpecificSettings(b);
                    });
                  },
                ).toSliver(),
                if (useDeviceSpecificSettings)
                  Center(
                    child: TextButton(
                      onPressed: () {
                        _saveScope('deviceScope', (draft) {
                          draft.resetDeviceReaderSettings();
                        });
                      },
                      child: Text(
                        "Clear specific reader settings for this device".tl,
                      ),
                    ),
                  ).toSliver(),
                Divider().toSliver(),
              ],
            ),
          if (comicId == null) _modeSettings(),
          const Divider().toSliver(),
          SwitchSetting.reader(
            title: "Tap to turn Pages".tl,
            preference: ReaderPreferences.enableTapToTurnPages,
            onChanged: () {
              widget.onChanged?.call("enableTapToTurnPages");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: "Reverse tap to turn Pages".tl,
            preference: ReaderPreferences.reverseTapToTurnPages,
            onChanged: () {
              widget.onChanged?.call("reverseTapToTurnPages");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: "Page animation".tl,
            preference: ReaderPreferences.enablePageAnimation,
            onChanged: () {
              widget.onChanged?.call("enablePageAnimation");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          ReaderBrightnessSetting(
            comicId: widget.comicId,
            sourceKey: widget.comicSource,
            preview: widget.brightnessPreview,
            onChanged: widget.onChanged,
          ).toSliver(),
          SwitchSetting.reader(
            title: "E-Ink display refresh".tl,
            subtitle:
                "Flash the screen after page changes to reduce ghosting on E-Ink displays. Only applies to Gallery modes."
                    .tl,
            preference: ReaderPreferences.eInkRefreshEnabled,
            onChanged: () {
              setState(() {});
              widget.onChanged?.call("eInkRefreshEnabled");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SliverAnimatedVisibility(
            visible: _value(ReaderPreferences.eInkRefreshEnabled) == true,
            child: Column(
              children: [
                SliderSetting.reader(
                  title: "Refresh flash duration".tl,
                  preference: ReaderPreferences.eInkRefreshDuration,
                  valueFormatter: (value) => '${value.toInt()} ms',
                  onChanged: () {
                    widget.onChanged?.call("eInkRefreshDuration");
                  },
                  comicId: isEnabledSpecificSettings ? widget.comicId : null,
                  comicSource: isEnabledSpecificSettings
                      ? widget.comicSource
                      : null,
                  useDeviceSettings: useDeviceSpecificSettings,
                ),
                SliderSetting.reader(
                  title: "Refresh interval".tl,
                  preference: ReaderPreferences.eInkRefreshInterval,
                  valueFormatter: (value) => value.toInt().toString(),
                  onChanged: () {
                    widget.onChanged?.call("eInkRefreshInterval");
                  },
                  comicId: isEnabledSpecificSettings ? widget.comicId : null,
                  comicSource: isEnabledSpecificSettings
                      ? widget.comicSource
                      : null,
                  useDeviceSettings: useDeviceSpecificSettings,
                ),
                SelectSetting.reader(
                  title: "Refresh flash style".tl,
                  preference: ReaderPreferences.eInkRefreshStyle,
                  optionTranslation: {
                    "black": "Black".tl,
                    "white": "White".tl,
                    "whiteThenBlack": "White then black".tl,
                  },
                  onChanged: () {
                    widget.onChanged?.call("eInkRefreshStyle");
                  },
                  comicId: isEnabledSpecificSettings ? widget.comicId : null,
                  comicSource: isEnabledSpecificSettings
                      ? widget.comicSource
                      : null,
                  useDeviceSettings: useDeviceSpecificSettings,
                ),
              ],
            ),
          ),
          SliderSetting.reader(
            title: "Auto page turning interval (gallery)".tl,
            preference: ReaderPreferences.autoPageTurningInterval,
            valueFormatter: (value) => '${value.toInt()} s',
            onChanged: () => widget.onChanged?.call('autoPageTurningInterval'),
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SelectSetting.reader(
            title: 'Automatic scrolling (continuous and waterfall)'.tl,
            preference: ReaderPreferences.autoScrollStyle,
            optionTranslation: {
              'smooth': 'Smooth scrolling'.tl,
              'stepped': 'Step scrolling'.tl,
            },
            onChanged: () {
              setState(() {});
              widget.onChanged?.call('autoScrollStyle');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          if (_value(ReaderPreferences.autoScrollStyle) == 'smooth')
            SliderSetting.reader(
              title: "Automatic scroll speed".tl,
              preference: ReaderPreferences.autoScrollSpeed,
              valueFormatter: (value) => '${value.toInt()} px/s',
              onChanged: () => widget.onChanged?.call('autoScrollSpeed'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          if (_value(ReaderPreferences.autoScrollStyle) == 'stepped') ...[
            SliderSetting.reader(
              title: "Scroll steps per second".tl,
              preference: ReaderPreferences.autoScrollFrequency,
              valueFormatter: (value) => '${value.toInt()} /s',
              onChanged: () => widget.onChanged?.call('autoScrollFrequency'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
            SliderSetting.reader(
              title: "Distance per scroll step".tl,
              preference: ReaderPreferences.autoScrollDistance,
              valueFormatter: (value) => '${value.toInt()} px',
              onChanged: () => widget.onChanged?.call('autoScrollDistance'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          ],
          SwitchSetting.reader(
            title: 'Continue automatically to the next chapter'.tl,
            preference: ReaderPreferences.autoReadingAcrossChapters,
            onChanged: () =>
                widget.onChanged?.call('autoReadingAcrossChapters'),
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: 'Skip unavailable images during automatic reading'.tl,
            subtitle:
                'Skip failed images at the normal pace; wait for loading images before continuing.'
                    .tl,
            preference: ReaderPreferences.autoReadingSkipUnavailableImages,
            onChanged: () {
              setState(() {});
              widget.onChanged?.call('autoReadingSkipUnavailableImages');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          if (_value(ReaderPreferences.autoReadingSkipUnavailableImages))
            SliderSetting.reader(
              title: 'Wait for loading images (seconds)'.tl,
              preference: ReaderPreferences.autoReadingImageWaitSeconds,
              valueFormatter: (value) => '${value.toInt()} s',
              onChanged: () =>
                  widget.onChanged?.call('autoReadingImageWaitSeconds'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          if (App.isMobile)
            SwitchSetting.reader(
              title: 'Keep screen on during automatic reading'.tl,
              preference: ReaderPreferences.autoReadingKeepScreenOn,
              onChanged: () =>
                  widget.onChanged?.call('autoReadingKeepScreenOn'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          SliverAnimatedVisibility(
            visible: _usesMode((mode) => mode.startsWith('gallery')),
            child: SliderSetting.reader(
              title: "Images per screen in landscape (Gallery mode only)".tl,
              preference: ReaderPreferences.readerScreenPicNumberForLandscape,
              onChanged: () {
                setState(() {});
                widget.onChanged?.call("readerScreenPicNumberForLandscape");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible: _usesMode((mode) => mode.startsWith('gallery')),
            child: SliderSetting.reader(
              title: "Images per screen in portrait (Gallery mode only)".tl,
              preference: ReaderPreferences.readerScreenPicNumberForPortrait,
              onChanged: () {
                widget.onChanged?.call("readerScreenPicNumberForPortrait");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible:
                _usesMode((mode) => mode.startsWith('gallery')) &&
                (_value(ReaderPreferences.readerScreenPicNumberForLandscape) >
                        1 ||
                    _value(ReaderPreferences.readerScreenPicNumberForPortrait) >
                        1),
            child: SwitchSetting.reader(
              title: "Show single image on first page".tl,
              preference: ReaderPreferences.showSingleImageOnFirstPage,
              onChanged: () {
                widget.onChanged?.call("showSingleImageOnFirstPage");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible: _usesMode(
              (mode) =>
                  mode.startsWith('continuous') || mode.startsWith('waterfall'),
            ),
            child: SliderSetting.reader(
              title: "Mouse scroll speed".tl,
              preference: ReaderPreferences.readerScrollSpeed,
              onChanged: () {
                widget.onChanged?.call("readerScrollSpeed");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SwitchSetting.reader(
            title: 'Double tap to zoom'.tl,
            preference: ReaderPreferences.enableDoubleTapToZoom,
            onChanged: () {
              setState(() {});
              widget.onChanged?.call('enableDoubleTapToZoom');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SelectSetting.reader(
            title: 'Long press action'.tl,
            preference: ReaderPreferences.longPressAction,
            optionTranslation: {
              'zoom': 'Zoom image'.tl,
              'autoReading': 'Start or stop automatic reading'.tl,
              'none': 'No action'.tl,
            },
            onChanged: () {
              setState(() {});
              widget.onChanged?.call('longPressAction');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SliverAnimatedVisibility(
            visible: _value(ReaderPreferences.longPressAction) == 'zoom',
            child: SelectSetting.reader(
              title: "Long press zoom position".tl,
              preference: ReaderPreferences.longPressZoomPosition,
              optionTranslation: {
                "press": "Press position".tl,
                "center": "Screen center".tl,
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SwitchSetting.reader(
            title: 'Limit image width'.tl,
            subtitle: 'When using Continuous(Top to Bottom) mode'.tl,
            preference: ReaderPreferences.limitImageWidth,
            onChanged: () {
              widget.onChanged?.call('limitImageWidth');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SliverAnimatedVisibility(
            visible: _isVerticalFlowMode,
            child: SliderSetting.reader(
              title: 'Shrink strip comics (margin per side)'.tl,
              preference: ReaderPreferences.readerSideMargin,
              valueFormatter: (value) => '${value.toInt()}%',
              onChanged: () => widget.onChanged?.call('readerSideMargin'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          if (comicId != null &&
              sourceKey != null &&
              widget.editManualCrop != null)
            SliverAnimatedVisibility(
              visible: _isVerticalFlowMode,
              child: _comicCropSetting(comicId, sourceKey),
            ),
          SliverAnimatedVisibility(
            visible: _isVerticalFlowMode,
            child: SwitchSetting.reader(
              title: 'Split dual pages'.tl,
              subtitle:
                  'Only applies to Continuous and Waterfall (Top to Bottom) modes'
                      .tl,
              preference: ReaderPreferences.splitDualPage,
              onChanged: () {
                setState(() {});
                widget.onChanged?.call('splitDualPage');
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible:
                _isVerticalFlowMode &&
                _value(ReaderPreferences.splitDualPage) == true,
            child: SwitchSetting.reader(
              title: 'Swap split dual page order'.tl,
              subtitle:
                  'Turn this on when the split page order does not match the reading direction'
                      .tl,
              preference: ReaderPreferences.splitDualPageInvert,
              onChanged: () {
                widget.onChanged?.call('splitDualPageInvert');
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          if (App.isAndroid)
            SwitchSetting.reader(
              title: 'Turn page by volume keys'.tl,
              preference: ReaderPreferences.enableTurnPageByVolumeKey,
              onChanged: () {
                widget.onChanged?.call('enableTurnPageByVolumeKey');
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          SwitchSetting.reader(
            title: "Display time & battery info in reader".tl,
            preference: ReaderPreferences.enableClockAndBatteryInfoInReader,
            onChanged: () {
              widget.onChanged?.call("enableClockAndBatteryInfoInReader");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: "Show system status bar".tl,
            preference: ReaderPreferences.showSystemStatusBar,
            onChanged: () {
              widget.onChanged?.call("showSystemStatusBar");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SelectSetting.reader(
            title: "Quick collect image".tl,
            preference: ReaderPreferences.quickCollectImage,
            optionTranslation: {
              "No": "Not enable".tl,
              "DoubleTap": "Double Tap".tl,
              "Swipe": "Swipe".tl,
            },
            onChanged: () {
              widget.onChanged?.call("quickCollectImage");
            },
            help:
                "On the image browsing page, you can quickly collect images by sliding horizontally or vertically according to your reading mode"
                    .tl,
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          CallbackSetting(
            title: "Custom Image Processing".tl,
            callback: () => context.to(() => _CustomImageProcessing()),
            actionTitle: "Edit".tl,
          ).toSliver(),
          SliderSetting.reader(
            title: !showSourcePreload
                ? "Number of images preloaded".tl
                : isEnabledSpecificSettings
                ? 'Images preloaded for this comic'.tl
                : useDeviceSpecificSettings
                ? 'Images preloaded on this device'.tl
                : 'Default number of images preloaded'.tl,
            preference: ReaderPreferences.preloadImageCount,
            valueFormatter: (value) => value.toInt().toString(),
            onChanged: () =>
                widget.onChanged?.call(ReaderPreferences.preloadImageCount.key),
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          if (showSourcePreload)
            _sourcePreloadControl(sourceKey, sourceName).toSliver(),
          if (hasReaderSource)
            SwitchListTile(
              key: const ValueKey('source-image-auto-retry'),
              title: Text(
                'Automatically retry failed images for @source'.tlParams({
                  'source': sourceName,
                }),
              ),
              subtitle: Text(
                'Includes preloaded images. You can still retry manually.'.tl,
              ),
              value: appdata.settings.sourceImageAutoRetry(sourceKey),
              onChanged: (enabled) => saveSetting(
                (sourceKey, 'sourceImageAutoRetry'),
                () => appdata.updateSettings(
                  (draft) => draft.setSourceImageAutoRetry(sourceKey, enabled),
                ),
                isCurrent: () => widget.comicSource == sourceKey,
              ),
            ).toSliver(),
          SwitchSetting.reader(
            title: "Show Page Number".tl,
            preference: ReaderPreferences.showPageNumberInReader,
            onChanged: () {
              widget.onChanged?.call("showPageNumberInReader");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: 'Show image pixel dimensions'.tl,
            preference: ReaderPreferences.showImageDimensions,
            onChanged: () => widget.onChanged?.call('showImageDimensions'),
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: "Show Chapter Comments".tl,
            preference: ReaderPreferences.showChapterComments,
            onChanged: _onShowChapterCommentsChanged,
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          if (_usesMode((mode) => mode == 'waterfallTopToBottom'))
            SwitchSetting.reader(
              title: 'Show chapter boundary hints'.tl,
              preference: ReaderPreferences.showChapterDividers,
              onChanged: () => widget.onChanged?.call('showChapterDividers'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          SliverAnimatedVisibility(
            visible: _isChapterCommentsAtEndSupported(),
            child: SwitchSetting.reader(
              title: "Show Comments at Chapter End".tl,
              preference: ReaderPreferences.showChapterCommentsAtEnd,
              onChanged: () {
                widget.onChanged?.call("showChapterCommentsAtEnd");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          if (comicId == null || sourceKey == 'local')
            SwitchSetting.reader(
              title: 'External comic subtitles (experimental)'.tl,
              subtitle:
                  'Load ACBF subtitles for local comics from the reader toolbar.'
                      .tl,
              preference: ReaderPreferences.externalSubtitles,
              onChanged: () => widget.onChanged?.call('externalSubtitles'),
              comicId: isEnabledSpecificSettings ? comicId : null,
              comicSource: isEnabledSpecificSettings ? sourceKey : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          if (App.isAndroid && !AppProfile.current.isTv && comicId == null)
            ListTile(
              title: Text('Comic OCR (experimental)'.tl),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.to(() => const OcrLab()),
            ).toSliver(),
          const ReaderImageSaveSetting().toSliver(),
        ],
      ),
    );
  }
}

class _CustomImageProcessing extends StatefulWidget {
  const _CustomImageProcessing();

  @override
  State<_CustomImageProcessing> createState() => __CustomImageProcessingState();
}

class __CustomImageProcessingState
    extends SettingsSaveState<_CustomImageProcessing> {
  var current = '';

  @override
  void initState() {
    super.initState();
    current = GlobalPreferenceStore(
      appdata.settings,
    ).read(ImageProcessingPreferences.script);
  }

  void _saveCode(String value) {
    if (!acceptsSettingsChanges) return;
    current = value;
    saveSetting(
      ImageProcessingPreferences.script.key,
      () => appdata.updateSettings((draft) {
        GlobalPreferenceStore(
          draft,
        ).write(ImageProcessingPreferences.script, value);
      }),
    );
  }

  int resetKey = 0;

  @override
  Widget build(BuildContext context) {
    return protectSettings(
      Scaffold(
        appBar: Appbar(
          title: Text("Custom Image Processing".tl),
          actions: [
            settingsSaveStatus,
            TextButton(
              onPressed: () {
                if (!acceptsSettingsChanges) return;
                _saveCode(defaultCustomImageProcessing);
                resetKey++;
                setState(() {});
              },
              child: Text("Reset".tl),
            ),
          ],
        ),
        body: Column(
          children: [
            SwitchSetting(
              title: "Enable".tl,
              settingKey: ImageProcessingPreferences.enabled.key,
              preference: ImageProcessingPreferences.enabled,
            ),
            Expanded(
              child: Container(
                margin: EdgeInsets.all(8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: context.colorScheme.outlineVariant),
                ),
                child: SizedBox.expand(
                  child: CodeEditor(
                    key: ValueKey(resetKey),
                    initialValue: current,
                    onChanged: _saveCode,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
