import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/application_update_dialog.dart';
import 'package:venera_next/components/application_update_prompt.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/application_update_reminder.dart';
import 'package:venera_next/foundation/application_update_service.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/network/app_dio.dart';
import 'package:venera_next/network/request_scope.dart';

import '../support/application_update_fixture.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(ready(), isTrue);
}

class _Fixture {
  _Fixture({
    this.notes = '### Added\n- Download updates inside the app.',
    ApplicationUpdateReminder? reminder,
    ApplicationUpdateTarget device = const ApplicationUpdateTarget(
      platform: ApplicationUpdatePlatform.android,
      androidAbis: ['arm64-v8a'],
    ),
    Future<void> Function(ApplicationUpdatePackage, File)? onInstall,
  }) {
    installation = UpdateTestInstallation(
      directory,
      device: device,
      onInstall: onInstall,
    );
    final name = device.platform == ApplicationUpdatePlatform.ios
        ? 'VeneraNext-ios-2.0.0+99.ipa'
        : 'VeneraNext-2.0.0-android-arm64-v8a.apk';
    asset = updateTestAsset(name);
    service = ApplicationUpdateService(
      currentVersion: () => '1.18.6',
      installation: installation,
      reminder: reminder,
      createClient: () =>
          Dio()
            ..httpClientAdapter = UpdateTestAdapter((options) {
              if (options.path.contains('api.github.com')) {
                checks++;
                return ResponseBody.fromString(
                  jsonEncode({
                    'tag_name': 'v2.0.0',
                    'body': notes,
                    'assets': [
                      {
                        'name': asset.name,
                        'size': asset.size,
                        'state': 'uploaded',
                        'digest': 'sha256:${asset.sha256}',
                        'browser_download_url': asset.downloadUrl,
                      },
                    ],
                  }),
                  200,
                  headers: {
                    Headers.contentTypeHeader: ['application/json'],
                  },
                );
              }
              return ResponseBody.fromBytes(
                updateTestBytes,
                200,
                headers: {
                  'content-length': ['${asset.size}'],
                },
              );
            }),
    );
  }

  final String notes;
  final directory = Directory.systemTemp.createTempSync(
    'application-update-dialog-',
  );
  final navigator = GlobalKey<NavigatorState>();
  final captureKey = GlobalKey();
  final scope = RequestScope();
  final prompts = <ApplicationUpdatePrompt>[];
  late ApplicationReleaseAsset asset;
  late UpdateTestInstallation installation;
  late ApplicationUpdateService service;
  late BuildContext context;
  Future<void> Function()? closeDialog;
  int checks = 0;

  ApplicationRelease get release => ApplicationRelease(
    version: '2.0.0',
    tag: 'v2.0.0',
    notes: notes,
    assets: [asset],
  );

  Widget host({
    Brightness brightness = Brightness.light,
    double textScale = 1,
    TargetPlatform platform = TargetPlatform.android,
  }) => RepaintBoundary(
    key: captureKey,
    child: MaterialApp(
      navigatorKey: navigator,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: brightness,
        platform: platform,
        fontFamily: Platform.environment['APP_UPDATE_QA_FONT'] == null
            ? null
            : 'AppUpdateQA',
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: Builder(
        builder: (value) {
          context = value;
          return const Scaffold(body: Center(child: Text('VeneraNext')));
        },
      ),
    ),
  );

  Future<ApplicationUpdateInstallRequest?> show() =>
      navigator.currentState!.push(
        DialogRoute<ApplicationUpdateInstallRequest>(
          context: context,
          builder: (_) => ApplicationUpdateDialog(
            release: release,
            service: service,
            packages: selectApplicationUpdatePackages(
              release,
              installation.device,
            ),
            scope: scope,
            onShown: () {},
            onCloseTask: (task) => closeDialog = task,
          ),
        ),
      );

  Future<void> check({bool silent = false, Duration delay = Duration.zero}) {
    final prompt = ApplicationUpdatePrompt(context: context, service: service);
    prompts.add(prompt);
    return prompt.check(silent: silent, delay: delay);
  }

  Future<void> capture(WidgetTester tester, String name) async {
    final output = Platform.environment['APP_UPDATE_QA_DIRECTORY'];
    if (output == null) return;
    await tester.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(output).create(recursive: true);
        await File(
          '$output/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }

  Future<void> dispose(WidgetTester tester) async {
    scope.cancel();
    final closing = Future.wait<void>([
      for (final prompt in prompts) prompt.closeAndWait(),
      if (closeDialog != null) closeDialog!(),
      service.closeAndWait(),
    ]);
    var closed = false;
    final settled = closing.then((_) => closed = true);
    await tester.pumpWidget(const SizedBox());
    await _waitFor(tester, () => closed);
    await settled;
    scope.dispose();
    await tester.runAsync(() => directory.delete(recursive: true));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Object? previousLanguage;
  setUpAll(() async {
    await AppTranslation.init();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    final font = Platform.environment['APP_UPDATE_QA_FONT'];
    if (font != null) {
      await (FontLoader(
        'AppUpdateQA',
      )..addFont(File(font).readAsBytes().then(ByteData.sublistView))).load();
    }
  });
  setUp(() {
    Log.isMuted = true;
    previousLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
  });
  tearDown(() => appdata.settings['language'] = previousLanguage);

  testWidgets(
    'render the finished update dialog with representative release notes',
    (tester) async {
      appdata.settings['language'] = 'zh-CN';
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = _Fixture();
      const notes =
          '### 新增\n- 支持在应用内下载更新，网络不通时自动切换下载线路。\n- 每次启动检查新版本，每天最多提醒一次。\n- 更新说明默认折叠，展开后可以滚动查看。\n### 修复\n- 完善安装包校验与下载中断后的恢复。';
      final asset = ApplicationReleaseAsset(
        name: 'VeneraNext-1.18.7-android-arm64-v8a.apk',
        size: 24005091,
        version: '1.18.7',
        sha256: '0' * 64,
        downloadUrl:
            'https://github.com/CyrilPeng/Venera-Next/releases/download/v1.18.7/VeneraNext-1.18.7-android-arm64-v8a.apk',
      );
      final release = ApplicationRelease(
        version: '1.18.7',
        tag: 'v1.18.7',
        notes: notes,
        assets: [asset],
      );
      try {
        await tester.pumpWidget(fixture.host());
        final shown = fixture.navigator.currentState!.push(
          DialogRoute<ApplicationUpdateInstallRequest>(
            context: fixture.context,
            builder: (_) => ApplicationUpdateDialog(
              release: release,
              service: fixture.service,
              packages: selectApplicationUpdatePackages(
                release,
                fixture.installation.device,
              ),
              scope: fixture.scope,
              onShown: () {},
              onCloseTask: (task) => fixture.closeDialog = task,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await fixture.capture(tester, 'preview-collapsed');
        await tester.tap(
          find.byKey(const ValueKey('application-update-notes-toggle')),
        );
        await tester.pumpAndSettle();
        await fixture.capture(tester, 'preview-expanded');
        await tester.tap(find.text('Cancel'.tl));
        await tester.pumpAndSettle();
        await shown;
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  for (final locale in AppLanguage.values) {
    final language = locale.preference;
    for (final brightness in Brightness.values) {
      for (final (size, platform) in const [
        (Size(375, 812), TargetPlatform.android),
        (Size(812, 375), TargetPlatform.android),
        (Size(1024, 768), TargetPlatform.windows),
      ]) {
        testWidgets(
          'bounded release notes, fixed actions and Escape: $language $brightness $size',
          (tester) async {
            appdata.settings['language'] = language;
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final fixture = _Fixture(
              notes:
                  '### Added\n${List.generate(80, (index) => '- User-visible feature $index with an explanation.').join('\n')}\n- Last release change',
            );
            try {
              await tester.pumpWidget(
                fixture.host(
                  brightness: brightness,
                  textScale: 2,
                  platform: platform,
                ),
              );
              final shown = fixture.show();
              await tester.pumpAndSettle();
              expect(
                find.text('User-visible feature 0 with an explanation.'),
                findsNothing,
              );
              expect(
                find.text('Download update'.tl).hitTestable(),
                findsOneWidget,
              );
              final scroll = find.descendant(
                of: find.byKey(const ValueKey('application-update-content')),
                matching: find.byType(Scrollable),
              );
              await tester.scrollUntilVisible(
                find.byKey(const ValueKey('application-update-notes-toggle')),
                120,
                scrollable: scroll,
              );
              await tester.pumpAndSettle();
              expect(
                find
                    .byKey(const ValueKey('application-update-notes-toggle'))
                    .hitTestable(),
                findsOneWidget,
              );
              await tester.tap(
                find.byKey(const ValueKey('application-update-notes-toggle')),
              );
              await tester.pumpAndSettle();
              expect(find.byType(Text).evaluate().length, lessThan(80));
              await tester.scrollUntilVisible(
                find.text('Last release change'),
                300,
                scrollable: scroll,
                maxScrolls: 150,
              );
              await tester.pumpAndSettle();
              expect(
                find.text('Last release change').hitTestable(),
                findsOneWidget,
              );
              // Desktop scroll behavior can add a second thumb over the text.
              final track = find.descendant(
                of: find.byType(ApplicationUpdateDialog),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is CustomPaint &&
                      w.foregroundPainter is ScrollbarPainter,
                ),
              );
              expect(track, findsOneWidget);
              final thumb =
                  tester.widget<CustomPaint>(track).foregroundPainter!
                      as ScrollbarPainter;
              final thumbLeft =
                  tester.getRect(track).right -
                  thumb.crossAxisMargin -
                  thumb.thickness;
              expect(
                tester.getRect(find.text('Last release change')).right,
                lessThan(thumbLeft),
              );
              expect(
                find.text('Download update'.tl).hitTestable(),
                findsOneWidget,
              );
              expect(find.text('Cancel'.tl).hitTestable(), findsOneWidget);
              expect(tester.takeException(), isNull);
              if (language == 'zh-CN' && size.width == 375) {
                await fixture.capture(
                  tester,
                  'dialog-${brightness.name}-expanded',
                );
              }
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pumpAndSettle();
              expect(await shown, isNull);
              expect(tester.takeException(), isNull);
            } finally {
              await fixture.dispose(tester);
            }
          },
        );
      }
    }
  }

  testWidgets(
    'an explicitly marked greeting stays visible when notes are collapsed',
    (tester) async {
      const message = 'Happy new year!';
      final fixture = _Fixture(
        notes:
            '<!-- VeneraNext: release greeting\n## v2.0.0 -->\n'
            '# 新年快乐！\n# Happy new year!\n\n### Added\n- Subtitle support\n'
            '## Windows\nDo not display this footer',
      );
      try {
        await tester.pumpWidget(fixture.host());
        final shown = fixture.check();
        await tester.pumpAndSettle();
        expect(find.text('新年快乐！').hitTestable(), findsOneWidget);
        expect(
          tester.widget<Text>(find.text(message)).style?.fontStyle,
          FontStyle.italic,
        );
        expect(find.text('Subtitle support'), findsNothing);
        final toggle = find.byKey(
          const ValueKey('application-update-notes-toggle'),
        );
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(find.text('Subtitle support'), findsOneWidget);
        expect(find.text(message), findsOneWidget);
        expect(find.textContaining('this footer'), findsNothing);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        await tester.tap(find.text('Cancel'.tl));
        await tester.pumpAndSettle();
        await shown;
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'download stays in the app and installation uses the verified package',
    (tester) async {
      final fixture = _Fixture();
      try {
        await tester.pumpWidget(fixture.host());
        final shown = fixture.show();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Download update'.tl));
        await _waitFor(
          tester,
          () => find.text('Download verified'.tl).evaluate().isNotEmpty,
        );
        expect(fixture.installation.installed, isEmpty);
        await tester.tap(find.text('Install update'.tl));
        await _waitFor(
          tester,
          () => find
              .text('Installer opened. Follow the system instructions.'.tl)
              .evaluate()
              .isNotEmpty,
        );
        expect(
          fixture.installation.installed.single.asset.name,
          fixture.asset.name,
        );
        await tester.tap(find.text('Cancel'.tl));
        await tester.pumpAndSettle();
        await shown;
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets('Android permission failure stays visible and can be retried', (
    tester,
  ) async {
    var attempts = 0;
    final fixture = _Fixture(
      onInstall: (_, _) async {
        if (++attempts == 1) {
          throw PlatformException(code: 'installation_permission_denied');
        }
      },
    );
    try {
      await tester.pumpWidget(fixture.host());
      final shown = fixture.show();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download update'.tl));
      await _waitFor(
        tester,
        () => find.text('Install update'.tl).evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Install update'.tl));
      await _waitFor(
        tester,
        () => find
            .textContaining('Allow this app to install updates')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byType(ApplicationUpdateDialog), findsOneWidget);
      await tester.tap(find.text('Install update'.tl));
      await _waitFor(
        tester,
        () => find
            .text('Installer opened. Follow the system instructions.'.tl)
            .evaluate()
            .isNotEmpty,
      );
      expect(attempts, 2);
      await tester.tap(find.text('Cancel'.tl));
      await tester.pumpAndSettle();
      await shown;
    } finally {
      await fixture.dispose(tester);
    }
  });

  testWidgets(
    'IPA is exported with signing guidance and never sent to an installer',
    (tester) async {
      final fixture = _Fixture(
        device: const ApplicationUpdateTarget(
          platform: ApplicationUpdatePlatform.ios,
        ),
      );
      try {
        await tester.pumpWidget(fixture.host());
        final shown = fixture.show();
        await tester.pumpAndSettle();
        expect(find.textContaining('AltStore'), findsOneWidget);
        await tester.tap(find.text('Download update'.tl));
        await _waitFor(
          tester,
          () => find.text('Save installation package'.tl).evaluate().isNotEmpty,
        );
        await tester.tap(find.text('Save installation package'.tl));
        await _waitFor(
          tester,
          () =>
              find.text('Installation package saved'.tl).evaluate().isNotEmpty,
        );
        expect(fixture.installation.installed, isEmpty);
        expect(fixture.installation.exported, hasLength(1));
        await tester.tap(find.text('Cancel'.tl));
        await tester.pumpAndSettle();
        await shown;
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'each startup checks but only the first daily reminder appears; manual checks bypass it',
    (tester) async {
      String? date;
      var writes = 0;
      final reminder = ApplicationUpdateReminder(
        readDate: () => date,
        writeDate: (value) async {
          date = value;
          writes++;
        },
        now: () => DateTime(2026, 12, 2),
      );
      final fixture = _Fixture(reminder: reminder);
      try {
        await tester.pumpWidget(fixture.host());
        final first = fixture.check(silent: true);
        await tester.pumpAndSettle();
        expect(date, '2026-12-02');
        await tester.tap(find.text('Cancel'.tl));
        await tester.pumpAndSettle();
        await first;
        final next = fixture.check(silent: true);
        await tester.pumpAndSettle();
        await next;
        expect(find.byType(ApplicationUpdateDialog), findsNothing);
        expect(fixture.checks, 2);
        final manual = fixture.check();
        await tester.pumpAndSettle();
        expect(find.byType(ApplicationUpdateDialog), findsOneWidget);
        expect(fixture.checks, 3);
        expect(writes, 1);
        await tester.tap(find.text('Cancel'.tl));
        await tester.pumpAndSettle();
        await manual;
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'cancelling the startup display delay consumes no reminder date',
    (tester) async {
      String? date;
      final fixture = _Fixture(
        reminder: ApplicationUpdateReminder(
          readDate: () => date,
          writeDate: (value) async => date = value,
        ),
      );
      try {
        await tester.pumpWidget(fixture.host());
        final pending = fixture.check(
          silent: true,
          delay: const Duration(seconds: 5),
        );
        await tester.pump(const Duration(milliseconds: 100));
        final closing = fixture.prompts.single.closeAndWait();
        await tester.pumpAndSettle();
        await Future.wait([pending, closing]);
        expect(date, isNull);
        expect(find.byType(ApplicationUpdateDialog), findsNothing);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
}
