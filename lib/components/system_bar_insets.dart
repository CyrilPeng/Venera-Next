import 'package:flutter/widgets.dart';

/// Keeps the existing Android status-bar fallback without replacing the
/// navigation-bar, cutout or keyboard insets reported by the platform.
/// See https://github.com/flutter/flutter/issues/161086.
MediaQueryData restoreAndroidStatusBarInsets(MediaQueryData media) {
  final top = media.viewPadding.top;
  if (top > 0 && top <= 200) return media;
  const fallbackTop = 15.0;
  return media.copyWith(
    viewPadding: media.viewPadding.copyWith(top: fallbackTop),
    padding: media.padding.copyWith(
      top: (fallbackTop - media.viewInsets.top).clamp(0.0, fallbackTop),
    ),
  );
}
