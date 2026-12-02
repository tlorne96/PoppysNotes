import 'dart:io';

import 'package:flutter/gestures.dart';
// Match the application's retained SDK Material facade.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notebook_pro/main.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/services/workspace_store.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

class TabletStore extends WorkspaceStore {
  TabletStore()
    : workspace = Workspace.starter(),
      super(directory: Directory.systemTemp);
  Workspace workspace;
  @override
  Future<LoadResult> load() async => LoadResult(workspace: workspace);
  @override
  Future<void> save(Workspace value) async {
    workspace = value;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<TabletStore> open(
    WidgetTester tester, {
    Size size = const Size(600, 960),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = TabletStore();
    await tester.pumpWidget(MyApp(store: store));
    await tester.pumpAndSettle();
    return store;
  }

  Offset point(WidgetTester tester) =>
      tester.getTopLeft(find.byType(NoteCanvas)) + const Offset(130, 110);

  Future<void> draw(
    WidgetTester tester, {
    int buttons = kPrimaryMouseButton,
  }) async {
    final pen = await tester.startGesture(
      point(tester),
      kind: PointerDeviceKind.stylus,
      buttons: buttons,
    );
    await pen.moveBy(const Offset(70, 0));
    await pen.up();
    await tester.pump();
  }

  testWidgets('tablet opens ready to write without switching tools', (
    tester,
  ) async {
    final store = await open(tester);
    expect(
      tester.widget<NoteCanvas>(find.byType(NoteCanvas)).tool,
      CanvasTool.draw,
    );
    await draw(tester);
    expect(store.workspace.page.strokes, hasLength(1));
    expect(store.workspace.page.texts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reported stylus barrel button temporarily erases then returns to ink',
    (tester) async {
      final store = await open(tester);
      await draw(tester);
      await draw(tester, buttons: kPrimaryStylusButton);
      expect(store.workspace.page.strokes, isEmpty);
      expect(
        tester.widget<NoteCanvas>(find.byType(NoteCanvas)).tool,
        CanvasTool.draw,
      );
      await draw(tester);
      expect(store.workspace.page.strokes, hasLength(1));
    },
  );

  testWidgets('pen pressure is recorded at each sample', (tester) async {
    final store = await open(tester);
    final pen = TestPointer(35, PointerDeviceKind.stylus);
    await tester.sendEventToBinding(
      pen
          .down(point(tester))
          .copyWith(pressure: 0.2, pressureMin: 0, pressureMax: 1),
    );
    await tester.sendEventToBinding(
      pen
          .move(point(tester) + const Offset(70, 0))
          .copyWith(pressure: 0.9, pressureMin: 0, pressureMax: 1),
    );
    await tester.sendEventToBinding(pen.up());
    await tester.pump();
    final points = store.workspace.page.strokes.single.points;
    expect(points.first.pressure, closeTo(0.2, 0.01));
    expect(points.last.pressure, closeTo(0.9, 0.01));
  });

  testWidgets(
    'touch overlapping a pen stroke cannot resume a palm-induced pan',
    (tester) async {
      await open(tester);
      List<double> transform() => tester
          .widget<Transform>(
            find.descendant(
              of: find.byType(NoteCanvas),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Transform &&
                    widget.alignment == Alignment.topLeft,
              ),
            ),
          )
          .transform
          .storage
          .toList();
      final before = transform();
      final pen = await tester.startGesture(
        point(tester),
        pointer: 40,
        kind: PointerDeviceKind.stylus,
      );
      final palm = await tester.startGesture(
        point(tester) + const Offset(80, 60),
        pointer: 41,
        kind: PointerDeviceKind.touch,
      );
      await palm.moveBy(const Offset(40, 30));
      await tester.pump();
      await pen.moveBy(const Offset(20, 0));
      await pen.up();
      await palm.moveBy(const Offset(80, 20));
      await tester.pump();
      expect(transform(), before);
      await palm.up();
    },
  );

  testWidgets(
    'cancelled pen stroke stays editable and does not lock the next stroke',
    (tester) async {
      final store = await open(tester);
      final pen = await tester.startGesture(
        point(tester),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(40, 20));
      await pen.cancel();
      await tester.pump();
      await draw(tester);
      expect(store.workspace.page.strokes, hasLength(2));
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(store.workspace.page.strokes, hasLength(1));
    },
  );

  for (final size in [
    const Size(600, 960),
    const Size(960, 600),
    const Size(480, 800),
  ]) {
    testWidgets(
      'tablet-sized layout ${size.width}x${size.height} has no overflow',
      (tester) async {
        await open(tester, size: size);
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byType(NoteCanvas)).height,
          greaterThan(160),
        );
        await tester.tap(find.text('Text'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('rotating the tablet does not alter stored ink coordinates', (
    tester,
  ) async {
    final store = await open(tester);
    await draw(tester);
    final before = store.workspace.page.strokes.single.toJson();
    tester.view.physicalSize = const Size(960, 600);
    await tester.pumpAndSettle();
    expect(store.workspace.page.strokes.single.toJson(), before);
    expect(tester.takeException(), isNull);
  });
}
