import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/structured_comment_content.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/comment_body.dart';
import 'package:venera_next/foundation/translations.dart';

Widget host(
  List<Map<String, Object?>> raw, {
  String? spoilerLabel,
  String? expandedSpoilerLabel,
  TextScaler? textScaler,
}) => MaterialApp(
  locale: appLocale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  builder: textScaler == null
      ? null
      : (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: child!,
        ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: StructuredCommentContent(
        blocks: CommentBody.fromSource(raw).blocks,
        spoilerLabel: spoilerLabel,
        expandedSpoilerLabel: expandedSpoilerLabel,
      ),
    ),
  ),
);

List<TextSpan> paragraphSpans(WidgetTester tester) {
  final rich = tester.widget<RichText>(
    find.descendant(
      of: find.byType(SelectionArea),
      matching: find.byType(RichText),
    ),
  );
  return (rich.text as TextSpan).children!.cast<TextSpan>();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  Object? oldLanguage;
  setUp(() {
    oldLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
  });
  tearDown(() => appdata.settings['language'] = oldLanguage);

  testWidgets(
    'inline spoilers keep true text, hide by range and reveal on tap',
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
    (tester) async {
      final raw = <Map<String, Object?>>[
        {'type': 'text', 'text': '前 '},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': '主角的老师'},
          ],
        },
        {'type': 'text', 'text': ' 中 '},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': 'Dr. Wily 👨‍👩‍👧‍👦❤️'},
          ],
        },
        {'type': 'text', 'text': ' 后'},
      ];
      await tester.pumpWidget(host(raw));
      expect(find.byType(SelectionArea), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
      final richFinder = find.descendant(
        of: find.byType(SelectionArea),
        matching: find.byType(RichText),
      );
      final sizeBefore = tester.getSize(richFinder);
      var spans = paragraphSpans(tester);
      expect(spans[1].text, '主角的老师');
      expect(spans[1].semanticsLabel, 'Show spoiler'.tl);
      expect(spans[1].recognizer, isA<TapGestureRecognizer>());
      expect(spans[3].text, contains('Dr. Wily'));
      expect(spans[3].semanticsLabel, 'Show spoiler'.tl);

      (spans[1].recognizer as TapGestureRecognizer).onTap!();
      await tester.pump();
      spans = paragraphSpans(tester);
      expect(spans[1].text, '主角的老师');
      expect(spans[1].semanticsLabel, isNull);
      expect(spans[1].recognizer, isNull);
      expect(spans[3].semanticsLabel, 'Show spoiler'.tl);
      // 揭开为纯重绘：共享同一真字排版，尺寸/行数不变
      expect(tester.getSize(richFinder), sizeBefore);

      (spans[3].recognizer as TapGestureRecognizer).onTap!();
      await tester.pump();
      spans = paragraphSpans(tester);
      expect(spans[3].semanticsLabel, isNull);
      expect(tester.getSize(richFinder), sizeBefore);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('same wording spoilers reveal independently (identity sets)', (
    tester,
  ) async {
    final raw = <Map<String, Object?>>[
      {'type': 'text', 'text': '前面猜是 '},
      {
        'type': 'spoiler',
        'inline': true,
        'children': [
          {'type': 'text', 'text': '老师'},
        ],
      },
      {'type': 'text', 'text': '，最后真是 '},
      {
        'type': 'spoiler',
        'inline': true,
        'children': [
          {'type': 'text', 'text': '老师'},
        ],
      },
    ];
    await tester.pumpWidget(host(raw));
    var spans = paragraphSpans(tester);
    expect(spans[1].recognizer, isNotNull);
    expect(spans[3].recognizer, isNotNull);
    (spans[1].recognizer as TapGestureRecognizer).onTap!();
    await tester.pump();
    spans = paragraphSpans(tester);
    expect(spans[1].semanticsLabel, isNull);
    expect(spans[3].semanticsLabel, 'Show spoiler'.tl);
    expect(tester.takeException(), isNull);
  });

  testWidgets('non-eligible inline payload falls back to block spoiler cards', (
    tester,
  ) async {
    final raw = <Map<String, Object?>>[
      {
        'type': 'spoiler',
        'inline': true,
        'children': [
          {'type': 'text', 'text': '带链接的剧透', 'link': 'https://example.test/x'},
        ],
      },
      {
        'type': 'spoiler',
        'inline': true,
        'children': [
          {'type': 'text', 'text': '换行文本'},
          {'type': 'break'},
          {'type': 'text', 'text': '第二行'},
        ],
      },
      {
        'type': 'spoiler',
        'inline': true,
        'children': [
          {'type': 'text', 'text': '硬\n换行'},
        ],
      },
      {
        'type': 'spoiler',
        'inline': true,
        'children': [
          {'type': 'text', 'text': '行\u2028分隔'},
        ],
      },
    ];
    await tester.pumpWidget(host(raw));
    expect(find.byType(TextButton), findsNWidgets(4));
    expect(find.text('Show spoiler'.tl), findsNWidgets(4));
    expect(find.byType(SelectionArea), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'collapsed label precedence: block label > source label > default',
    (tester) async {
      final raw = <Map<String, Object?>>[
        {
          'type': 'spoiler',
          'inline': true,
          'label': '块级自定义文案',
          'children': [
            {'type': 'text', 'text': 'A'},
          ],
        },
        {'type': 'text', 'text': ' '},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': 'B'},
          ],
        },
      ];
      await tester.pumpWidget(
        host(raw, spoilerLabel: '源级展开文案', expandedSpoilerLabel: '源级收起文案'),
      );
      final spans = paragraphSpans(tester);
      expect(spans[0].semanticsLabel, '块级自定义文案');
      expect(spans[2].semanticsLabel, '源级展开文案');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'block spoiler expanded content keeps source labels for nested inline',
    (tester) async {
      final raw = <Map<String, Object?>>[
        {
          'type': 'spoiler',
          'children': [
            {'type': 'text', 'text': '外层 '},
            {
              'type': 'spoiler',
              'inline': true,
              'children': [
                {'type': 'text', 'text': '内层短词'},
              ],
            },
          ],
        },
      ];
      await tester.pumpWidget(host(raw, spoilerLabel: '源级展开文案'));
      await tester.tap(find.text('源级展开文案'));
      await tester.pumpAndSettle();
      final spans = paragraphSpans(tester);
      final hidden = spans.firstWhere((s) => s.semanticsLabel != null);
      expect(hidden.semanticsLabel, '源级展开文案');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'blank labels fall back to default and semantics hide the text',
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final raw = <Map<String, Object?>>[
          {'type': 'text', 'text': '普通 '},
          {
            'type': 'spoiler',
            'inline': true,
            'children': [
              {'type': 'text', 'text': '机密内容'},
            ],
          },
        ];
        // 源级文案为纯空白（绕过解析器直接注入组件）→ trim 兜底回默认文案
        await tester.pumpWidget(host(raw, spoilerLabel: '   '));
        final spans = paragraphSpans(tester);
        expect(spans[1].semanticsLabel, 'Show spoiler'.tl);

        List<SemanticsNode> collect(SemanticsNode root) {
          final out = <SemanticsNode>[root];
          root.visitChildren((child) {
            out.addAll(collect(child));
            return true;
          });
          return out;
        }

        String semanticsText(List<SemanticsNode> nodes) =>
            nodes.map((n) => '${n.label} ${n.value}').join('\n');

        final richFinder = find.descendant(
          of: find.byType(SelectionArea),
          matching: find.byType(RichText),
        );
        // 父节点 label 恒为空串（子 TextSpan 带 recognizer 会拆出子语义节点），
        // 必须遍历整棵语义子树断言。
        var nodes = collect(tester.getSemantics(richFinder));
        final before = semanticsText(nodes);
        expect(before, isNot(contains('机密内容')));
        expect(before, contains('Show spoiler'.tl));
        expect(
          nodes.any(
            (n) =>
                n.label.contains('Show spoiler'.tl) &&
                n.getSemanticsData().hasAction(SemanticsAction.tap),
          ),
          isTrue,
        );

        tester.semantics.tap(find.semantics.byLabel('Show spoiler'.tl));
        await tester.pump();
        final revealed = paragraphSpans(tester);
        expect(revealed[1].semanticsLabel, isNull);
        nodes = collect(tester.getSemantics(richFinder));
        final after = semanticsText(nodes);
        expect(after, contains('机密内容'));
        expect(after, isNot(contains('Show spoiler'.tl)));
      } finally {
        semantics.dispose();
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'selection copy masks hidden spoilers and keeps revealed text',
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
    (tester) async {
      final raw = <Map<String, Object?>>[
        {'type': 'text', 'text': '前 '},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': '主角的老师'},
          ],
        },
        {'type': 'text', 'text': ' 中'},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': 'Dr. Wily 👨‍👩‍👧‍👦❤️'},
          ],
        },
        {'type': 'break'},
        {'type': 'text', 'text': '后'},
      ];
      await tester.pumpWidget(host(raw));

      MultiSelectableSelectionContainerDelegate delegate() {
        final containers = tester
            .widgetList<SelectionContainer>(find.byType(SelectionContainer))
            .where(
              (c) => c.delegate.runtimeType.toString().contains('Redacting'),
            )
            .toList();
        return containers.single.delegate
            as MultiSelectableSelectionContainerDelegate;
      }

      Selectable selectable() => delegate().selectables.single;

      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(SelectionArea),
          matching: find.byType(RichText),
        ),
      );
      Offset caret(int offset) => paragraph.localToGlobal(
        paragraph.getOffsetForCaret(TextPosition(offset: offset), Rect.zero) +
            Offset(0, paragraph.size.height / 2),
      );

      // ① 只选中未揭开遮罩内部的 3 个字（'角的老'）→ 3 个 █
      selectable().dispatchSelectionEvent(
        SelectionEdgeUpdateEvent.forStart(globalPosition: caret(3)),
      );
      selectable().dispatchSelectionEvent(
        SelectionEdgeUpdateEvent.forEnd(globalPosition: caret(6)),
      );
      expect(delegate().getSelectedContent()?.plainText, '███');

      // ② 全选：两处未揭开按字素长度变 █（5 / 11），换行与普通文字保留
      selectable().dispatchSelectionEvent(const SelectAllSelectionEvent());
      expect(
        delegate().getSelectedContent()?.plainText,
        '前 █████ 中███████████\n后',
      );

      // ③ 揭开第一处后再全选：第一处为原文，第二处仍 11 个 █
      final spans = paragraphSpans(tester);
      (spans[1].recognizer as TapGestureRecognizer).onTap!();
      await tester.pump();
      selectable().dispatchSelectionEvent(const SelectAllSelectionEvent());
      expect(
        delegate().getSelectedContent()?.plainText,
        '前 主角的老师 中███████████\n后',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('copy action masks text after an emoji, link, and line break', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final copied = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      host([
        {'type': 'text', 'text': '🎟️', 'link': 'https://example.test/'},
        {'type': 'break'},
        {'type': 'text', 'text': '结局：'},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': '意外'},
            {'type': 'text', 'text': '重逢'},
          ],
        },
        {'type': 'text', 'text': '。'},
      ]),
    );
    final context = tester.element(
      find.descendant(
        of: find.byType(SelectionArea),
        matching: find.byType(RichText),
      ),
    );
    Actions.invoke(
      context,
      const SelectAllTextIntent(SelectionChangedCause.keyboard),
    );
    await tester.pump();
    Actions.invoke(context, CopySelectionTextIntent.copy);
    await tester.pump();
    expect(copied, ['🎟️\n结局：████。']);
  });

  testWidgets('replacing blocks without keys resets revealed spoilers', (
    tester,
  ) async {
    List<Map<String, Object?>> make(String word) => [
      {'type': 'text', 'text': '前 '},
      {
        'type': 'spoiler',
        'inline': true,
        'children': [
          {'type': 'text', 'text': word},
        ],
      },
      {'type': 'text', 'text': ' 后'},
    ];
    await tester.pumpWidget(host(make('旧词')));
    var spans = paragraphSpans(tester);
    expect(spans[1].semanticsLabel, isNotNull);
    (spans[1].recognizer as TapGestureRecognizer).onTap!();
    await tester.pump();
    expect(paragraphSpans(tester)[1].semanticsLabel, isNull);

    // 同槽位无 Key 替换（模拟刷新/列表复用）
    await tester.pumpWidget(host(make('新词')));
    spans = paragraphSpans(tester);
    expect(spans[1].text, '新词');
    expect(spans[1].semanticsLabel, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'large text scaler keeps multiline geometry stable across reveal',
    (tester) async {
      final raw = <Map<String, Object?>>[
        {'type': 'text', 'text': '大字号 '},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': '主角的老师'},
          ],
        },
        {'type': 'text', 'text': ' 与 '},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': 'Dr. Wily 👨‍👩‍👧‍👦❤️'},
          ],
        },
        {'type': 'text', 'text': ' 以及后续用来触发软折行的较长普通文本内容，并继续补充到确定会跨多行显示为止。'},
      ];
      await tester.pumpWidget(
        host(raw, textScaler: const TextScaler.linear(2.0)),
      );
      final richFinder = find.descendant(
        of: find.byType(SelectionArea),
        matching: find.byType(RichText),
      );
      final rich = tester.widget<RichText>(richFinder);
      expect(rich.textScaler, const TextScaler.linear(2.0));

      final paragraph = tester.renderObject<RenderParagraph>(richFinder);
      final plainLength = rich.text
          .toPlainText(includeSemanticsLabels: false)
          .length;
      List<(double, double, double, double)> lineBoxes() => paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: plainLength),
          )
          .map((b) => (b.left, b.top, b.right, b.bottom))
          .toList();

      final sizeBefore = tester.getSize(richFinder);
      final boxesBefore = lineBoxes();
      // 行框 top 不重复计数 = 实际折出的行数，确保大字号确实跨多行
      expect(boxesBefore.map((b) => b.$2).toSet().length, greaterThan(1));
      var spans = paragraphSpans(tester);
      expect(spans[1].recognizer, isA<TapGestureRecognizer>());
      expect(spans[3].recognizer, isA<TapGestureRecognizer>());

      (spans[1].recognizer as TapGestureRecognizer).onTap!();
      await tester.pump();
      spans = paragraphSpans(tester);
      expect(spans[1].semanticsLabel, isNull);
      expect(tester.getSize(richFinder), sizeBefore);
      expect(lineBoxes(), boxesBefore);

      (spans[3].recognizer as TapGestureRecognizer).onTap!();
      await tester.pump();
      spans = paragraphSpans(tester);
      expect(spans[3].semanticsLabel, isNull);
      expect(tester.getSize(richFinder), sizeBefore);
      expect(lineBoxes(), boxesBefore);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'selection start boundary: offset 0 keeps the first char, offset 1 drops it',
    (tester) async {
      final raw = <Map<String, Object?>>[
        {'type': 'text', 'text': '第 18 话里'},
        {
          'type': 'spoiler',
          'inline': true,
          'children': [
            {'type': 'text', 'text': '男主右眼的伤'},
          ],
        },
        {'type': 'text', 'text': '。'},
      ];
      await tester.pumpWidget(host(raw));
      MultiSelectableSelectionContainerDelegate delegate() =>
          tester
                  .widgetList<SelectionContainer>(
                    find.byType(SelectionContainer),
                  )
                  .where(
                    (c) =>
                        c.delegate.runtimeType.toString().contains('Redacting'),
                  )
                  .single
                  .delegate
              as MultiSelectableSelectionContainerDelegate;
      Selectable selectable() => delegate().selectables.single;
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(SelectionArea),
          matching: find.byType(RichText),
        ),
      );
      Offset caret(int offset) => paragraph.localToGlobal(
        paragraph.getOffsetForCaret(TextPosition(offset: offset), Rect.zero) +
            Offset(0, paragraph.size.height / 2),
      );
      final plainLength = paragraph.text
          .toPlainText(includeSemanticsLabels: false)
          .length;
      final firstCharBox = paragraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          )
          .first;
      final secondCharBox = paragraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 1, extentOffset: 2),
          )
          .first;
      expect(firstCharBox.left, lessThan(secondCharBox.left));
      expect(firstCharBox.right, lessThanOrEqualTo(secondCharBox.left + 0.5));

      // 起笔在首字中点左侧 → 吸附到 offset 0，复制保留首字，遮罩仍脱敏
      selectable().dispatchSelectionEvent(
        SelectionEdgeUpdateEvent.forStart(globalPosition: caret(0)),
      );
      selectable().dispatchSelectionEvent(
        SelectionEdgeUpdateEvent.forEnd(globalPosition: caret(plainLength)),
      );
      expect(selectable().getSelection()!.startOffset, 0);
      expect(delegate().getSelectedContent()?.plainText, '第 18 话里██████。');

      // 起笔在首字中点右侧 → 吸附到 offset 1，复制从首字后的空格开始
      selectable().dispatchSelectionEvent(
        SelectionEdgeUpdateEvent.forStart(globalPosition: caret(1)),
      );
      selectable().dispatchSelectionEvent(
        SelectionEdgeUpdateEvent.forEnd(globalPosition: caret(plainLength)),
      );
      expect(selectable().getSelection()!.startOffset, 1);
      expect(delegate().getSelectedContent()?.plainText, ' 18 话里██████。');
      expect(tester.takeException(), isNull);
    },
  );
}
