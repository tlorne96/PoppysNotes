import 'dart:io';

import 'package:flutter/gestures.dart';
// Match the production SDK facade across supported Flutter releases.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notebook_pro/main.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/services/workspace_store.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

class MemoryStore extends WorkspaceStore {
  MemoryStore(this.workspace) : super(directory: Directory.systemTemp);
  Workspace workspace;
  int saves = 0;
  bool failSave = false;

  @override
  Future<LoadResult> load() async => LoadResult(workspace: workspace);

  @override
  Future<void> save(Workspace value) async {
    if (failSave) throw const FileSystemException('Test disk is unavailable');
    saves++;
    workspace = value;
  }
}

Workspace fixture() => Workspace(
  notebooks: [
    Notebook(
      name: 'My notebook',
      sections: [
        NoteSection(
          name: 'Notes',
          pages: [
            NotePage(title: 'First page'),
            NotePage(title: 'Second page'),
          ],
        ),
      ],
    ),
  ],
);

Future<void> openApp(
  WidgetTester tester,
  MemoryStore store, {
  Size size = const Size(1200, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MyApp(store: store));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Text'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('opens notebooks, sections and pages with offline controls', (
    tester,
  ) async {
    await openApp(tester, MemoryStore(fixture()));
    expect(find.text('Poppy’s Notes'), findsOneWidget);
    expect(find.text('SECTIONS'), findsOneWidget);
    expect(find.text('PAGES'), findsOneWidget);
    expect(find.byTooltip('Add text box'), findsOneWidget);
    expect(find.byTooltip('Undo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('text survives page switching and saves are debounced', (
    tester,
  ) async {
    final store = MemoryStore(fixture());
    await openApp(tester, store);
    await tester.tap(find.byTooltip('Add text box'));
    await tester.pump();
    await tester.enterText(
      find.byType(TextField).last,
      'Site inspection notes',
    );
    await tester.pump();
    expect(store.saves, 0);
    await tester.tap(find.widgetWithText(ListTile, 'Second page'));
    await tester.pump();
    expect(store.workspace.page.texts, isEmpty);
    await tester.tap(find.widgetWithText(ListTile, 'First page'));
    await tester.pump();
    expect(store.workspace.page.texts.single.text, 'Site inspection notes');
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.saves, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'stylus strokes support undo and redo independently of other pages',
    (tester) async {
      final store = MemoryStore(fixture());
      await openApp(tester, store);
      await tester.tap(find.text('Draw'));
      await tester.pump();
      final start =
          tester.getTopLeft(find.byType(NoteCanvas)) + const Offset(120, 100);
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveBy(const Offset(80, 20));
      await gesture.up();
      await tester.pump();
      expect(store.workspace.page.strokes, hasLength(1));
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(store.workspace.page.strokes, isEmpty);
      await tester.tap(find.byTooltip('Redo'));
      await tester.pump();
      expect(store.workspace.page.strokes, hasLength(1));
      await tester.tap(find.widgetWithText(ListTile, 'Second page'));
      await tester.pump();
      expect(store.workspace.page.strokes, isEmpty);
      await tester.tap(find.widgetWithText(ListTile, 'First page'));
      await tester.pump();
      expect(store.workspace.page.strokes, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('touch navigation does not add accidental ink', (tester) async {
    final store = MemoryStore(fixture());
    await openApp(tester, store);
    await tester.tap(find.text('Draw'));
    await tester.pump();
    final start =
        tester.getTopLeft(find.byType(NoteCanvas)) + const Offset(100, 100);
    final gesture = await tester.startGesture(
      start,
      kind: PointerDeviceKind.touch,
    );
    await gesture.moveBy(const Offset(70, 60));
    await gesture.up();
    await tester.pump();
    expect(store.workspace.page.strokes, isEmpty);
  });

  testWidgets('search finds text on a different page', (tester) async {
    final workspace = fixture();
    workspace.section.pages.last.texts.add(
      NoteText(text: 'Pump controller wiring'),
    );
    await openApp(tester, MemoryStore(workspace));
    await tester.enterText(find.byType(TextField).first, 'controller');
    await tester.pump();
    expect(find.widgetWithText(ListTile, 'Second page'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'First page'), findsNothing);
  });

  testWidgets(
    'notebook and section naming dialogs have valid navigator context',
    (tester) async {
      final store = MemoryStore(fixture());
      await openApp(tester, store);
      await tester.tap(find.byTooltip('New section'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Workshop');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.workspace.section.name, 'Workshop');
      await tester.tap(find.byTooltip('New notebook'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Projects');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.workspace.notebook.name, 'Projects');
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows save failures without dropping open edits', (
    tester,
  ) async {
    final store = MemoryStore(fixture())..failSave = true;
    await openApp(tester, store);
    await tester.tap(find.byTooltip('Add text box'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.text('Retry save'), findsOneWidget);
    expect(store.workspace.page.texts, hasLength(1));
    store.failSave = false;
    await tester.tap(find.text('Retry save'));
    await tester.pumpAndSettle();
    expect(find.text('Retry save'), findsNothing);
    expect(store.saves, 1);
  });

  testWidgets('phone layout has a drawer and no overflow', (tester) async {
    await openApp(tester, MemoryStore(fixture()), size: const Size(360, 780));
    expect(find.byTooltip('Open navigation menu'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    expect(find.text('SECTIONS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
