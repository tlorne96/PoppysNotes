import 'package:flutter/gestures.dart';
// Match production's retained SDK facade.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/models/canvas_transform.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

import 'canvas_test.dart' show sampleImage;

void main() {
  Future<GlobalKey<NoteCanvasState>> open(
    WidgetTester tester,
    NotePage page, {
    CanvasTool tool = CanvasTool.draw,
    GlobalKey<NoteCanvasState>? key,
  }) async {
    final canvasKey = key ?? GlobalKey<NoteCanvasState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteCanvas(
            key: canvasKey,
            page: page,
            tool: tool,
            penType: 'ballpoint',
            inkColor: 0xff202020,
            penWidth: 0.1,
            fontSize: 12,
            bold: false,
            partialEraser: true,
            darkMode: false,
            onBeforeEdit: () {},
            onChanged: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return canvasKey;
  }

  Offset global(WidgetTester tester, Offset local) =>
      tester.getTopLeft(find.byType(NoteCanvas)) + local;
  Future<void> draw(WidgetTester tester, Offset local) async {
    final pen = await tester.startGesture(
      global(tester, local),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(35, 20));
    await pen.up();
    await tester.pump();
  }

  testWidgets('zoom is focal-anchored and clamps at the expanded limits', (
    tester,
  ) async {
    final key = await open(tester, NotePage());
    final state = key.currentState!;
    const focus = Offset(173, 215);
    final before = state.screenToPage(focus);
    state.zoomTo(64, focalPoint: focus);
    await tester.pump();
    expect((state.screenToPage(focus) - before).distance, lessThan(1e-8));
    state.zoomBy(1000);
    expect(state.zoomScale, CanvasTransform.maxScale);
    state.zoomTo(0.00000001);
    await tester.pump();
    expect(state.zoomScale, CanvasTransform.minScale);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    '6400 percent preserves sub-unit strokes and the last short endpoint',
    (tester) async {
      final page = NotePage();
      final key = await open(tester, page);
      key.currentState!.zoomTo(64, focalPoint: const Offset(100, 100));
      await tester.pump();
      final start = global(tester, const Offset(100, 150));
      final pen = await tester.startGesture(
        start,
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveTo(start + const Offset(0.5, 0.5));
      await pen.moveTo(start + const Offset(0.6, 0.6));
      await pen.up();
      await tester.pump();
      final stroke = page.strokes.single;
      expect(stroke.width, 0.1);
      expect(stroke.points, hasLength(3));
      expect(
        stroke.points.last.x - stroke.points.first.x,
        closeTo(0.6 / 64, 1e-9),
      );
      expect(
        stroke.points.last.y - stroke.points.first.y,
        closeTo(0.6 / 64, 1e-9),
      );
    },
  );
  testWidgets('pen writes beyond old page edges and at negative coordinates', (
    tester,
  ) async {
    final page = NotePage();
    final key = await open(tester, page);
    final state = key.currentState!;
    state.zoomTo(1);
    state.panBy(const Offset(-500000, 500000));
    await tester.pump();
    await draw(tester, const Offset(110, 160));
    final first = page.strokes.single.points.first;
    expect(first.x, greaterThan(499000));
    expect(first.y, lessThan(-499000));
    expect(
      NotePage.fromJson(page.toJson()).strokes.single.points.first.x,
      first.x,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'text placement and image import are not clamped to the original sheet',
    (tester) async {
      final page = NotePage();
      final key = await open(tester, page, tool: CanvasTool.text);
      final state = key.currentState!;
      state.zoomTo(1);
      state.panBy(const Offset(400000, -600000));
      await tester.pump();
      await tester.tapAt(global(tester, const Offset(120, 170)));
      await tester.pump();
      expect(page.texts.single.x, lessThan(-399000));
      expect(page.texts.single.y, greaterThan(599000));
      await tester.enterText(find.byType(TextField), 'Far-away notes');
      final bytes = await tester.runAsync(sampleImage);
      await tester.runAsync(() => state.addImage(bytes!));
      await tester.pumpAndSettle();
      expect(page.images.single.x, lessThan(-399000));
      expect(page.images.single.y, greaterThan(599000));
      expect(page.images.single.width, 700);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'fit content finds distant notes and origin does not move the ink',
    (tester) async {
      final page = NotePage(
        strokes: [
          InkStroke(
            width: 0.1,
            points: [
              const InkPoint(x: 500000, y: -700000),
              const InkPoint(x: 500100, y: -699900),
            ],
          ),
        ],
      );
      final key = await open(tester, page);
      final state = key.currentState!;
      final before = page.toJson();
      state.resetView();
      await tester.pump();
      expect(
        state.visibleSceneRect.contains(const Offset(500050, -699950)),
        isFalse,
      );
      state.fitContent();
      await tester.pump();
      expect(
        state.visibleSceneRect.contains(const Offset(500050, -699950)),
        isTrue,
      );
      expect(page.toJson(), before);
    },
  );
  testWidgets('page switching remembers independent camera views', (
    tester,
  ) async {
    final one = NotePage();
    final two = NotePage();
    final key = await open(tester, one);
    key.currentState!.zoomTo(8);
    key.currentState!.panBy(const Offset(-1000, 2000));
    await tester.pump();
    final remembered = key.currentState!.visibleSceneRect;
    await open(tester, two, key: key);
    key.currentState!.zoomTo(2);
    await tester.pump();
    await open(tester, one, key: key);
    expect(key.currentState!.zoomScale, 8);
    expect(key.currentState!.visibleSceneRect, remembered);
  });
  testWidgets('stylus tapping zoom menu never creates ink', (tester) async {
    final page = NotePage();
    await open(tester, page);
    final pen = await tester.startGesture(
      tester.getCenter(find.byType(PopupMenuButton<double>)),
      kind: PointerDeviceKind.stylus,
    );
    await pen.up();
    await tester.pumpAndSettle();
    expect(page.strokes, isEmpty);
    expect(find.text('Fit all notes'), findsOneWidget);
  });
  testWidgets('ctrl wheel zoom keeps the cursor scene point anchored', (
    tester,
  ) async {
    final key = await open(tester, NotePage());
    const local = Offset(130, 180);
    final before = key.currentState!.screenToPage(local);
    final oldScale = key.currentState!.zoomScale;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: global(tester, local),
        kind: PointerDeviceKind.mouse,
        scrollDelta: const Offset(0, -120),
      ),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(key.currentState!.zoomScale, greaterThan(oldScale));
    expect(
      (key.currentState!.screenToPage(local) - before).distance,
      lessThan(1e-8),
    );
  });
  testWidgets('viewport painters handle huge scenes at both zoom extremes', (
    tester,
  ) async {
    final page = NotePage(
      background: 'grid',
      strokes: [
        InkStroke(
          points: [
            const InkPoint(x: 9000000, y: -9000000),
            const InkPoint(x: 9000010, y: -8999990),
          ],
        ),
      ],
    );
    final key = await open(tester, page);
    for (final scale in [CanvasTransform.minScale, CanvasTransform.maxScale]) {
      key.currentState!.zoomTo(scale);
      await tester.pump();
      expect(tester.takeException(), isNull);
      final painter = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .firstWhere((widget) => widget.painter is PagePaperPainter);
      expect(
        tester.getSize(find.byWidget(painter)),
        tester.getSize(find.byType(NoteCanvas)),
      );
    }
  });

  testWidgets('fit all includes opposite corners of the supported world', (
    tester,
  ) async {
    final page = NotePage(
      strokes: [
        InkStroke(points: [const InkPoint(x: -9000000, y: -9000000)]),
        InkStroke(points: [const InkPoint(x: 9000000, y: 9000000)]),
      ],
    );
    final key = await open(tester, page);
    key.currentState!.fitContent();
    await tester.pump();
    final visible = key.currentState!.visibleSceneRect;
    expect(visible.contains(const Offset(-9000000, -9000000)), isTrue);
    expect(visible.contains(const Offset(9000000, 9000000)), isTrue);
    expect(find.textContaining('0% •'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'far-away images can be moved and resized at greater than 100 percent',
    (tester) async {
      final bytes = await tester.runAsync(sampleImage);
      final image = NoteImage(
        bytes: bytes!,
        x: 500000,
        y: -500000,
        width: 300,
        height: 200,
      );
      final page = NotePage(images: [image]);
      final key = await open(tester, page, tool: CanvasTool.select);
      expect(key.currentState!.zoomScale, greaterThan(1));
      final center = key.currentState!.pageToScreen(
        const Offset(500150, -499900),
      );
      await tester.dragFrom(global(tester, center), const Offset(120, 60));
      await tester.pump();
      expect(image.x, greaterThan(500000));
      expect(image.y, greaterThan(-500000));
      key.currentState!.fitContent();
      await tester.pump();
      await tester.drag(find.byIcon(Icons.open_in_full), const Offset(180, 50));
      await tester.pump();
      expect(image.width, greaterThan(300));
      expect(image.height / image.width, closeTo(2 / 3, 1e-9));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('fingers pan over existing text in Draw without adding ink', (
    tester,
  ) async {
    final page = NotePage(
      texts: [NoteText(x: 40, y: 60, text: 'Existing note')],
    );
    final key = await open(tester, page);
    final before = key.currentState!.visibleSceneRect;
    await tester.dragFrom(
      global(tester, const Offset(120, 120)),
      const Offset(100, 80),
    );
    await tester.pump();
    expect(key.currentState!.visibleSceneRect, isNot(before));
    expect(page.strokes, isEmpty);
    expect(page.texts.single.text, 'Existing note');
  });

  testWidgets('two-finger pinch supports zoom above the old 300 percent cap', (
    tester,
  ) async {
    final page = NotePage();
    final key = await open(tester, page);
    key.currentState!.zoomTo(8);
    await tester.pump();
    final a = await tester.startGesture(
      global(tester, const Offset(330, 280)),
      pointer: 70,
    );
    final b = await tester.startGesture(
      global(tester, const Offset(430, 280)),
      pointer: 71,
    );
    for (var i = 1; i <= 5; i++) {
      await a.moveTo(global(tester, Offset(330 - i * 15, 280)));
      await b.moveTo(global(tester, Offset(430 + i * 15, 280)));
      await tester.pump();
    }
    await a.up();
    await b.up();
    expect(key.currentState!.zoomScale, greaterThan(8));
    expect(page.strokes, isEmpty);
  });

  testWidgets('zoomed far-away text receives taps across the whole viewport', (
    tester,
  ) async {
    final text = NoteText(
      x: 500000,
      y: -500000,
      width: 100,
      fontSize: 8,
      text: 'Edit this note',
    );
    final page = NotePage(texts: [text]);
    final key = await open(tester, page, tool: CanvasTool.text);
    final state = key.currentState!;
    state.zoomTo(4);
    state.panBy(
      const Offset(400, 300) -
          state.pageToScreen(const Offset(500020, -499980)),
    );
    await tester.pump();
    await tester.tapAt(global(tester, const Offset(400, 300)));
    await tester.pump();
    expect(page.texts, hasLength(1));
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    await tester.enterText(find.byType(TextField), 'Edited at high zoom');
    expect(text.text, 'Edited at high zoom');
    expect(tester.takeException(), isNull);
  });
}
