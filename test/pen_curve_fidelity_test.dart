import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
// Match production's retained SDK facade.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/models/canvas_transform.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/widgets/ink_render_cache.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

// These tests start AFTER native delivery. They cannot reproduce Android
// MotionEvent history loss, measure hardware latency, or validate an S Pen.
// Samples are deliberately >0.25 screen pixels apart: production's fixed
// screen-jitter filter is allowed, but page-space/history-dependent thinning
// must not remove these delivered curves (especially at zoom 64).
const _viewport = Size(800, 600);
const _oldLetters = 160;
const _anchor = Offset(500, 500);

void main() {
  for (final zoom in [1.0, 64.0]) {
    testWidgets(
      'dense round O retains coordinates and renders round on busy page at zoom $zoom',
      (tester) async {
        final fixture = await _openCanvas(tester, zoom);
        const center = Offset(220, 300);
        const radius = 60.0;
        final samples = _arc(center, radius, steps: 512, sweep: 2 * math.pi);
        final pen = TestPointer(71, PointerDeviceKind.stylus);
        await _down(tester, fixture, pen, samples.first, _pressureAt(0));
        await tester.pump(); // Establish the live layer once, not per sample.
        final stroke = fixture.page.strokes.last;
        final expected = <InkPoint>[
          _expectedPoint(fixture.state, samples.first, _pressureAt(0)),
        ];
        final builds = fixture.state.canvasBuildCount;
        final completedPaints = fixture.state.completedInkPaintCount;
        for (var start = 1; start < samples.length; start += 128) {
          final end = math.min(start + 128, samples.length);
          await _burst(tester, fixture, pen, samples, start, end, expected);
        }
        _expectPoints(stroke, expected);
        expect(fixture.state.canvasBuildCount, builds);
        expect(fixture.state.completedInkPaintCount, completedPaints);
        expect(fixture.state.isInking, isTrue);
        expect(fixture.changes, 0);

        // Capture the production live painter's transparent retained layer,
        // rather than a widget screenshot whose paper/text could mask gaps.
        final live = await _layerPixels(tester, _liveLayer());
        _expectRoundInk(live, center, radius);

        // The lift position is distinct but <0.25 screen pixels away: it must
        // bypass jitter filtering. Lift pressure is intentionally zero; the
        // endpoint should retain the final in-contact pressure, not taper away.
        final endpoint = samples.last + const Offset(0.125, -0.0625);
        expected.add(_expectedPoint(fixture.state, endpoint, _pressureAt(512)));
        final records = fixture.state.compiledInkSegments;
        await tester.sendEventToBinding(
          pen.up().copyWith(
            position: fixture.origin + endpoint,
            pressure: 10,
            pressureMin: 10,
            pressureMax: 20,
          ),
        );
        await tester.pump();
        _expectPoints(stroke, expected);
        expect(fixture.page.strokes, hasLength(_oldLetters + 1));
        expect(fixture.state.isInking, isFalse);
        expect(fixture.activities, [true, false]);
        expect(fixture.beforeInk, 1);
        expect(fixture.changes, 1);
        expect(
          fixture.state.compiledInkSegments - records,
          lessThanOrEqualTo(expected.length),
          reason: 'freezing may compile this letter, never all old letters',
        );
        expect(
          () => stroke.points.add(const InkPoint(x: 0, y: 0)),
          throwsUnsupportedError,
        );
        final completed = await _layerPixels(
          tester,
          _completedLayer(fixture, 0),
        );
        _expectRoundInk(completed, center, radius);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '40 fast curved letters do not progressively thin or rescan old ink at zoom $zoom',
      (tester) async {
        final fixture = await _openCanvas(tester, zoom);
        const letters = 40;
        const radius = 22.0;
        InkStroke? first;
        InkStroke? last;
        Offset? firstCenter;
        Offset? lastCenter;
        final originalPoints = [
          for (final stroke in fixture.page.strokes) stroke.points,
        ];
        for (var letter = 0; letter < letters; letter++) {
          final center = Offset(
            70 + (letter % 10) * 65.0,
            230 + (letter ~/ 10) * 65.0,
          );
          final samples = _arc(center, radius, steps: 256, sweep: 2 * math.pi);
          final pen = TestPointer(100 + letter, PointerDeviceKind.stylus);
          await _down(tester, fixture, pen, samples.first, _pressureAt(0));
          await tester.pump();
          final stroke = fixture.page.strokes.last;
          final expected = <InkPoint>[
            _expectedPoint(fixture.state, samples.first, _pressureAt(0)),
          ];
          for (var start = 1; start < samples.length; start += 128) {
            await _burst(
              tester,
              fixture,
              pen,
              samples,
              start,
              math.min(start + 128, samples.length),
              expected,
            );
          }
          _expectPoints(stroke, expected, label: 'letter $letter before lift');
          final records = fixture.state.compiledInkSegments;
          await tester.sendEventToBinding(pen.up());
          await tester.pump();
          _expectPoints(stroke, expected, label: 'letter $letter after lift');
          expect(
            fixture.state.compiledInkSegments - records,
            lessThanOrEqualTo(expected.length),
            reason: 'completion work cannot grow with previous letters',
          );
          if (letter == 0) {
            first = stroke;
            firstCenter = center;
          }
          last = stroke;
          lastCenter = center;
        }
        expect(fixture.page.strokes, hasLength(_oldLetters + letters));
        expect(fixture.beforeInk, letters);
        expect(fixture.changes, letters);
        expect(fixture.activities, [
          for (var i = 0; i < letters; i++) ...[true, false],
        ]);
        for (var i = 0; i < originalPoints.length; i++) {
          expect(
            identical(fixture.page.strokes[i].points, originalPoints[i]),
            isTrue,
          );
        }

        // Use the same public drawing helper as NoteCanvas to independently
        // rasterize the first and last delivered letters. An analytic circular
        // band (not another renderer-generated golden) rejects polygon chords.
        final cache = InkRenderCache();
        addTearDown(cache.dispose);
        final firstDrawing = cache.sync(first!);
        final lastDrawing = cache.sync(last!);
        final work = (cache.compiledSegmentCount, cache.pictureBuildCount);
        final view = CanvasTransform(
          scale: zoom,
          offset: -fixture.state.screenToPage(Offset.zero) * zoom,
        );
        final firstPixels = await tester.runAsync(
          () => _drawingPixels(firstDrawing, view),
        );
        final lastPixels = await tester.runAsync(
          () => _drawingPixels(lastDrawing, view),
        );
        _expectRoundInk(firstPixels!, firstCenter!, radius);
        _expectRoundInk(lastPixels!, lastCenter!, radius);
        expect((cache.compiledSegmentCount, cache.pictureBuildCount), work);

        // Also check the actual retained completed layer containing letter 40;
        // the band check is local, so other letters in that batch do not count.
        final completed = await _layerPixels(
          tester,
          _completedLayer(fixture, letters - 1),
        );
        _expectRoundInk(completed, lastCenter, radius);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'dense cancelled curve commits once and a fresh pen can restart at high zoom',
    (tester) async {
      final fixture = await _openCanvas(tester, 64);
      final samples = _arc(
        const Offset(200, 300),
        36,
        steps: 256,
        sweep: 1.75 * math.pi,
      );
      final pen = TestPointer(301, PointerDeviceKind.stylus);
      await _down(tester, fixture, pen, samples.first, _pressureAt(0));
      await tester.pump();
      final cancelled = fixture.page.strokes.last;
      final expected = <InkPoint>[
        _expectedPoint(fixture.state, samples.first, _pressureAt(0)),
      ];
      await _burst(tester, fixture, pen, samples, 1, samples.length, expected);

      // A second contact has a real binding hit test but cannot steal the
      // active pen, append its coordinates, or cancel the first stroke.
      final other = TestPointer(302, PointerDeviceKind.stylus);
      await _down(tester, fixture, other, const Offset(350, 300), 0.5);
      await tester.sendEventToBinding(
        other.move(fixture.origin + const Offset(390, 320)),
      );
      await tester.sendEventToBinding(other.cancel());
      expect(fixture.state.isInking, isTrue);
      _expectPoints(cancelled, expected);
      expect(fixture.page.strokes, hasLength(_oldLetters + 1));
      await tester.sendEventToBinding(pen.cancel());
      await tester.pump();
      _expectPoints(cancelled, expected);
      expect(fixture.state.isInking, isFalse);
      expect(fixture.changes, 1);

      final restart = TestPointer(303, PointerDeviceKind.stylus);
      const start = Offset(350, 300);
      await _down(tester, fixture, restart, start, 0.2);
      await tester.pump();
      final restarted = fixture.page.strokes.last;
      final next = <InkPoint>[_expectedPoint(fixture.state, start, 0.2)];
      final builds = fixture.state.canvasBuildCount;
      final paints = fixture.state.completedInkPaintCount;
      // A meaningful pressure change at the identical position is not jitter.
      await tester.sendEventToBinding(
        restart
            .move(fixture.origin + start)
            .copyWith(pressure: 19, pressureMin: 10, pressureMax: 20),
      );
      next.add(_expectedPoint(fixture.state, start, 0.9));
      await tester.pump();
      expect(fixture.state.canvasBuildCount, builds);
      expect(fixture.state.completedInkPaintCount, paints);
      final endpoint = start + const Offset(0.125, 0.0625);
      await tester.sendEventToBinding(
        restart.up().copyWith(position: fixture.origin + endpoint, pressure: 0),
      );
      next.add(_expectedPoint(fixture.state, endpoint, 0.9));
      await tester.pump();
      _expectPoints(restarted, next);
      _expectPoints(cancelled, expected);
      expect(fixture.page.strokes, hasLength(_oldLetters + 2));
      expect(fixture.activities, [true, false, true, false]);
      expect(fixture.beforeInk, 2);
      expect(fixture.changes, 2);
      expect(fixture.state.isInking, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}

class _CanvasFixture {
  _CanvasFixture(this.page);

  final NotePage page;
  final key = GlobalKey<NoteCanvasState>();
  late Offset origin;
  int changes = 0;
  int beforeInk = 0;
  final activities = <bool>[];
  NoteCanvasState get state => key.currentState!;
}

Future<_CanvasFixture> _openCanvas(WidgetTester tester, double zoom) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final fixture = _CanvasFixture(
    NotePage(
      id: 'curve-fidelity-$zoom',
      strokes: [
        for (var letter = 0; letter < _oldLetters; letter++)
          InkStroke(
            id: 'old-$letter',
            width: 3 / zoom,
            points: [
              for (final point in _arc(
                _anchor +
                    Offset((letter % 20) * 28.0, (letter ~/ 20) * 14.0) / zoom,
                3 / zoom,
                steps: 128,
                sweep: 2 * math.pi,
              ))
                InkPoint(x: point.dx, y: point.dy, pressure: 0.8),
            ],
          ),
      ],
      texts: [
        NoteText(id: 'typed-note', x: 80, y: 100, text: 'Existing typed notes'),
      ],
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: NoteCanvas(
          key: fixture.key,
          page: fixture.page,
          tool: CanvasTool.draw,
          penType: 'ballpoint',
          inkColor: 0xff202020,
          penWidth: 4 / zoom,
          fontSize: 12,
          bold: false,
          partialEraser: false,
          darkMode: false,
          onBeforeEdit: () {},
          onBeforeInk: () => fixture.beforeInk++,
          onInkActivityChanged: fixture.activities.add,
          onChanged: () => fixture.changes++,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  fixture.state.zoomTo(zoom);
  fixture.state.panBy(
    const Offset(40, 40) - fixture.state.pageToScreen(_anchor),
  );
  await tester.pumpAndSettle();
  fixture.origin = tester.getTopLeft(find.byType(NoteCanvas));
  expect(fixture.state.zoomScale, zoom);
  expect(fixture.state.completedInkPaintCount, greaterThanOrEqualTo(5));
  expect(
    fixture.state.compiledInkSegments,
    greaterThanOrEqualTo(_oldLetters * 129),
  );
  return fixture;
}

List<Offset> _arc(
  Offset center,
  double radius, {
  required int steps,
  required double sweep,
}) => [
  for (var i = 0; i <= steps; i++)
    // Close full loops exactly, avoiding a floating-point near-duplicate lift.
    if (i == steps && sweep == 2 * math.pi)
      center + Offset(radius, 0)
    else
      center +
          Offset(
            radius * math.cos(sweep * i / steps),
            radius * math.sin(sweep * i / steps),
          ),
];

double _pressureAt(int sample) => 0.2 + 0.7 * (sample % 17) / 16;

InkPoint _expectedPoint(NoteCanvasState state, Offset local, double pressure) {
  final scene = state.screenToPage(local);
  return InkPoint(x: scene.dx, y: scene.dy, pressure: pressure);
}

Future<void> _down(
  WidgetTester tester,
  _CanvasFixture fixture,
  TestPointer pen,
  Offset local,
  double pressure,
) => tester.sendEventToBinding(
  pen
      .down(fixture.origin + local)
      .copyWith(pressure: 10 + pressure * 10, pressureMin: 10, pressureMax: 20),
);

Future<void> _burst(
  WidgetTester tester,
  _CanvasFixture fixture,
  TestPointer pen,
  List<Offset> samples,
  int start,
  int end,
  List<InkPoint> expected,
) async {
  final state = fixture.state;
  final builds = state.canvasBuildCount;
  final completed = state.completedInkPaintCount;
  final live = state.liveInkPaintCount;
  final records = state.compiledInkSegments;
  for (var i = start; i < end; i++) {
    final pressure = _pressureAt(i);
    await tester.sendEventToBinding(
      pen
          .move(fixture.origin + samples[i])
          .copyWith(
            pressure: 10 + pressure * 10,
            pressureMin: 10,
            pressureMax: 20,
          ),
    );
    expected.add(_expectedPoint(state, samples[i], pressure));
  }
  // No pump above: every sample in this burst must survive before a frame.
  _expectPoints(fixture.page.strokes.last, expected);
  expect(state.canvasBuildCount, builds);
  expect(state.completedInkPaintCount, completed);
  expect(state.liveInkPaintCount, live);
  expect(state.compiledInkSegments, records);
  await tester.pump();
  expect(state.canvasBuildCount, builds, reason: 'moves bypass build/layout');
  expect(
    state.completedInkPaintCount,
    completed,
    reason: 'old ink stays retained',
  );
  expect(
    state.liveInkPaintCount - live,
    1,
    reason: 'one live paint per burst/frame',
  );
  expect(
    state.compiledInkSegments - records,
    lessThanOrEqualTo(end - start + 128),
    reason: 'new samples plus at most 127 old pending segments and one tail',
  );
}

void _expectPoints(
  InkStroke stroke,
  List<InkPoint> expected, {
  String label = 'curve',
}) {
  expect(
    stroke.points,
    hasLength(expected.length),
    reason: '$label: no sample thinning or duplication',
  );
  for (var i = 0; i < expected.length; i++) {
    final actual = stroke.points[i];
    final wanted = expected[i];
    expect(actual.x, closeTo(wanted.x, 1e-9), reason: '$label sample $i x');
    expect(actual.y, closeTo(wanted.y, 1e-9), reason: '$label sample $i y');
    expect(
      actual.pressure,
      closeTo(wanted.pressure, 1e-12),
      reason: '$label sample $i pressure',
    );
  }
}

Finder _liveLayer() => find.descendant(
  of: find.byType(NoteCanvas),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is RepaintBoundary &&
        widget.key == null &&
        widget.child is CustomPaint,
  ),
);

Finder _completedLayer(_CanvasFixture fixture, int newLetter) => find.byKey(
  ValueKey('ink-${fixture.page.id}-${(_oldLetters + newLetter) ~/ 32}'),
);

Future<Uint8List> _layerPixels(WidgetTester tester, Finder layer) async {
  expect(layer, findsOneWidget);
  final boundary = tester.renderObject<RenderRepaintBoundary>(layer);
  final pixels = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      return await _imagePixels(image);
    } finally {
      image.dispose();
    }
  });
  return pixels!;
}

Future<Uint8List> _drawingPixels(
  InkDrawing drawing,
  CanvasTransform view,
) async {
  final recorder = ui.PictureRecorder();
  drawing.paint(ui.Canvas(recorder), view, _viewport);
  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(
      _viewport.width.toInt(),
      _viewport.height.toInt(),
    );
    return await _imagePixels(image);
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

Future<Uint8List> _imagePixels(ui.Image image) async {
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return Uint8List.fromList(
    bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
  );
}

void _expectRoundInk(Uint8List pixels, Offset center, double radius) {
  final width = _viewport.width.toInt();
  expect(pixels, hasLength(width * _viewport.height.toInt() * 4));
  var inkPixels = 0;
  var maxRadialError = 0.0;
  // This local region contains only this O, even in a completed-letter batch.
  for (
    var y = (center.dy - radius - 5).floor();
    y <= center.dy + radius + 5;
    y++
  ) {
    for (
      var x = (center.dx - radius - 5).floor();
      x <= center.dx + radius + 5;
      x++
    ) {
      if (pixels[(y * width + x) * 4 + 3] < 32) continue;
      inkPixels++;
      final distance = (Offset(x + 0.5, y + 0.5) - center).distance;
      maxRadialError = math.max(maxRadialError, (distance - radius).abs());
    }
  }
  expect(
    inkPixels,
    greaterThan(radius * 4),
    reason: 'the curve must actually be visible',
  );
  expect(
    maxRadialError,
    lessThan(3.5),
    reason: 'no inward chords or triangular collapse',
  );
  for (var probe = 0; probe < 96; probe++) {
    final angle = 2 * math.pi * probe / 96;
    final point =
        center + Offset(radius * math.cos(angle), radius * math.sin(angle));
    var alpha = 0;
    for (var y = point.dy.floor() - 2; y <= point.dy.floor() + 2; y++) {
      for (var x = point.dx.floor() - 2; x <= point.dx.floor() + 2; x++) {
        alpha = math.max(alpha, pixels[(y * width + x) * 4 + 3]);
      }
    }
    expect(
      alpha,
      greaterThanOrEqualTo(32),
      reason: 'round curve remains connected at probe $probe',
    );
  }
}
