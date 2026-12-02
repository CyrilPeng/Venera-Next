import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:venera_next/features/reader/border_crop_dialog.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/display_image_provider.dart';
import 'package:venera_next/foundation/image_provider/reader_image.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/reader_border_crop.dart';
import 'package:venera_next/foundation/reader_settings.dart';

img.Image _page({
  int width = 100,
  int height = 160,
  int left = 10,
  int right = 12,
}) {
  final page = img.Image(width: width, height: height, numChannels: 4);
  img.fill(page, color: img.ColorRgba8(255, 255, 255, 255));
  img.fillRect(
    page,
    x1: left,
    y1: 0,
    x2: width - right - 1,
    y2: height - 1,
    color: img.ColorRgba8(32, 64, 96, 255),
  );
  return page;
}

class _Provider extends ReaderImageProvider {
  _Provider(img.Image page)
    : bytes = img.encodePng(page),
      super('crop-${_next++}', null, 'comic', 'chapter', 1);
  static int _next = 0;
  final Uint8List bytes;
  int loads = 0;
  @override
  Future<Uint8List> load(chunkEvents, checkStop) async {
    loads++;
    checkStop();
    return bytes;
  }
}

Future<void> _waitUntil(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(ready(), isTrue);
  await tester.pump();
}

Future<img.Image> _snapshot(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final result = await tester.runAsync(() async {
    final frame = await boundary.toImage(pixelRatio: 1);
    try {
      final data = (await frame.toByteData(format: ui.ImageByteFormat.png))!;
      return img.decodePng(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      )!;
    } finally {
      frame.dispose();
    }
  });
  return result!;
}

Widget _view(
  ImageProvider provider,
  GlobalKey repaint, {
  bool split = false,
  bool invert = false,
  bool dimensions = false,
  ReaderBorderInsets? manual,
}) => MaterialApp(
  home: Center(
    child: SizedBox(
      width: 164,
      child: RepaintBoundary(
        key: repaint,
        child: ComicImage(
          image: provider,
          width: double.infinity,
          manualBorderCrop: manual,
          splitWideImage: split,
          splitWideImageInvert: invert,
          showImageDimensions: dimensions,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.none,
        ),
      ),
    ),
  ),
);

void _cleanup(WidgetTester tester, ImageWork work) {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    var closed = false;
    final closing = work.dispose().then((_) => closed = true);
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await tester.pump();
    await _waitUntil(tester, () => closed);
    await closing;
    ComicImage.clear();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'legacy auto crop stays off while saved manual insets are preserved',
    () {
      const legacy = {'enabled': true, 'cropWhiteBorders': true};
      ReaderBorderCrop resolve([Map<String, Object>? saved]) =>
          ReaderSettings.resolve(
            global: legacy,
            device: legacy,
            comic: {...legacy, ReaderBorderCrop.overrideKey: ?saved},
          ).borderCrop;
      expect(resolve().mode, ReaderBorderCropMode.off);
      final manual = ReaderBorderCrop.manual(0.08, 0.19);
      final restored = resolve(manual.toStorage());
      expect(restored.mode, ReaderBorderCropMode.manual);
      expect(restored.left, 0.08);
      expect(restored.right, 0.19);
      expect(restored.insetsForPage(2), restored.insetsForPage(1));
      final retired = resolve({...manual.toStorage(), 'mode': 'automatic'});
      expect(retired.mode, ReaderBorderCropMode.off);
      expect(retired.left, 0.08);
      expect(retired.right, 0.19);
    },
  );

  test('alternate crop persists the selected page parity when disabled', () {
    final manual = ReaderBorderCrop.manual(
      0.08,
      0.02,
      swapSidesOn: ReaderBorderCropAlternation.odd,
    );
    final off = manual.withMode(ReaderBorderCropMode.off);
    final restored = ReaderBorderCrop.fromStorage(off.toStorage())!;
    expect(restored.mode, ReaderBorderCropMode.off);
    final again = restored.withMode(ReaderBorderCropMode.manual);
    expect(again.insetsForPage(1), (left: 0.02, right: 0.08));
    expect(again.insetsForPage(2), (left: 0.08, right: 0.02));
    expect(again.insetsForPage(3), (left: 0.02, right: 0.08));
    expect(again.insetsForPage(4), (left: 0.08, right: 0.02));
  });

  testWidgets(
    'large-text landscape crop preview can reset and save both edges',
    (tester) async {
      tester.view.physicalSize = const Size(760, 380);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final image = MemoryImage(img.encodePng(_page()));
      ReaderBorderCrop? saved;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: const TextScaler.linear(2),
            ),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = await showReaderBorderCropDialog(
                    context,
                    ReaderBorderCrop.manual(0.1, 0.2),
                    (page: 1, pageCount: 2, image: (_) => image),
                  );
                },
                child: const Text('Open preview'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open preview'));
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsNWidgets(2));
      final swap = find.widgetWithText(
        SwitchListTile,
        'Swap crop sides every other page',
      );
      expect(tester.getSize(swap).height, greaterThanOrEqualTo(48));
      expect(find.text('Page 1 / 2'), findsOneWidget);
      await tester.tap(find.text('Restore full page'));
      await tester.pump();
      expect(
        tester
            .widgetList<Slider>(find.byType(Slider))
            .map((slider) => slider.value),
        [0, 0],
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(saved?.mode, ReaderBorderCropMode.manual);
      expect(saved?.left, 0);
      expect(saved?.right, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cropped geometry and pixels restore without another download or changed original',
    (tester) async {
      final source = _Provider(_page());
      final original = Uint8List.fromList(source.bytes);
      final work = ImageWork();
      final crop = ReaderBorderCrop.manual(0.08, 0.10).insetsForPage(1);
      final display = ReaderDisplayImageProvider(source, work);
      final repaint = GlobalKey();
      _cleanup(tester, work);
      await tester.pumpWidget(
        _view(display, repaint, manual: crop, dimensions: true),
      );
      await _waitUntil(
        tester,
        () =>
            find.text('100 × 160').evaluate().isNotEmpty &&
            (tester.getSize(find.byKey(repaint)).height - 320).abs() < 0.01,
      );
      expect(source.loads, 1);
      expect(find.text('82 × 160'), findsNothing);
      await tester.pumpWidget(_view(display, repaint, manual: crop));
      final cropped = await _snapshot(tester, repaint);
      expect(cropped.getPixel(0, 100).r, 255);
      expect(cropped.getPixel(8, 100).r, 32);
      await tester.pumpWidget(_view(display, repaint));
      expect(tester.getSize(find.byKey(repaint)).height, closeTo(262.4, 0.01));
      final full = await _snapshot(tester, repaint);
      expect(full.getPixel(8, 100).r, 255);
      expect(full.getPixel(20, 100).r, 32);
      await tester.pumpWidget(_view(display, repaint, manual: crop));
      await _waitUntil(
        tester,
        () => (tester.getSize(find.byKey(repaint)).height - 320).abs() < 0.01,
      );
      expect(source.loads, 1);
      expect(source.bytes, orderedEquals(original));
      expect(
        PaintingBinding.instance.imageCache.statusForKey(source).keepAlive,
        isTrue,
      );
    },
  );

  testWidgets(
    'cropping preserves a spread center, split order and invert order',
    (tester) async {
      final page = _page(width: 200, height: 80, left: 20, right: 40);
      img.fillRect(
        page,
        x1: 20,
        y1: 0,
        x2: 99,
        y2: 79,
        color: img.ColorRgba8(220, 0, 0, 255),
      );
      img.fillRect(
        page,
        x1: 100,
        y1: 0,
        x2: 159,
        y2: 79,
        color: img.ColorRgba8(0, 0, 220, 255),
      );
      final source = _Provider(page);
      final work = ImageWork();
      final crop = ReaderBorderCrop.manual(
        0.2,
        0.1,
        swapSidesOn: ReaderBorderCropAlternation.even,
      ).insetsForPage(2);
      final display = ReaderDisplayImageProvider(source, work);
      final repaint = GlobalKey();
      _cleanup(tester, work);
      await tester.pumpWidget(
        _view(display, repaint, split: true, manual: crop),
      );
      await _waitUntil(
        tester,
        () => (tester.getSize(find.byKey(repaint)).height - 328).abs() < 0.01,
      );
      final normal = await _snapshot(tester, repaint);
      expect(normal.getPixel(21, 80).b, 220);
      expect(normal.getPixel(21, 80).r, 0);
      expect(normal.getPixel(3, 240).r, 220);
      expect(normal.getPixel(3, 240).b, 0);
      await tester.pumpWidget(
        _view(display, repaint, split: true, invert: true, manual: crop),
      );
      final inverted = await _snapshot(tester, repaint);
      expect(inverted.getPixel(3, 80).r, 220);
      expect(inverted.getPixel(21, 240).b, 220);
    },
  );
}
