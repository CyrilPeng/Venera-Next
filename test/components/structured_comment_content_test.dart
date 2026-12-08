import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/rich_comment_content.dart';
import 'package:venera_next/foundation/comment_body.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/translations.dart';

import '../support/ui_regression_capture.dart';

final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNIjljxHwAE6AJjWU1vQQAAAABJRU5ErkJggg==',
);

Future<void> settleCommentImage(WidgetTester tester) async {
  await tester.pump();
  final image = tester.widget<Image>(find.byType(Image).first);
  Object? loadError;
  await tester.runAsync(
    () => precacheImage(
      image.image,
      tester.element(find.byType(Image).first),
      onError: (error, _) => loadError = error,
    ),
  );
  await tester.pumpAndSettle();
  expect(loadError, isNull);
  expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
  final decoded = tester.widget<RawImage>(find.byType(RawImage).last).image;
  expect(decoded, isNotNull);
  expect(decoded!.width, 1);
  expect(decoded.height, 1);
}

Finder textPart(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is SelectableText &&
      (widget.textSpan?.toPlainText() ?? widget.data) == text,
);

Widget comment(
  Object? raw, {
  bool showImages = true,
  List<String>? requested,
  ThemeData? theme,
  double scale = 1,
  bool reduceMotion = false,
  GlobalKey? boundary,
}) => MaterialApp(
  theme: theme ?? ThemeData(fontFamily: uiRegressionFont),
  locale: appLocale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(scale),
      disableAnimations: reduceMotion,
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 20),
      viewPadding: const EdgeInsets.fromLTRB(0, 24, 0, 20),
    ),
    child: boundary == null
        ? child!
        : RepaintBoundary(key: boundary, child: child!),
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: CommentContent.source(
          body: CommentBody.fromSource(raw),
          showImages: showImages,
          imageProvider: (url) {
            requested?.add(url);
            return MemoryImage(_pixel);
          },
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  setUpAll(loadUiRegressionFonts);
  Object? oldLanguage;
  setUp(() {
    oldLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
  });
  tearDown(() => appdata.settings['language'] = oldLanguage);

  testWidgets(
    'text-image-text keeps its visual order and provides a closable image preview',
    (tester) async {
      await tester.pumpWidget(
        comment([
          {'type': 'text', 'text': 'Before'},
          {
            'type': 'image',
            'url': 'https://example.test/a.png',
            'alt': 'Source illustration',
          },
          {'type': 'text', 'text': 'After'},
        ]),
      );
      await settleCommentImage(tester);
      expect(
        tester.getBottomLeft(textPart('Before')).dy,
        lessThan(tester.getTopLeft(find.byType(Image)).dy),
      );
      expect(
        tester.getTopLeft(textPart('After')).dy,
        greaterThan(tester.getBottomLeft(find.byType(Image)).dy),
      );
      await tester.tap(find.byType(Image));
      await settleCommentImage(tester);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byTooltip('Close'.tl));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(textPart('After'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'structured text is literal and only explicit links create recognizers',
    (tester) async {
      await tester.pumpWidget(
        comment([
          {'type': 'text', 'text': '<b>Literal</b>'},
          {'type': 'break'},
          {'type': 'text', 'text': 'https://example.test/plain'},
          {
            'type': 'text',
            'text': ' Linked',
            'link': 'https://example.test/linked',
          },
        ]),
      );
      final spans = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .textSpan!
          .children!;
      expect(
        textPart('<b>Literal</b>\nhttps://example.test/plain Linked'),
        findsOneWidget,
      );
      expect((spans.first as TextSpan).recognizer, isNull);
      expect((spans[2] as TextSpan).recognizer, isNull);
      expect((spans.last as TextSpan).recognizer, isA<TapGestureRecognizer>());
      final oldTap =
          ((spans.last as TextSpan).recognizer as TapGestureRecognizer).onTap!;
      await tester.pumpWidget(
        comment([
          {'type': 'text', 'text': 'Replacement'},
        ]),
      );
      oldTap();
      await tester.pumpAndSettle();
      expect(textPart('Replacement'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'spoilers hide text and images until expanded and collapse after content replacement',
    (tester) async {
      final requested = <String>[];
      final raw = [
        {'type': 'text', 'text': 'Public'},
        {
          'type': 'spoiler',
          'children': [
            {'type': 'text', 'text': 'Secret'},
            {'type': 'image', 'url': 'https://example.test/secret.png'},
          ],
        },
      ];
      await tester.pumpWidget(comment(raw, requested: requested));
      await tester.pumpAndSettle();
      expect(textPart('Secret'), findsNothing);
      expect(requested, isEmpty);
      expect(
        tester.getSize(find.byType(TextButton)).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.text('Show spoiler'.tl));
      await tester.pumpAndSettle();
      expect(textPart('Secret'), findsOneWidget);
      expect(requested, contains('https://example.test/secret.png'));
      await tester.tap(find.text('Hide spoiler'.tl));
      await tester.pumpAndSettle();
      expect(textPart('Secret'), findsNothing);
      await tester.tap(find.text('Show spoiler'.tl));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        comment([
          {
            'type': 'spoiler',
            'children': [
              {'type': 'text', 'text': 'New secret'},
            ],
          },
        ], requested: requested),
      );
      await tester.pumpAndSettle();
      expect(textPart('New secret'), findsNothing);
      expect(textPart('Secret'), findsNothing);
      expect(find.text('Show spoiler'.tl), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('spoiler controls support keyboard activation', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        comment([
          {
            'type': 'spoiler',
            'children': [
              {'type': 'text', 'text': 'Keyboard secret'},
            ],
          },
        ]),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(textPart('Keyboard secret'), findsOneWidget);
      expect(
        tester.getSemantics(find.text('Hide spoiler'.tl)),
        isSemantics(hasExpandedState: true, isExpanded: true, isButton: true),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(textPart('Keyboard secret'), findsNothing);
      final node = tester.getSemantics(find.text('Show spoiler'.tl));
      expect(node.getSemanticsData().label, contains('Show spoiler'.tl));
      expect(
        node,
        isSemantics(hasExpandedState: true, isExpanded: false, isButton: true),
      );
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'text-only previews omit images and remain scrollable when spoilers expand',
    (tester) async {
      final requested = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 184,
              width: 324,
              child: CommentContent.source(
                body: CommentBody.fromSource([
                  {'type': 'text', 'text': 'First'},
                  {'type': 'image', 'url': 'https://example.test/omitted.png'},
                  {
                    'type': 'spoiler',
                    'children': [
                      {'type': 'text', 'text': 'Secret\n' * 40},
                    ],
                  },
                ]),
                showImages: false,
                imageProvider: (url) {
                  requested.add(url);
                  return MemoryImage(_pixel);
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Show spoiler'.tl));
      await tester.pumpAndSettle();
      expect(requested, isEmpty);
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('legacy strings retain their existing rich-text rendering', (
    tester,
  ) async {
    await tester.pumpWidget(comment('<b>Legacy</b> http://example.test/old'));
    expect(textPart('Legacy http://example.test/old'), findsOneWidget);
    expect(find.byType(RichCommentContent), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final language in AppLanguage.values) {
    for (final size in [const Size(375, 812), const Size(812, 375)]) {
      for (final dark in [false, true]) {
        testWidgets(
          'large text, theme and reduced motion fit; language=${language.preference} size=$size dark=$dark',
          (tester) async {
            appdata.settings['language'] = language.preference;
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final boundary = GlobalKey();
            await tester.pumpWidget(
              comment(
                [
                  {'type': 'text', 'text': 'Source paragraph\n' * 5},
                  {
                    'type': 'spoiler',
                    'children': [
                      {'type': 'text', 'text': 'Hidden paragraph\n' * 5},
                      {
                        'type': 'image',
                        'url': 'https://example.test/nested.png',
                      },
                    ],
                  },
                ],
                scale: 2,
                reduceMotion: true,
                boundary: boundary,
                theme: ThemeData(
                  fontFamily: uiRegressionFont,
                  brightness: dark ? Brightness.dark : Brightness.light,
                ),
              ),
            );
            await tester.ensureVisible(find.text('Show spoiler'.tl));
            await tester.tap(find.text('Show spoiler'.tl));
            await settleCommentImage(tester);
            expect(textPart('Hidden paragraph\n' * 5), findsOneWidget);
            expect(tester.takeException(), isNull);
            final name =
                'comment-${language.preference}-${size.width.toInt()}-${dark ? 'dark' : 'light'}';
            await captureUiRegression(tester, boundary, name);
            await tester.ensureVisible(find.byType(Image));
            await tester.tap(find.byType(Image));
            await settleCommentImage(tester);
            expect(find.byType(Dialog), findsOneWidget);
            expect(tester.takeException(), isNull);
            if (language == AppLanguage.simplifiedChinese &&
                size.width == 375) {
              await captureUiRegression(tester, boundary, '$name-image');
            }
            await tester.tap(find.byTooltip('Close'.tl));
            await tester.pumpAndSettle();
            expect(find.byType(Dialog), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
}
