import 'dart:typed_data';
import 'dart:ui' as ui;

// Retain the SDK facade for compatibility with the original Flutter project.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/widgets/note_image_editor.dart';

const _colors = <Color>[
  Color(0xFFFF0000), // red
  Color(0xFF00FF00), // green
  Color(0xFF0000FF), // blue
  Color(0xFFFFFF00), // yellow
  Color(0xFF00FFFF), // cyan
  Color(0xFFFF00FF), // magenta
  Color(0xFFFFFFFF), // white
  Color(0xFF000000), // black
];
const _fullCrop = Rect.fromLTWH(0, 0, 1, 1);

Future<Uint8List> _fixture({int width = 4, int height = 2}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  for (var row = 0; row < 2; row++) {
    for (var column = 0; column < 4; column++) {
      canvas.drawRect(
        ui.Rect.fromLTWH(
          column * width / 4,
          row * height / 2,
          width / 4,
          height / 2,
        ),
        ui.Paint()
          ..color = _colors[row * 4 + column]
          ..isAntiAlias = false,
      );
    }
  }
  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return Uint8List.fromList(
      data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

Future<({int width, int height, List<int> rgba})> _pixels(
  Uint8List bytes,
) async {
  final codec = await ui.instantiateImageCodec(bytes);
  ui.Image? image;
  try {
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return (
      width: image.width,
      height: image.height,
      rgba: data!.buffer
          .asUint8List(data.offsetInBytes, data.lengthInBytes)
          .toList(),
    );
  } finally {
    image?.dispose();
    codec.dispose();
  }
}

List<int> _expectedPixels(List<int> colorIndices) => [
  for (final index in colorIndices) ...[
    // All fixture colors are opaque and the channel values are exact.
    (_colors[index].toARGB32() >> 16) & 255,
    (_colors[index].toARGB32() >> 8) & 255,
    _colors[index].toARGB32() & 255,
    255,
  ],
];

void _expectRectClose(Rect? actual, Rect expected) {
  expect(actual, isNotNull);
  expect(actual!.left, closeTo(expected.left, 1e-6));
  expect(actual.top, closeTo(expected.top, 1e-6));
  expect(actual.right, closeTo(expected.right, 1e-6));
  expect(actual.bottom, closeTo(expected.bottom, 1e-6));
}

Future<void> _openDialog(
  WidgetTester tester,
  Uint8List bytes,
  void Function(Rect?) onResult, {
  bool expectDecodeFailure = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () async {
                onResult(await showNoteImageCropDialog(context, bytes));
              },
              child: const Text('Open crop'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open crop'));
  await tester.pump();
  // Codec/image work runs on the engine rather than the fake test clock.
  final ready = find.byKey(
    ValueKey(expectDecodeFailure ? 'crop-error' : 'crop-image-bounds'),
  );
  for (var attempt = 0; attempt < 50 && ready.evaluate().isEmpty; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(ready, findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _dragByFractions(
  WidgetTester tester,
  String keyName,
  Offset normalizedTravel, {
  int steps = 3,
}) async {
  final imageRect = tester.getRect(
    find.byKey(const ValueKey('crop-image-bounds')),
  );
  final start = tester.getCenter(find.byKey(ValueKey(keyName)));
  final travel = Offset(
    normalizedTravel.dx * imageRect.width,
    normalizedTravel.dy * imageRect.height,
  );
  final gesture = await tester.startGesture(start);
  for (var step = 1; step <= steps; step++) {
    await gesture.moveTo(start + travel * (step / steps));
    await tester.pump();
  }
  await gesture.up();
  await tester.pump();
}

Future<void> _apply(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('crop-apply')));
  await tester.pumpAndSettle();
  expect(find.text('Crop image'), findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pixel transforms', () {
    test(
      'horizontal flip mirrors every original pixel and preserves input',
      () async {
        final input = await _fixture();
        final original = Uint8List.fromList(input);
        final output = await flipNoteImage(input, horizontal: true);
        final decoded = await _pixels(output);
        expect(decoded.width, 4);
        expect(decoded.height, 2);
        expect(decoded.rgba, _expectedPixels([3, 2, 1, 0, 7, 6, 5, 4]));
        expect(input, original);
        expect(identical(input, output), isFalse);
        expect(output.take(8).toList(), [137, 80, 78, 71, 13, 10, 26, 10]);
      },
    );

    test(
      'vertical flip mirrors rows without reversing their columns',
      () async {
        final input = await _fixture();
        final original = Uint8List.fromList(input);
        final decoded = await _pixels(
          await flipNoteImage(input, horizontal: false),
        );
        expect(decoded.width, 4);
        expect(decoded.height, 2);
        expect(decoded.rgba, _expectedPixels([4, 5, 6, 7, 0, 1, 2, 3]));
        expect(input, original);
      },
    );

    test(
      'crop copies exact source pixels into the expected dimensions',
      () async {
        final input = await _fixture();
        final original = Uint8List.fromList(input);
        final output = await cropNoteImage(
          input,
          const Rect.fromLTRB(0.25, 0, 0.75, 1),
        );
        final decoded = await _pixels(output);
        expect(decoded.width, 2);
        expect(decoded.height, 2);
        expect(decoded.rgba, _expectedPixels([1, 2, 5, 6]));
        expect(input, original);
        expect(identical(input, output), isFalse);
      },
    );

    test('fractional crop edges snap outward rather than resampling', () async {
      final input = await _fixture();
      final decoded = await _pixels(
        await cropNoteImage(input, const Rect.fromLTRB(0.26, 0.01, 0.51, 0.49)),
      );
      expect(decoded.width, 2);
      expect(decoded.height, 1);
      expect(decoded.rgba, _expectedPixels([1, 2]));
    });

    test(
      'tiny crop at the bottom-right still produces one exact pixel',
      () async {
        final input = await _fixture();
        final decoded = await _pixels(
          await cropNoteImage(input, const Rect.fromLTRB(0.999, 0.999, 1, 1)),
        );
        expect(decoded.width, 1);
        expect(decoded.height, 1);
        expect(decoded.rgba, _expectedPixels([7]));
      },
    );

    test('full crop preserves all pixel dimensions and contents', () async {
      final input = await _fixture();
      final decoded = await _pixels(await cropNoteImage(input, _fullCrop));
      expect(decoded.width, 4);
      expect(decoded.height, 2);
      expect(decoded.rgba, _expectedPixels([0, 1, 2, 3, 4, 5, 6, 7]));
    });

    test('invalid crops fail strictly, before trying to decode', () async {
      final invalid = <Rect>[
        Rect.zero,
        const Rect.fromLTRB(-0.01, 0, 1, 1),
        const Rect.fromLTRB(0, -0.01, 1, 1),
        const Rect.fromLTRB(0, 0, 1.01, 1),
        const Rect.fromLTRB(0, 0, 1, 1.01),
        const Rect.fromLTRB(0.5, 0, 0.5, 1),
        const Rect.fromLTRB(0, 0.5, 1, 0.5),
        const Rect.fromLTRB(0.9, 0, 0.1, 1),
        const Rect.fromLTRB(0, 0.9, 1, 0.1),
        const Rect.fromLTRB(double.nan, 0, 1, 1),
        const Rect.fromLTRB(0, double.nan, 1, 1),
        const Rect.fromLTRB(0, 0, double.infinity, 1),
        const Rect.fromLTRB(0, 0, 1, double.negativeInfinity),
      ];
      for (final rect in invalid) {
        await expectLater(
          cropNoteImage(Uint8List(0), rect),
          throwsArgumentError,
        );
      }
    });

    test(
      'undecodable input reports errors for both flips and cropping',
      () async {
        for (final bytes in [
          Uint8List(0),
          Uint8List.fromList([1, 2, 3, 4]),
        ]) {
          await expectLater(
            flipNoteImage(bytes, horizontal: true),
            throwsA(isA<Exception>()),
          );
          await expectLater(
            flipNoteImage(bytes, horizontal: false),
            throwsA(isA<Exception>()),
          );
          await expectLater(
            cropNoteImage(bytes, _fullCrop),
            throwsA(isA<Exception>()),
          );
        }
      },
    );
  });

  group('crop dialog', () {
    testWidgets('Cancel returns null and never modifies the bytes', (
      tester,
    ) async {
      final bytes = (await tester.runAsync(() => _fixture()))!;
      final original = Uint8List.fromList(bytes);
      Rect? result = Rect.zero;
      await _openDialog(tester, bytes, (value) => result = value);
      await _dragByFractions(tester, 'crop-top-left', const Offset(0.2, 0.2));
      expect(result, Rect.zero); // No edit/result before explicit Apply/Cancel.
      expect(bytes, original);
      await tester.tap(find.byKey(const ValueKey('crop-cancel')));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(bytes, original);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Apply returns the initial full selection unchanged', (
      tester,
    ) async {
      final bytes = (await tester.runAsync(() => _fixture()))!;
      final original = Uint8List.fromList(bytes);
      Rect? result;
      await _openDialog(tester, bytes, (value) => result = value);
      await _apply(tester);
      expect(result, _fullCrop);
      expect(bytes, original);
    });

    testWidgets('multi-update corner drag uses start-relative travel once', (
      tester,
    ) async {
      final bytes = (await tester.runAsync(
        () => _fixture(width: 400, height: 200),
      ))!;
      Rect? result;
      await _openDialog(tester, bytes, (value) => result = value);
      await _dragByFractions(
        tester,
        'crop-top-left',
        const Offset(0.25, 0.25),
        steps: 5,
      );
      await _apply(tester);
      _expectRectClose(result, const Rect.fromLTRB(0.25, 0.25, 1, 1));
    });

    testWidgets(
      'bottom-right resize and whole selection movement stay normalized',
      (tester) async {
        final bytes = (await tester.runAsync(
          () => _fixture(width: 400, height: 200),
        ))!;
        Rect? result;
        await _openDialog(tester, bytes, (value) => result = value);
        await _dragByFractions(
          tester,
          'crop-bottom-right',
          const Offset(-0.4, -0.3),
        );
        await _dragByFractions(
          tester,
          'crop-selection',
          const Offset(0.2, 0.1),
        );
        await _apply(tester);
        _expectRectClose(result, const Rect.fromLTRB(0.2, 0.1, 0.8, 0.8));
      },
    );

    testWidgets('top-right and bottom-left resize their own edges', (
      tester,
    ) async {
      final bytes = (await tester.runAsync(
        () => _fixture(width: 400, height: 200),
      ))!;
      Rect? result;
      await _openDialog(tester, bytes, (value) => result = value);
      await _dragByFractions(tester, 'crop-top-right', const Offset(-0.2, 0.2));
      await _dragByFractions(
        tester,
        'crop-bottom-left',
        const Offset(0.1, -0.1),
      );
      await _apply(tester);
      _expectRectClose(result, const Rect.fromLTRB(0.1, 0.2, 0.8, 0.9));
    });

    testWidgets('corner cannot invert or shrink below five percent', (
      tester,
    ) async {
      final bytes = (await tester.runAsync(
        () => _fixture(width: 400, height: 200),
      ))!;
      Rect? result;
      await _openDialog(tester, bytes, (value) => result = value);
      await _dragByFractions(tester, 'crop-top-left', const Offset(1.2, 1.2));
      await _apply(tester);
      _expectRectClose(result, const Rect.fromLTRB(0.95, 0.95, 1, 1));
    });

    testWidgets('Reset restores the full crop after a corner drag', (
      tester,
    ) async {
      final bytes = (await tester.runAsync(() => _fixture()))!;
      Rect? result;
      await _openDialog(tester, bytes, (value) => result = value);
      await _dragByFractions(
        tester,
        'crop-bottom-right',
        const Offset(-0.3, -0.4),
      );
      await tester.tap(find.byKey(const ValueKey('crop-reset')));
      await tester.pump();
      await _apply(tester);
      expect(result, _fullCrop);
    });

    testWidgets(
      'whole selection clamps to image edges without changing its size',
      (tester) async {
        final bytes = (await tester.runAsync(
          () => _fixture(width: 400, height: 200),
        ))!;
        Rect? result;
        await _openDialog(tester, bytes, (value) => result = value);
        await _dragByFractions(
          tester,
          'crop-bottom-right',
          const Offset(-0.4, -0.3),
        );
        await _dragByFractions(tester, 'crop-selection', const Offset(1, 1));
        await _apply(tester);
        _expectRectClose(result, const Rect.fromLTRB(0.4, 0.3, 1, 1));
      },
    );

    for (final layout in [
      (
        name: 'portrait',
        viewport: const Size(360, 780),
        width: 400,
        height: 100,
      ),
      (
        name: 'landscape',
        viewport: const Size(780, 360),
        width: 100,
        height: 400,
      ),
    ]) {
      testWidgets(
        '${layout.name} fits with letterboxing and image-relative drags',
        (tester) async {
          await tester.binding.setSurfaceSize(layout.viewport);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final bytes = (await tester.runAsync(
            () => _fixture(width: layout.width, height: layout.height),
          ))!;
          Rect? result;
          await _openDialog(tester, bytes, (value) => result = value);
          final imageRect = tester.getRect(
            find.byKey(const ValueKey('crop-image-bounds')),
          );
          final viewportRect = tester.getRect(
            find.byKey(const ValueKey('crop-viewport')),
          );
          expect(
            imageRect.width / imageRect.height,
            closeTo(layout.width / layout.height, 1e-6),
          );
          if (layout.name == 'portrait') {
            expect(imageRect.top - viewportRect.top, greaterThan(40));
          } else {
            expect(imageRect.left - viewportRect.left, greaterThan(40));
          }
          expect(viewportRect.contains(imageRect.center), isTrue);
          expect(
            find.byKey(const ValueKey('crop-apply')).hitTestable(),
            findsOneWidget,
          );
          await _dragByFractions(
            tester,
            'crop-top-left',
            const Offset(0.2, 0.3),
          );
          await _apply(tester);
          _expectRectClose(result, const Rect.fromLTRB(0.2, 0.3, 1, 1));
        },
      );
    }

    testWidgets('undecodable preview disables Apply and permits Cancel', (
      tester,
    ) async {
      Rect? result = Rect.zero;
      await _openDialog(
        tester,
        Uint8List.fromList([1, 2, 3]),
        (value) => result = value,
        expectDecodeFailure: true,
      );
      final apply = tester.widget<FilledButton>(
        find.byKey(const ValueKey('crop-apply')),
      );
      expect(apply.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('crop-cancel')));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dismissal outside the dialog returns null', (tester) async {
      final bytes = (await tester.runAsync(() => _fixture()))!;
      Rect? result = Rect.zero;
      await _openDialog(tester, bytes, (value) => result = value);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.text('Crop image'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
