import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/reader_menu_lock.dart';
import 'package:venera_next/foundation/translations.dart';

import 'menu_lock_geometry.dart';
import 'menu_lock_position_dialog.dart';

/// Stays mounted while unlocked, retaining placement and accepted saves.
class ReaderMenuLockControl extends StatefulWidget {
  const ReaderMenuLockControl({
    super.key,
    required this.visible,
    required this.identity,
    required this.onUnlock,
    this.readPreferences,
    this.savePosition,
    this.markHintShown,
    this.bottomClearance = 0,
  });

  final bool visible;
  final Object identity;
  final VoidCallback onUnlock;
  final ReaderMenuLockPreferences Function()? readPreferences;
  final ReaderMenuLockPositionWriter? savePosition;
  final Future<void> Function()? markHintShown;
  final double bottomClearance;

  @override
  State<ReaderMenuLockControl> createState() => ReaderMenuLockControlState();
}

class ReaderMenuLockControlState
    extends SettingsSaveState<ReaderMenuLockControl> {
  late var _preferences =
      widget.readPreferences?.call() ?? const ReaderMenuLockPreferences();
  final _targetKey = GlobalKey();
  Timer? _idleTimer;
  bool _idle = false, _focused = false, _hovered = false, _pointerDown = false;
  bool _positionDialogOpen = false;
  ReaderMenuLockGeometry? _geometry, _dragGeometry;
  Offset? _dragOffset, _dragStartOffset;

  @override
  void initState() {
    super.initState();
    if (widget.visible) _activated();
  }

  @override
  void didUpdateWidget(ReaderMenuLockControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity || !widget.visible) {
      _idleTimer?.cancel();
      _dragOffset = _dragStartOffset = null;
      _dragGeometry = null;
      _pointerDown = false;
    }
    if (!oldWidget.visible && widget.visible) _activated();
  }

  void _activated() {
    _idle = false;
    if (!savingSettings && !hasSettingsSaveError) {
      _preferences = widget.readPreferences?.call() ?? _preferences;
    }
    _scheduleIdle();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final persist = widget.markHintShown;
      if (!mounted ||
          !widget.visible ||
          _preferences.hintShown ||
          persist == null ||
          !acceptsSettingsChanges) {
        return;
      }
      _preferences = _preferences.withHintShown();
      context.showMessage(message: 'Tap to unlock, hold to move'.tl);
      unawaited(saveSetting('readerMenuLockHint', persist));
    });
  }

  void _scheduleIdle() {
    _idleTimer?.cancel();
    if (!widget.visible ||
        _focused ||
        _hovered ||
        _pointerDown ||
        _dragOffset != null) {
      return;
    }
    _idleTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && widget.visible) setState(() => _idle = true);
    });
  }

  void _wake() {
    _idleTimer?.cancel();
    if (_idle && mounted) setState(() => _idle = false);
  }

  void _updateFeedback({bool? focused, bool? hovered, bool? pointerDown}) {
    if (!mounted) return;
    setState(() {
      _focused = focused ?? _focused;
      _hovered = hovered ?? _hovered;
      _pointerDown = pointerDown ?? _pointerDown;
      if (_focused || _hovered || _pointerDown) _idle = false;
    });
    _scheduleIdle();
  }

  void _unlock() {
    if (widget.visible && _dragOffset == null && acceptsSettingsChanges) {
      widget.onUnlock();
    }
  }

  void _startDrag(LongPressStartDetails details) {
    final geometry = _geometry;
    final host = context.findRenderObject();
    final target = _targetKey.currentContext?.findRenderObject();
    if (!widget.visible ||
        !acceptsSettingsChanges ||
        geometry == null ||
        host is! RenderBox ||
        target is! RenderBox) {
      return;
    }
    _wake();
    setState(() {
      _dragGeometry = geometry;
      _dragStartOffset = _dragOffset = geometry.clamp(
        host.globalToLocal(target.localToGlobal(Offset.zero)),
      );
    });
    final platform = Theme.of(context).platform;
    if (platform == TargetPlatform.android || platform == TargetPlatform.iOS) {
      // Optional feedback must not interrupt placement on unsupported hosts.
      unawaited(HapticFeedback.selectionClick().catchError((Object _) {}));
    }
  }

  void _updateDrag(LongPressMoveUpdateDetails details) {
    final geometry = _dragGeometry, origin = _dragStartOffset;
    if (geometry == null ||
        origin == null ||
        geometry != _geometry ||
        !widget.visible ||
        !acceptsSettingsChanges) {
      return;
    }
    setState(
      () => _dragOffset = geometry.clamp(origin + details.offsetFromOrigin),
    );
  }

  void _finishDrag({required bool save}) {
    if (!mounted) return;
    final geometry = _dragGeometry, offset = _dragOffset;
    final position =
        save && geometry != null && geometry == _geometry && offset != null
        ? geometry.snap(
            offset,
            preferredEdge: _preferences
                .position(isLandscape: geometry.isLandscape)
                .edge,
          )
        : null;
    setState(() {
      _dragGeometry = null;
      _dragStartOffset = _dragOffset = null;
    });
    if (position != null) {
      _place(position, isLandscape: geometry!.isLandscape);
    }
    _scheduleIdle();
  }

  void _place(ReaderMenuLockPosition position, {required bool isLandscape}) {
    if (!acceptsSettingsChanges) return;
    setState(() {
      _preferences = _preferences.withPosition(
        isLandscape: isLandscape,
        position: position,
      );
      _idle = false;
    });
    final persist = widget.savePosition;
    if (persist != null) {
      unawaited(
        saveSetting((
          'readerMenuLockPosition',
          isLandscape,
        ), () => persist(isLandscape: isLandscape, position: position)),
      );
    }
    _scheduleIdle();
  }

  Future<void> openPositionPanel() async {
    final geometry = _geometry;
    if (_positionDialogOpen || !acceptsSettingsChanges || geometry == null) {
      return;
    }
    final identity = widget.identity;
    final isLandscape = geometry.isLandscape;
    _positionDialogOpen = true;
    try {
      final position = await showReaderMenuLockPositionDialog(
        context,
        position: _preferences.position(isLandscape: isLandscape),
        isLandscape: isLandscape,
      );
      if (position != null &&
          mounted &&
          widget.identity == identity &&
          acceptsSettingsChanges) {
        _place(position, isLandscape: isLandscape);
      }
    } finally {
      _positionDialogOpen = false;
    }
  }

  Widget _button(ReaderMenuLockGeometry geometry, Duration duration) {
    final scheme = Theme.of(context).colorScheme;
    final interacting =
        _focused || _hovered || _pointerDown || _dragOffset != null;
    return Semantics(
      button: true,
      label: 'Unlock reader menu'.tl,
      hint: 'Tap to unlock, hold to move'.tl,
      onTap: _unlock,
      customSemanticsActions: {
        for (final edge in ReaderMenuLockEdge.values)
          CustomSemanticsAction(label: readerMenuLockEdgeLabel(edge)): () =>
              _place(
                ReaderMenuLockPosition(edge),
                isLandscape: geometry.isLandscape,
              ),
      },
      child: ExcludeSemantics(
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (focused) => _updateFeedback(focused: focused),
          child: MouseRegion(
            onEnter: (_) => _updateFeedback(hovered: true),
            onExit: (_) => _updateFeedback(hovered: false),
            child: Listener(
              onPointerDown: (_) => _updateFeedback(pointerDown: true),
              onPointerUp: (_) => _updateFeedback(pointerDown: false),
              onPointerCancel: (_) => _updateFeedback(pointerDown: false),
              child: GestureDetector(
                onLongPressStart: _startDrag,
                onLongPressMoveUpdate: _updateDrag,
                onLongPressEnd: (_) => _finishDrag(save: true),
                onLongPressCancel: () {
                  if (_dragOffset != null) _finishDrag(save: false);
                },
                child: SizedBox.square(
                  key: _targetKey,
                  dimension: ReaderMenuLockGeometry.targetSize,
                  child: IconButton(
                    key: const ValueKey('reader-menu-unlock'),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    onPressed: _unlock,
                    icon: AnimatedContainer(
                      key: const ValueKey('reader-menu-lock-face'),
                      duration: duration,
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: scheme.surface.withValues(
                          alpha: interacting ? 0.72 : (_idle ? 0 : 0.06),
                        ),
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: interacting
                            ? [
                                BoxShadow(
                                  color: scheme.shadow.withValues(alpha: 0.12),
                                  blurRadius: 3,
                                ),
                              ]
                            : [],
                      ),
                      child: Icon(
                        Icons.lock_outline,
                        size: 20,
                        color: scheme.onSurface,
                        // A narrow contrasting outline keeps the glyph clear
                        // on light and dark artwork without covering a circle.
                        shadows: [
                          for (final offset in const [
                            Offset(-1, 0),
                            Offset(1, 0),
                            Offset(0, -1),
                            Offset(0, 1),
                          ])
                            Shadow(color: scheme.surface, offset: offset),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final media = MediaQuery.of(context);
      final geometry = ReaderMenuLockGeometry.resolve(
        size: constraints.biggest,
        padding: media.padding,
        viewPadding: media.viewPadding,
        systemGestureInsets: media.systemGestureInsets,
        bottomClearance: widget.bottomClearance,
      );
      final layoutChanged = _geometry != geometry;
      _geometry = geometry;
      final dragging = _dragOffset != null && _dragGeometry == geometry;
      final offset = dragging
          ? _dragOffset!
          : geometry.offset(
              _preferences.position(isLandscape: geometry.isLandscape),
            );
      final duration = media.disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 180);
      return protectSettings(
        Stack(
          children: [
            if (widget.visible)
              AnimatedPositioned(
                duration: dragging || layoutChanged ? Duration.zero : duration,
                curve: Curves.easeOut,
                left: offset.dx,
                top: offset.dy,
                child: _button(geometry, duration),
              ),
            if (hasSettingsSaveError)
              Positioned.fill(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SafeArea(
                    child: Material(
                      borderRadius: BorderRadius.circular(12),
                      child: settingsSaveStatus,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }
}
