import 'package:flutter/gestures.dart';
// Match production's retained SDK facade.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

import 'widget_test.dart' show MemoryStore, fixture, openApp;

void main() {
  testWidgets(
    'live pen input does not rebuild or repaint completed letters on a busy page',
    (tester) async {
      final page = NotePage(
        strokes: [
          for (var letter = 0; letter < 160; letter++)
            InkStroke(
              width: 0.1,
              points: [
                for (var i = 0; i < 128; i++)
                  InkPoint(
                    x: 100 + (letter % 20) * 15 + i * 0.02,
                    y: 70 + (letter ~/ 20) * 25 + (i % 5) * 0.1,
                  ),
              ],
            ),
        ],
        texts: [NoteText(text: 'Existing typed notes')],
      );
      final key = GlobalKey<NoteCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteCanvas(
              key: key,
              page: page,
              tool: CanvasTool.draw,
              penType: 'ballpoint',
              inkColor: 0xff202020,
              penWidth: 0.1,
              fontSize: 12,
              bold: false,
              partialEraser: false,
              darkMode: false,
              onBeforeEdit: () {},
              onChanged: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = key.currentState!;
      final pen = await tester.startGesture(
        const Offset(80, 350),
        kind: PointerDeviceKind.stylus,
      );
      await tester.pump();
      final builds = state.canvasBuildCount;
      final completedPaints = state.completedInkPaintCount;
      final livePaints = state.liveInkPaintCount;
      final records = state.compiledInkSegments;
      const samples = 400;
      for (var i = 1; i <= samples; i++) {
        await pen.moveTo(Offset(80 + i * 0.3, 350 + (i % 20) * 0.4));
        await tester.pump();
      }
      expect(
        state.canvasBuildCount,
        builds,
        reason: 'pointer samples must bypass build/layout',
      );
      expect(
        state.completedInkPaintCount,
        completedPaints,
        reason: 'old letters have retained repaint boundaries',
      );
      expect(state.liveInkPaintCount, greaterThan(livePaints));
      expect(
        state.compiledInkSegments - records,
        lessThanOrEqualTo(samples * 130),
      );
      expect(page.strokes.last.points.length, greaterThan(300));
      await pen.up();
      await tester.pump();
      expect(page.strokes.length, 161);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'new strokes cancel pending autosave and active ink never serializes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = MemoryStore(fixture());
      await openApp(tester, store);
      await tester.tap(find.text('Draw'));
      await tester.pump();
      final origin = tester.getTopLeft(find.byType(NoteCanvas));
      final first = await tester.startGesture(
        origin + const Offset(110, 100),
        kind: PointerDeviceKind.stylus,
      );
      await first.moveBy(const Offset(50, 20));
      await first.up();
      await tester.pump();
      expect(store.saves, 0);
      await tester.pump(const Duration(milliseconds: 250));
      final next = await tester.startGesture(
        origin + const Offset(160, 100),
        kind: PointerDeviceKind.stylus,
      );
      await next.moveBy(const Offset(50, 20));
      await tester.pump(const Duration(seconds: 2));
      expect(
        store.saves,
        0,
        reason: 'idle timer must be cancelled by the new pen stroke',
      );
      await next.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(store.saves, 1);
      expect(store.workspace.page.strokes, hasLength(2));
    },
  );

  test('ink checkpoints share only immutable completed points and own all metadata', () {
    final stroke = InkStroke(
      points: [for (var i = 0; i < 10000; i++) InkPoint(x: i.toDouble(), y: 0)],
    );
    stroke.freezePoints();
    final page = NotePage(
      strokes: [stroke],
      texts: [NoteText(text: 'Keep me')],
    );
    final history = PageHistory();
    history.recordBeforeInkAppend(page);
    stroke.width = 8;
    page.texts.single.text = 'Changed';
    page.strokes.add(InkStroke(points: [const InkPoint(x: 10001, y: 0)]));
    final undo = history.undo(page)!;
    expect(identical(undo.strokes.single.points, stroke.points), isTrue);
    expect(undo.strokes.single.width, 3);
    expect(undo.texts.single.text, 'Keep me');
    expect(
      () => undo.strokes.single.points.add(const InkPoint(x: 0, y: 1)),
      throwsUnsupportedError,
    );
    final copy = undo.copy();
    copy.strokes.single.points.add(const InkPoint(x: 0, y: 1));
    expect(undo.strokes.single.points.length, 10000);
    expect(history.redo(undo)!.strokes.length, 2);
  });

  test('fast ink history still deep-copies mutable imported strokes', () {
    final stroke = InkStroke(points: [const InkPoint(x: 10, y: 20)]);
    final page = NotePage(strokes: [stroke]);
    final history = PageHistory()..recordBeforeInkAppend(page);
    stroke.points[0] = const InkPoint(x: 99, y: 99);
    expect(history.undo(page)!.strokes.single.points.first.x, 10);
  });

  test('replacing a previously frozen points array cannot mutate an ink checkpoint', () {
    final stroke = InkStroke(points: [const InkPoint(x: 10, y: 20)])
      ..freezePoints();
    stroke.points = [const InkPoint(x: 30, y: 40)];
    final page = NotePage(strokes: [stroke]);
    final history = PageHistory()..recordBeforeInkAppend(page);
    stroke.points.clear();
    expect(history.undo(page)!.strokes.single.points.first.x, 30);
  });
}
