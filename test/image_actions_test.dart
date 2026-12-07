import 'package:flutter/gestures.dart';
// Match production's retained SDK facade.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

import 'canvas_test.dart' show sampleImage;
import 'widget_test.dart' show MemoryStore, fixture, openApp;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<MemoryStore> open(WidgetTester tester) async {
    final bytes = await tester.runAsync(sampleImage);
    final workspace = fixture();
    workspace.page.images.add(
      NoteImage(bytes: bytes!, x: 80, y: 80, width: 300, height: 180),
    );
    final store = MemoryStore(workspace);
    await openApp(tester, store);
    await tester.tap(find.text('Draw'));
    await tester.pump();
    return store;
  }

  Offset point(WidgetTester tester, MemoryStore store) {
    final image = store.workspace.page.images.single;
    final state = tester.state<NoteCanvasState>(find.byType(NoteCanvas));
    return tester.getTopLeft(find.byType(NoteCanvas)) +
        state.pageToScreen(
          Offset(image.x + image.width / 2, image.y + image.height / 2),
        );
  }

  Future<void> menu(WidgetTester tester, MemoryStore store) async {
    await tester.longPressAt(point(tester, store));
    await tester.pumpAndSettle();
    expect(find.text('Image actions'), findsOneWidget);
  }

  Future<void> awaitImageChange(
    WidgetTester tester,
    MemoryStore store,
    NoteImage original,
  ) async {
    for (
      var attempt = 0;
      attempt < 100 && identical(store.workspace.page.images.single, original);
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(identical(store.workspace.page.images.single, original), isFalse);
  }

  testWidgets(
    'finger long-press opens image actions in Draw; delete supports undo/redo',
    (tester) async {
      final store = await open(tester);
      final original = store.workspace.page.images.single.toJson();
      await menu(tester, store);
      expect(find.text('Flip horizontally'), findsOneWidget);
      expect(find.text('Flip vertically'), findsOneWidget);
      expect(find.text('Crop image'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('image-action-delete')));
      await tester.pumpAndSettle();
      expect(store.workspace.page.images, isEmpty);
      expect(store.workspace.page.strokes, isEmpty);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(store.workspace.page.images.single.toJson(), original);
      await tester.tap(find.byTooltip('Redo'));
      await tester.pump();
      expect(store.workspace.page.images, isEmpty);
    },
  );

  testWidgets('image context move exposes controls and drag/resize works', (
    tester,
  ) async {
    final store = await open(tester);
    await menu(tester, store);
    await tester.tap(find.byKey(const ValueKey('image-action-move')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NoteCanvas>(find.byType(NoteCanvas)).tool,
      CanvasTool.select,
    );
    final image = store.workspace.page.images.single;
    final before = Offset(image.x, image.y);
    await tester.dragFrom(point(tester, store), const Offset(80, 45));
    await tester.pump();
    expect(image.x, greaterThan(before.dx));
    expect(image.y, greaterThan(before.dy));
    final afterFinger = image.x;
    final pen = await tester.startGesture(
      point(tester, store),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(60, 30));
    await pen.up();
    await tester.pump();
    expect(image.x, greaterThan(afterFinger));
    expect(store.workspace.page.strokes, isEmpty);
    final width = image.width;
    await tester.drag(find.byIcon(Icons.open_in_full), const Offset(70, 20));
    await tester.pump();
    expect(image.width, greaterThan(width));
    expect(image.height / image.width, closeTo(0.6, 1e-9));
    expect(tester.takeException(), isNull);
  });

  for (final action in ['flip-h', 'flip-v']) {
    testWidgets(
      '$action replaces bytes with same geometry and undo restores the original',
      (tester) async {
        final store = await open(tester);
        final original = store.workspace.page.images.single;
        final before = original.toJson();
        await menu(tester, store);
        await tester.tap(find.byKey(ValueKey('image-action-$action')));
        await awaitImageChange(tester, store, original);
        final flipped = store.workspace.page.images.single;
        expect(flipped.id, original.id);
        expect(flipped.x, original.x);
        expect(flipped.width, original.width);
        expect(flipped.bytes, isNot(original.bytes));
        await tester.tap(find.byTooltip('Undo'));
        await tester.pump();
        expect(store.workspace.page.images.single.toJson(), before);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('crop menu opens an adjustable dialog and supports undo', (
    tester,
  ) async {
    final store = await open(tester);
    final original = store.workspace.page.images.single;
    final before = original.toJson();
    await menu(tester, store);
    await tester.tap(find.byKey(const ValueKey('image-action-crop')));
    await tester.pump();
    for (
      var attempt = 0;
      attempt < 100 &&
          find.byKey(const ValueKey('crop-top-left')).evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('crop-top-left')), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('crop-top-left')),
      const Offset(70, 35),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('crop-apply')));
    await awaitImageChange(tester, store, original);
    final cropped = store.workspace.page.images.single;
    expect(cropped.width, lessThan(original.width));
    expect(cropped.height, lessThan(original.height));
    expect(cropped.x, greaterThan(original.x));
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(store.workspace.page.images.single.toJson(), before);
  });

  testWidgets(
    'finger drag pans over an image in Draw while S Pen writes on it',
    (tester) async {
      final store = await open(tester);
      final state = tester.state<NoteCanvasState>(find.byType(NoteCanvas));
      final before = state.visibleSceneRect;
      await tester.dragFrom(point(tester, store), const Offset(90, 30));
      await tester.pump();
      expect(state.visibleSceneRect, isNot(before));
      expect(find.text('Image actions'), findsNothing);
      final pen = await tester.startGesture(
        point(tester, store),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(70, 0));
      await pen.up();
      await tester.pump();
      expect(store.workspace.page.strokes, hasLength(1));
      expect(store.workspace.page.images, hasLength(1));
    },
  );
}
