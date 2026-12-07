import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/models/canvas_transform.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/widgets/ink_render_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    '10k individual samples have bounded records, builds and point reads',
    () {
      final cache = InkRenderCache();
      addTearDown(cache.dispose);
      final points = _CountingPoints();
      final stroke = InkStroke(width: 0.1)..points = points;
      InkDrawing? drawing;
      const samples = 10000;
      for (var i = 0; i < samples; i++) {
        points.add(
          InkPoint(
            x: 500000 + i / 64,
            y: -500000 + (i % 7) / 64,
            pressure: (i % 9) / 8,
          ),
        );
        final beforeRecords = cache.compiledSegmentCount;
        final beforeBuilds = cache.pictureBuildCount;
        final synced = cache.sync(stroke);
        if (drawing != null) expect(identical(synced, drawing), isTrue);
        drawing = synced;
        // At a seal boundary: 128 sealed records and one endpoint record.
        // Otherwise: <=127 incomplete records and one endpoint record.
        expect(
          cache.compiledSegmentCount - beforeRecords,
          lessThanOrEqualTo(129),
        );
        expect(cache.pictureBuildCount - beforeBuilds, lessThanOrEqualTo(2));
      }
      expect(cache.compiledSegmentCount, lessThanOrEqualTo(samples * 130));
      expect(cache.pictureBuildCount, lessThanOrEqualTo(samples * 2));
      // O(1) append detection + validation + append + two identity sentinels.
      expect(points.reads, lessThanOrEqualTo(samples * 8));
      expect(drawing!.bounds.left, closeTo(499999.95, 1e-8));
      expect(drawing.bounds.right, closeTo(500000 + 9999 / 64 + 0.05, 1e-8));
      expect(drawing.bounds.bottom, closeTo(-500000 + 6 / 64 + 0.05, 1e-8));

      final records = cache.compiledSegmentCount;
      final builds = cache.pictureBuildCount;
      final reads = points.reads;
      for (var i = 0; i < 25; i++) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        drawing.paint(
          canvas,
          CanvasTransform(
            scale: i.isEven ? 64 : 0.00001,
            offset: ui.Offset(-32000000 + i.toDouble(), 32000000),
          ),
          const ui.Size(320, 200),
        );
        recorder.endRecording().dispose();
        expect(drawing.bounds, isA<ui.Rect>());
      }
      expect(
        points.reads,
        reads,
        reason: 'painting and bounds never read points',
      );
      for (var i = 0; i < 25; i++) {
        expect(identical(cache.sync(stroke), drawing), isTrue);
      }
      expect(points.reads - reads, lessThanOrEqualTo(50));
      expect(cache.compiledSegmentCount, records);
      expect(cache.pictureBuildCount, builds);
    },
  );

  test('a 10k-sample batch compiles once per bounded chunk', () {
    final cache = InkRenderCache();
    addTearDown(cache.dispose);
    final stroke = InkStroke(
      points: [
        for (var i = 0; i < 10000; i++)
          InkPoint(x: i.toDouble(), y: 0, pressure: 0.5),
      ],
    );
    cache.sync(stroke);
    expect(cache.compiledSegmentCount, 10000);
    expect(cache.pictureBuildCount, (9999 ~/ 128) + 1);
    final before = cache.compiledSegmentCount;
    stroke.points.add(const InkPoint(x: 10000, y: 0));
    cache.sync(stroke);
    expect(cache.compiledSegmentCount - before, lessThanOrEqualTo(129));
  });

  test('identity, retain, reset, truncation and style invalidation', () {
    final cache = InkRenderCache();
    addTearDown(cache.dispose);
    final original = InkStroke(
      id: 'undo-id',
      width: 2,
      points: [
        const InkPoint(x: -20, y: 4),
        const InkPoint(x: 5, y: 4),
        const InkPoint(x: 50, y: 4),
      ],
    );
    final undo = original.copy();
    final oldDrawing = cache.sync(original);
    final undoDrawing = cache.sync(undo);
    expect(identical(oldDrawing, undoDrawing), isFalse);
    final beforeRetain = cache.pictureBuildCount;
    cache.retain([undo]);
    expect(cache.pictureBuildCount, beforeRetain);
    expect(() => oldDrawing.bounds, throwsStateError);
    expect(() => _paintOnce(oldDrawing), throwsStateError);
    expect(identical(cache.sync(undo), undoDrawing), isTrue);
    expect(cache.pictureBuildCount, beforeRetain);

    void expectRebuilt(void Function() mutate, int expectedRecords) {
      final before = cache.compiledSegmentCount;
      mutate();
      expect(identical(cache.sync(undo), undoDrawing), isTrue);
      expect(cache.compiledSegmentCount - before, expectedRecords);
    }

    expectRebuilt(() => undo.points = List<InkPoint>.of(undo.points), 3);
    expectRebuilt(() => undo.points.removeLast(), 2);
    expect(undoDrawing.bounds.right, 6);
    expectRebuilt(() => undo.points[1] = const InkPoint(x: 8, y: 10), 2);
    expect(undoDrawing.bounds.bottom, 11);
    expectRebuilt(() => undo.points[0] = const InkPoint(x: -100, y: 4), 2);
    expect(undoDrawing.bounds.left, -101);
    expectRebuilt(() => undo.width = 4, 2);
    expect(undoDrawing.bounds.left, -102);
    expectRebuilt(() => undo.color = 0xff0000ff, 2);
    expectRebuilt(() => undo.opacity = 0.3, 2);
    expectRebuilt(() => undo.penType = 'marker', 2);
    expectRebuilt(() => undo.penType = 'highlighter', 2);
    expectRebuilt(() => undo.points.clear(), 0);
    expect(undoDrawing.bounds, ui.Rect.zero);
    expectRebuilt(
      () => undo.points.add(const InkPoint(x: 500000, y: -500000)),
      1,
    );
    expect(
      undoDrawing.bounds,
      const ui.Rect.fromLTRB(499998, -500002, 500002, -499998),
    );
    final counters = (cache.compiledSegmentCount, cache.pictureBuildCount);
    cache.clear();
    expect(() => undoDrawing.bounds, throwsStateError);
    expect(() => _paintOnce(undoDrawing), throwsStateError);
    expect((cache.compiledSegmentCount, cache.pictureBuildCount), counters);
    expect(identical(cache.sync(undo), undoDrawing), isFalse);
  });

  test('sealed pictures are invalidated on eviction/reset/disposal', () {
    final cache = InkRenderCache();
    final stroke = InkStroke(
      points: [for (var i = 0; i < 400; i++) InkPoint(x: i.toDouble(), y: 20)],
    );
    final drawing = cache.sync(stroke);
    _paintOnce(drawing);
    final before = cache.pictureBuildCount;
    cache.retain([stroke, stroke]);
    expect(cache.pictureBuildCount, before);
    stroke.points = [const InkPoint(x: -500000, y: -500000)];
    expect(identical(cache.sync(stroke), drawing), isTrue);
    expect(drawing.bounds.right, closeTo(-499998.5, 1e-8));
    cache.dispose();
    cache.dispose();
    expect(() => drawing.bounds, throwsStateError);
    expect(() => _paintOnce(drawing), throwsStateError);
    expect(() => cache.sync(stroke), throwsStateError);
    expect(() => cache.retain([]), throwsStateError);
    expect(cache.clear, throwsStateError);
    expect(cache.pictureBuildCount, greaterThan(before));
  });

  test('invalid input is rejected before mutating the synced snapshot', () {
    final cache = InkRenderCache();
    addTearDown(cache.dispose);
    final stroke = InkStroke(points: [const InkPoint(x: 10, y: 20)]);
    final drawing = cache.sync(stroke);
    final before = (drawing.bounds, cache.pictureBuildCount);
    stroke.points.add(const InkPoint(x: double.nan, y: 0));
    expect(() => cache.sync(stroke), throwsArgumentError);
    expect((drawing.bounds, cache.pictureBuildCount), before);
    stroke.points.removeLast();
    stroke.points.add(const InkPoint(x: 20, y: 20, pressure: -0.1));
    expect(() => cache.sync(stroke), throwsArgumentError);
    stroke.points.removeLast();
    stroke.width = double.infinity;
    expect(() => cache.sync(stroke), throwsArgumentError);
    stroke.width = 3;
    stroke.opacity = 1.1;
    expect(() => cache.sync(stroke), throwsArgumentError);
    stroke.opacity = 1;
    stroke.penType = 'invalid';
    expect(() => cache.sync(stroke), throwsArgumentError);
    expect((drawing.bounds, cache.pictureBuildCount), before);
    final recorder = ui.PictureRecorder();
    expect(
      () => drawing.paint(ui.Canvas(recorder), _view(), const ui.Size(-1, 10)),
      throwsArgumentError,
    );
    recorder.endRecording().dispose();
  });

  test('empty strokes do not allocate pictures; empty viewports are safe', () {
    final cache = InkRenderCache();
    addTearDown(cache.dispose);
    final drawing = cache.sync(InkStroke());
    expect(drawing.bounds, ui.Rect.zero);
    _paintOnce(drawing);
    final recorder = ui.PictureRecorder();
    drawing.paint(ui.Canvas(recorder), _view(), ui.Size.zero);
    recorder.endRecording().dispose();
    expect(cache.compiledSegmentCount, 0);
    expect(cache.pictureBuildCount, 0);
  });

  test('micro ink at both +/-500000 matches origin pixels at zoom64', () async {
    final cache = InkRenderCache();
    addTearDown(cache.dispose);
    InkStroke fixture(double base) => InkStroke(
      width: 0.0625,
      points: [
        for (var i = 0; i < 260; i++)
          InkPoint(
            x: base + i / 128,
            y: -base + ((i % 8) - 4) / 64,
            pressure: (i % 5) / 4,
          ),
      ],
    );
    final local = await _pixels(
      cache.sync(fixture(0)),
      view: CanvasTransform(scale: 64, offset: const ui.Offset(20, 60)),
      width: 180,
      height: 100,
    );
    expect(local.where((byte) => byte != 0).length, greaterThan(100));
    for (final base in [-500000.0, 500000.0]) {
      final drawing = cache.sync(fixture(base));
      final builds = cache.pictureBuildCount;
      final distant = await _pixels(
        drawing,
        view: CanvasTransform(
          scale: 64,
          offset: ui.Offset(20 - base * 64, 60 + base * 64),
        ),
        width: 180,
        height: 100,
      );
      expect(distant, orderedEquals(local), reason: 'base $base');
      expect(cache.pictureBuildCount, builds);
    }
  });

  test(
    'ballpoint pressure changes width; marker ignores pressure; dots show',
    () async {
      final cache = InkRenderCache();
      addTearDown(cache.dispose);
      InkStroke line(String penType) => InkStroke(
        width: 20,
        penType: penType,
        points: [
          for (var i = 0; i <= 200; i++)
            InkPoint(x: 10 + i.toDouble(), y: 50, pressure: i < 100 ? 0 : 1),
        ],
      );
      final ballpoint = await _pixels(
        cache.sync(line('ballpoint')),
        width: 240,
        height: 100,
      );
      final marker = await _pixels(
        cache.sync(line('marker')),
        width: 240,
        height: 100,
      );
      expect(_alpha(ballpoint, 240, 40, 58), 0);
      expect(_alpha(ballpoint, 240, 160, 58), 255);
      expect(_alpha(marker, 240, 40, 58), 255);
      expect(_alpha(marker, 240, 160, 58), 255);
      final dot = cache.sync(
        InkStroke(
          width: 0.125,
          points: [const InkPoint(x: -500000, y: 500000, pressure: 0)],
        ),
      );
      final pixels = await _pixels(
        dot,
        view: CanvasTransform(
          scale: 64,
          offset: const ui.Offset(32000040, -31999950),
        ),
        width: 100,
        height: 100,
      );
      expect(_alpha(pixels, 100, 40, 50), 255);
      expect(_alpha(pixels, 100, 40, 55), 0);
    },
  );

  test(
    'highlighter and marker opacity is uniform at seams and retraces',
    () async {
      final cache = InkRenderCache();
      addTearDown(cache.dispose);
      for (final style in [
        ('highlighter', 0.28),
        ('marker', 0.82),
        ('ballpoint', 0.4),
      ]) {
        final drawing = cache.sync(
          InkStroke(
            width: 20,
            opacity: style.$2,
            penType: style.$1,
            points: [
              for (var i = 0; i <= 400; i++)
                InkPoint(x: 10 + i.toDouble(), y: 40),
              for (var i = 399; i >= 0; i--)
                InkPoint(x: 10 + i.toDouble(), y: 40),
            ],
          ),
        );
        final pixels = await _pixels(drawing, width: 440, height: 80);
        final expected = (255 * style.$2).round();
        for (var x = 15; x < 405; x++) {
          expect(
            _alpha(pixels, 440, x, 40),
            closeTo(expected, 1),
            reason: '${style.$1} at x=$x, including chunk seams and retrace',
          );
        }
      }
    },
  );

  test(
    'append through a chunk boundary leaves the old smooth body stable',
    () async {
      final cache = InkRenderCache();
      addTearDown(cache.dispose);
      final stroke = InkStroke(
        width: 4,
        penType: 'marker',
        opacity: 0.6,
        points: [
          for (var i = 0; i < 128; i++)
            InkPoint(x: 10 + i.toDouble(), y: 40 + (i % 9) / 4),
        ],
      );
      final drawing = cache.sync(stroke);
      final before = await _pixels(drawing, width: 180, height: 80);
      stroke.points.add(const InkPoint(x: 138, y: 42));
      cache.sync(stroke);
      final after = await _pixels(drawing, width: 180, height: 80);
      for (var y = 0; y < 80; y++) {
        for (var x = 0; x < 120; x++) {
          expect(_alpha(after, 180, x, y), _alpha(before, 180, x, y));
        }
      }
    },
  );
}

CanvasTransform _view() => CanvasTransform(scale: 1, offset: ui.Offset.zero);

void _paintOnce(InkDrawing drawing) {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  try {
    drawing.paint(canvas, _view(), const ui.Size(320, 100));
  } finally {
    recorder.endRecording().dispose();
  }
}

Future<Uint8List> _pixels(
  InkDrawing drawing, {
  CanvasTransform? view,
  required int width,
  required int height,
}) async {
  final recorder = ui.PictureRecorder();
  drawing.paint(
    ui.Canvas(recorder),
    view ?? _view(),
    ui.Size(width.toDouble(), height.toDouble()),
  );
  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(width, height);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return Uint8List.fromList(
      bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

int _alpha(Uint8List pixels, int width, int x, int y) =>
    pixels[(y * width + x) * 4 + 3];

/// Counts indexed reads to catch accidental prefix scans in append detection,
/// bounds, picture construction, or paint, not just misleading work counters.
class _CountingPoints extends ListBase<InkPoint> {
  final List<InkPoint> _values = <InkPoint>[];
  int reads = 0;
  @override
  int get length => _values.length;
  @override
  set length(int value) => _values.length = value;
  @override
  InkPoint operator [](int index) {
    reads++;
    return _values[index];
  }

  @override
  void operator []=(int index, InkPoint value) => _values[index] = value;
  @override
  void add(InkPoint value) => _values.add(value);
}
