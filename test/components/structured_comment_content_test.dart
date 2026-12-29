import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/rich_comment_content.dart';
import 'package:venera_next/components/structured_comment_content.dart';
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
  String? spoilerLabel,
  String? expandedSpoilerLabel,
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
          spoilerLabel: spoilerLabel,
          expandedSpoilerLabel: expandedSpoilerLabel,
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

  testWidgets(
    'masked image loads on demand in place and opens its preview only after revealing',
    (tester) async {
      final requested = <String>[];
      await tester.pumpWidget(
        comment([
          {'type': 'text', 'text': 'Spoiler below'},
          {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'image', 'url': 'https://example.test/secret.gif'},
            ],
          },
          {'type': 'text', 'text': 'After'},
        ], requested: requested),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(requested, isEmpty);
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      expect(find.text('Show spoiler'.tl), findsOneWidget);
      final cardSize = tester.getSize(find.byType(InkWell));
      final afterTop = tester.getTopLeft(find.text('After'));

      await tester.tap(find.byType(InkWell));
      await settleCommentImage(tester);
      expect(requested, ['https://example.test/secret.gif']);
      expect(requested.single, endsWith('.gif'));
      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byIcon(Icons.visibility_off_outlined), findsNothing);
      expect(find.text('Show spoiler'.tl), findsNothing);
      expect(tester.getSize(find.byType(InkWell)), cardSize);
      expect(tester.getTopLeft(find.text('After')), afterTop);

      await tester.tap(find.byType(Image));
      await settleCommentImage(tester);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byTooltip('Close'.tl));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.visibility_off_outlined), findsNothing);
      expect(requested, ['https://example.test/secret.gif']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'revealed masked image with link opens the link only on the second tap',
    (tester) async {
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      final launched = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'launch') return null;
        launched.add(call.arguments['url'] as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final requested = <String>[];
      await tester.pumpWidget(
        comment([
          {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {
                'type': 'image',
                'url': 'https://example.test/linked.png',
                'link': 'https://example.test/target',
                'alt': 'Linked spoiler',
              },
            ],
          },
        ], requested: requested),
      );
      await tester.pumpAndSettle();
      expect(launched, isEmpty);
      await tester.tap(find.byType(InkWell));
      await settleCommentImage(tester);
      expect(requested, ['https://example.test/linked.png']);
      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(launched, isEmpty);

      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(launched, ['https://example.test/target']);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'masked image semantics hide alt, expose a single tap target and restore alt',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          comment([
            {
              'type': 'spoiler',
              'mask': true,
              'children': [
                {
                  'type': 'image',
                  'url': 'https://example.test/boss.gif',
                  'alt': 'Final boss',
                },
              ],
            },
          ]),
        );
        await tester.pump();
        expect(find.byType(Image), findsNothing);
        expect(
          find.semantics.byLabel('Show spoiler'.tl).evaluate(),
          hasLength(1),
        );
        expect(
          find.semantics.byLabel(RegExp('Show spoiler')).evaluate(),
          hasLength(1),
        );
        expect(find.semantics.byLabel('Final boss').evaluate(), isEmpty);
        expect(find.semantics.byLabel('Comment image'.tl).evaluate(), isEmpty);
        final prompt = find.semantics
            .byLabel('Show spoiler'.tl)
            .evaluate()
            .single;
        expect(
          prompt,
          isSemantics(
            label: 'Show spoiler'.tl,
            isButton: true,
            hasTapAction: true,
          ),
        );
        tester.semantics.performAction(
          find.semantics.byLabel('Show spoiler'.tl),
          SemanticsAction.tap,
        );
        await tester.pump();
        expect(find.byType(Image), findsOneWidget);
        expect(find.semantics.byLabel('Show spoiler'.tl).evaluate(), isEmpty);
        expect(find.semantics.byLabel('Final boss').evaluate(), hasLength(1));
        expect(
          find.semantics.byLabel('Final boss').evaluate().single,
          isSemantics(label: 'Final boss', isButton: true, hasTapAction: true),
        );

        await tester.pumpWidget(
          comment([
            {
              'type': 'spoiler',
              'mask': true,
              'children': [
                {'type': 'image', 'url': 'https://example.test/plain.gif'},
              ],
            },
          ]),
        );
        await tester.pump();
        expect(find.byType(Image), findsNothing);
        expect(
          find.semantics.byLabel('Show spoiler'.tl).evaluate(),
          hasLength(1),
        );
        tester.semantics.performAction(
          find.semantics.byLabel('Show spoiler'.tl),
          SemanticsAction.tap,
        );
        await tester.pump();
        expect(find.byType(Image), findsOneWidget);
        expect(
          find.semantics.byLabel('Comment image'.tl).evaluate(),
          hasLength(1),
        );
      } finally {
        semantics.dispose();
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'masked image label precedence and large text in narrow layouts fit',
    (tester) async {
      tester.view.physicalSize = const Size(240, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requested = <String>[];
      await tester.pumpWidget(
        comment(
          [
            {
              'type': 'spoiler',
              'mask': true,
              'label': '  Block caption  ',
              'children': [
                {'type': 'image', 'url': 'https://example.test/one.gif'},
              ],
            },
            {'type': 'text', 'text': ' '},
            {
              'type': 'spoiler',
              'mask': true,
              'children': [
                {'type': 'image', 'url': 'https://example.test/two.gif'},
              ],
            },
            {'type': 'text', 'text': ' '},
            {
              'type': 'spoiler',
              'mask': true,
              'children': [
                {'type': 'image', 'url': 'https://example.test/three.gif'},
              ],
            },
          ],
          requested: requested,
          scale: 2,
          spoilerLabel: '  Source caption  ',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Block caption'), findsOneWidget);
      expect(find.text('Source caption'), findsNWidgets(2));
      expect(find.byIcon(Icons.visibility_off_outlined), findsNWidgets(3));
      expect(requested, isEmpty);
      final card = tester.getSize(find.byType(InkWell).first);
      expect(card.width, 208);
      expect(card.height, 156);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 240,
              height: 400,
              child: StructuredCommentContent(
                blocks: [
                  CommentSpoilerBlock(const [
                    CommentImageBlock('https://example.test/blank.gif'),
                  ], mask: true),
                ],
                spoilerLabel: '   ',
                expandedSpoilerLabel: '   ',
                imageProvider: (url) {
                  requested.add(url);
                  return MemoryImage(_pixel);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Show spoiler'.tl), findsOneWidget);
      expect(find.text('Block caption'), findsNothing);
      expect(find.text('Source caption'), findsNothing);
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      expect(requested, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'text-only previews omit masked image placeholders and keep fallback bars text-only',
    (tester) async {
      final requested = <String>[];
      Widget preview(List<Map<String, Object?>> raw) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            width: 324,
            child: CommentContent.source(
              body: CommentBody.fromSource(raw),
              showImages: false,
              imageProvider: (url) {
                requested.add(url);
                return MemoryImage(_pixel);
              },
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        preview([
          {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'image', 'url': 'https://example.test/omitted.gif'},
            ],
          },
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.visibility_off_outlined), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(find.text('Show spoiler'.tl), findsNothing);
      expect(find.byType(Image), findsNothing);
      expect(requested, isEmpty);

      await tester.pumpWidget(
        preview([
          {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'text', 'text': 'Text fallback'},
              {'type': 'image', 'url': 'https://example.test/omitted2.gif'},
            ],
          },
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextButton), findsOneWidget);
      expect(find.byIcon(Icons.visibility_off_outlined), findsNothing);
      expect(requested, isEmpty);
      await tester.tap(find.text('Show spoiler'.tl));
      await tester.pumpAndSettle();
      expect(textPart('Text fallback'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(requested, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  final fallbackCases =
      <
        ({
          String name,
          Map<String, Object?> raw,
          List<String> urls,
          String? text,
        })
      >[
        (
          name: 'inline and mask on text',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'inline': true,
            'children': [
              {'type': 'text', 'text': 'Both flags text'},
            ],
          },
          urls: const [],
          text: 'Both flags text',
        ),
        (
          name: 'inline and mask on single image',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'inline': true,
            'children': [
              {'type': 'image', 'url': 'https://example.test/both.gif'},
            ],
          },
          urls: const ['https://example.test/both.gif'],
          text: null,
        ),
        (
          name: 'empty children',
          raw: {'type': 'spoiler', 'mask': true, 'children': []},
          urls: const [],
          text: null,
        ),
        (
          name: 'plain text',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'text', 'text': 'Plain text'},
            ],
          },
          urls: const [],
          text: 'Plain text',
        ),
        (
          name: 'blank-only text',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'text', 'text': '  \u200b '},
            ],
          },
          urls: const [],
          text: null,
        ),
        (
          name: 'two images',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'image', 'url': 'https://example.test/a.png'},
              {'type': 'image', 'url': 'https://example.test/b.png'},
            ],
          },
          urls: const [
            'https://example.test/a.png',
            'https://example.test/b.png',
          ],
          text: null,
        ),
        (
          name: 'caption before image',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'text', 'text': 'Caption'},
              {'type': 'image', 'url': 'https://example.test/a.png'},
            ],
          },
          urls: const ['https://example.test/a.png'],
          text: 'Caption',
        ),
        (
          name: 'caption after image',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'image', 'url': 'https://example.test/a.png'},
              {'type': 'text', 'text': 'Caption'},
            ],
          },
          urls: const ['https://example.test/a.png'],
          text: 'Caption',
        ),
        (
          name: 'linked blank text with image',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {
                'type': 'text',
                'text': ' ',
                'link': 'https://example.test/linked',
              },
              {'type': 'image', 'url': 'https://example.test/a.png'},
            ],
          },
          urls: const ['https://example.test/a.png'],
          text: null,
        ),
        (
          name: 'break with image',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'image', 'url': 'https://example.test/a.png'},
              {'type': 'break'},
            ],
          },
          urls: const ['https://example.test/a.png'],
          text: null,
        ),
        (
          name: 'nested spoiler with image',
          raw: {
            'type': 'spoiler',
            'mask': true,
            'children': [
              {'type': 'image', 'url': 'https://example.test/a.png'},
              {
                'type': 'spoiler',
                'children': [
                  {'type': 'text', 'text': 'Inner'},
                ],
              },
            ],
          },
          urls: const ['https://example.test/a.png'],
          text: null,
        ),
      ];

  for (final entry in fallbackCases) {
    testWidgets('mask falls back to a block spoiler: ${entry.name}', (
      tester,
    ) async {
      final requested = <String>[];
      await tester.pumpWidget(comment([entry.raw], requested: requested));
      await tester.pumpAndSettle();
      expect(find.byType(TextButton), findsOneWidget);
      expect(find.text('Show spoiler'.tl), findsOneWidget);
      expect(find.byIcon(Icons.visibility_off_outlined), findsNothing);
      expect(find.byType(Image), findsNothing);
      expect(requested, isEmpty);

      await tester.tap(find.text('Show spoiler'.tl));
      await tester.pumpAndSettle();
      expect(requested, entry.urls);
      if (entry.urls.isNotEmpty) {
        expect(find.byType(Image), findsNWidgets(entry.urls.length));
      }
      if (entry.text != null) {
        expect(textPart(entry.text!), findsOneWidget);
      }

      await tester.tap(find.text('Hide spoiler'.tl));
      await tester.pumpAndSettle();
      expect(find.text('Show spoiler'.tl), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('two masked images in one comment reveal independently', (
    tester,
  ) async {
    final requested = <String>[];
    await tester.pumpWidget(
      comment([
        {
          'type': 'spoiler',
          'mask': true,
          'children': [
            {'type': 'image', 'url': 'https://example.test/same.gif'},
          ],
        },
        {
          'type': 'spoiler',
          'mask': true,
          'children': [
            {'type': 'image', 'url': 'https://example.test/same.gif'},
          ],
        },
      ], requested: requested),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.visibility_off_outlined), findsNWidgets(2));
    expect(find.byType(Image), findsNothing);
    expect(requested, isEmpty);

    await tester.tap(find.byIcon(Icons.visibility_off_outlined).first);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(requested, ['https://example.test/same.gif']);

    await tester.tap(find.byIcon(Icons.visibility_off_outlined));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.visibility_off_outlined), findsNothing);
    expect(find.byType(Image), findsNWidgets(2));
    expect(requested, [
      'https://example.test/same.gif',
      'https://example.test/same.gif',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a fresh CommentBody resets a revealed masked image in place', (
    tester,
  ) async {
    final requested = <String>[];
    final raw = [
      {'type': 'text', 'text': 'Before'},
      {
        'type': 'spoiler',
        'mask': true,
        'children': [
          {'type': 'image', 'url': 'https://example.test/refresh.gif'},
        ],
      },
    ];
    await tester.pumpWidget(comment(raw, requested: requested));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InkWell));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(requested, ['https://example.test/refresh.gif']);

    requested.clear();
    await tester.pumpWidget(comment(raw, requested: requested));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
    expect(find.text('Show spoiler'.tl), findsOneWidget);
    expect(requested, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'paging a comment list resets masked image state without leaking',
    (tester) async {
      final requested = <String>[];
      final key = GlobalKey<_PagedCommentListState>();
      await tester.pumpWidget(
        _PagedCommentList(
          key: key,
          requested: requested,
          pages: [
            [
              {
                'type': 'spoiler',
                'mask': true,
                'children': [
                  {'type': 'image', 'url': 'https://example.test/page1.gif'},
                ],
              },
            ],
            [
              {
                'type': 'spoiler',
                'mask': true,
                'children': [
                  {'type': 'image', 'url': 'https://example.test/page2.gif'},
                ],
              },
            ],
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      expect(requested, isEmpty);
      await tester.tap(find.byIcon(Icons.visibility_off_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(requested, ['https://example.test/page1.gif']);

      key.currentState!.showPage(1);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      expect(requested, ['https://example.test/page1.gif']);
      await tester.tap(find.byIcon(Icons.visibility_off_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(requested, [
        'https://example.test/page1.gif',
        'https://example.test/page2.gif',
      ]);

      key.currentState!.showPage(0);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      expect(find.text('Show spoiler'.tl), findsOneWidget);
      expect(requested, [
        'https://example.test/page1.gif',
        'https://example.test/page2.gif',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}

class _PagedCommentList extends StatefulWidget {
  const _PagedCommentList({
    super.key,
    required this.pages,
    required this.requested,
  });

  final List<List<Object?>> pages;
  final List<String> requested;

  @override
  State<_PagedCommentList> createState() => _PagedCommentListState();
}

class _PagedCommentListState extends State<_PagedCommentList> {
  int _page = 0;
  late final List<CommentBody> _bodies = [
    for (final page in widget.pages) CommentBody.fromSource(page),
  ];

  void showPage(int page) => setState(() => _page = page);

  @override
  Widget build(BuildContext context) {
    final body = _bodies[_page];
    return MaterialApp(
      home: Scaffold(
        body: ListView.builder(
          itemCount: 1,
          itemBuilder: (context, index) => KeyedSubtree(
            key: ObjectKey(body),
            child: CommentContent.source(
              body: body,
              imageProvider: (url) {
                widget.requested.add(url);
                return MemoryImage(_pixel);
              },
            ),
          ),
        ),
      ),
    );
  }
}
