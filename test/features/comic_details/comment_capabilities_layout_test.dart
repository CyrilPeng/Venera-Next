import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/window_selection_task.dart';
import 'package:venera_next/features/comic_details/comments_page.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/reader/chapter_comments.dart';
import 'package:venera_next/features/reader/comments_controller.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/foundation/selection_operation.dart';
import 'package:venera_next/foundation/translations.dart';

import '../../support/ui_regression_capture.dart';

class _Source extends Fake implements ComicSource {
  @override
  String get key => 'layout';
  @override
  int get accountRevision => 0;
  @override
  LikeCommentFunc? get likeCommentFunc => null;
  @override
  VoteCommentFunc? get voteCommentFunc => null;
  final rows = [
    Comment.fromJson({
      'id': 'one',
      'userName': 'Reader',
      'content': 'Source comment. ' * 12,
      'actions': [
        {
          'id': 'delete',
          'label': 'A longer comment action label provided by this source',
          'confirmation': 'A source-provided confirmation. ' * 12,
        },
      ],
    }),
  ];
  @override
  CommentsLoader get commentsLoader =>
      (_, _, _, _) async => Res(rows, subData: 1);
  @override
  SendCommentFunc get sendCommentFunc =>
      (_, _, _, _) async => const Res(true);
  @override
  late final SourceCommentCapabilities commentCapabilities =
      SourceCommentCapabilities(
        spoiler: const CommentSpoilerOption(),
        send: (_, _, _, _, _) async => const Res(true),
        act: (_, _, _, _) async => const Res(CommentActionResult(remove: true)),
      );
  ReaderChapterCommentsRequest request() => ReaderChapterCommentsRequest(
    identity: this,
    sourceKey: key,
    comicTitle: 'Book',
    chapterTitle: 'Chapter title',
    isCurrent: () => true,
    load: (_, _) async => Res(rows, subData: 1),
    send: (_, _) async => const Res(true),
    spoiler: commentCapabilities.spoiler,
    sendWithOptions: (_, _, _) async => const Res(true),
    act: (_, _) async => const Res(CommentActionResult(remove: true)),
  );
}

void main() {
  setUpAll(() async {
    await AppTranslation.init();
    await loadUiRegressionFonts();
  });
  setUp(() {
    final language = appdata.settings['language'],
        words = appdata.settings['blockedCommentWords'],
        muted = Log.isMuted;
    Log.isMuted = true;
    appdata.settings['blockedCommentWords'] = [];
    addTearDown(() {
      appdata.settings['language'] = language;
      appdata.settings['blockedCommentWords'] = words;
      Log.isMuted = muted;
    });
  });
  for (final kind in ['comic', 'chapter', 'embedded']) {
    for (final language in AppLanguage.values) {
      for (final scenario in [
        (size: const Size(375, 667), scale: 2.0, dark: false, keyboard: 0.0),
        (size: const Size(812, 375), scale: 3.2, dark: true, keyboard: 100.0),
        (size: const Size(1200, 800), scale: 1.2, dark: false, keyboard: 0.0),
      ]) {
        testWidgets(
          'optional comments layout $kind ${language.preference} $scenario',
          (tester) async {
            appdata.settings['language'] = language.preference;
            tester.view.physicalSize = scenario.size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final source = _Source(),
                work = ImageWork(),
                registry = SelectionTaskRegistry(),
                boundary = GlobalKey();
            final page = switch (kind) {
              'comic' => CommentsPage(
                source: source,
                data: ComicDetails.fromJson({
                  'comicId': 'book',
                  'title': 'Book',
                  'sourceKey': source.key,
                  'cover': '',
                  'tags': {},
                }),
              ),
              'chapter' => ChapterCommentsPage(
                request: source.request(),
                work: work,
              ),
              _ => EmbeddedChapterCommentsPage(
                request: source.request(),
                work: work,
                onExit: () async {},
              ),
            };
            final semantics = tester.ensureSemantics();
            try {
              await tester.pumpWidget(
                MaterialApp(
                  locale: appLocale,
                  supportedLocales: AppLanguage.supportedLocales,
                  localizationsDelegates: const [
                    GlobalMaterialLocalizations.delegate,
                    GlobalWidgetsLocalizations.delegate,
                    GlobalCupertinoLocalizations.delegate,
                  ],
                  theme: ThemeData(
                    fontFamily: uiRegressionFont,
                    brightness: scenario.dark
                        ? Brightness.dark
                        : Brightness.light,
                  ),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(scenario.scale),
                      disableAnimations: true,
                      padding: const EdgeInsets.only(top: 24, bottom: 20),
                      viewPadding: const EdgeInsets.only(top: 24, bottom: 20),
                      viewInsets: EdgeInsets.only(bottom: scenario.keyboard),
                    ),
                    child: SelectionTasksScope(
                      registry: registry,
                      child: RepaintBoundary(key: boundary, child: child!),
                    ),
                  ),
                  home: Scaffold(resizeToAvoidBottomInset: false, body: page),
                ),
              );
              await tester.pumpAndSettle();
              expect(find.text('Post as spoiler'.tl), findsOneWidget);
              expect(
                tester
                    .widget<CheckboxListTile>(
                      find.byKey(const ValueKey('comment-spoiler-option')),
                    )
                    .value,
                isFalse,
              );
              await tester.ensureVisible(find.byTooltip('Send'.tl));
              await tester.pumpAndSettle();
              expect(
                tester.getSize(find.byTooltip('Send'.tl)).height,
                greaterThanOrEqualTo(48),
              );
              await tester.enterText(find.byType(TextField), 'Draft');
              await tester.pumpAndSettle();
              expect(
                tester.getRect(find.byType(TextField)).bottom,
                lessThanOrEqualTo(scenario.size.height - scenario.keyboard),
              );
              await tester.ensureVisible(find.byTooltip('Comment actions'.tl));
              await tester.pumpAndSettle();
              expect(
                tester.getSize(find.byTooltip('Comment actions'.tl)).width,
                greaterThanOrEqualTo(48),
              );
              await captureUiRegression(
                tester,
                boundary,
                'comments-$kind-${language.preference}-${scenario.size.width.toInt()}',
              );
              await tester.tap(find.byTooltip('Comment actions'.tl));
              await tester.pumpAndSettle();
              await tester.tap(
                find.text(
                  'A longer comment action label provided by this source',
                ),
              );
              await tester.pumpAndSettle();
              expect(find.byType(AlertDialog), findsOneWidget);
              await captureUiRegression(
                tester,
                boundary,
                'comments-$kind-${language.preference}-${scenario.size.width.toInt()}-confirmation',
              );
              await tester.tap(find.text('Cancel'.tl));
              await tester.pumpAndSettle();
              expect(find.byType(AlertDialog), findsNothing);
              expect(tester.takeException(), isNull);
            } finally {
              semantics.dispose();
              await tester.pumpWidget(const SizedBox());
              await registry.closeAndWait();
              await work.dispose();
            }
          },
        );
      }
    }
  }
}
