import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
// Keep the SDK facade aligned with production code.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notebook_pro/main.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/services/workspace_store.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

class PreviewStore extends WorkspaceStore {
  PreviewStore(this.workspace) : super(directory: Directory.systemTemp);
  Workspace workspace;
  @override
  Future<LoadResult> load() async => LoadResult(workspace: workspace);
  @override
  Future<void> save(Workspace workspace) async {
    this.workspace = workspace;
  }
}

Future<Uint8List> sampleImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 200, 120),
    Paint()..color = const Color(0xffdce8e0),
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTWH(28, 22, 145, 76),
      const Radius.circular(8),
    ),
    Paint()..color = const Color(0xff2e6b56),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(200, 120);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<PreviewStore> open(WidgetTester tester, {NotePage? page}) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = PreviewStore(
      Workspace(
        notebooks: [
          Notebook(
            sections: [
              NoteSection(pages: [page ?? NotePage()]),
            ],
          ),
        ],
      ),
    );
    await tester.pumpWidget(MyApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();
    return store;
  }

  Future<void> stroke(WidgetTester tester, Offset from, Offset delta) async {
    final gesture = await tester.startGesture(
      tester.getTopLeft(find.byType(NoteCanvas)) + from,
      kind: PointerDeviceKind.stylus,
    );
    await gesture.moveBy(delta);
    await gesture.up();
    await tester.pump();
  }

  testWidgets('tapping the paper creates an editable positioned text box', (
    tester,
  ) async {
    final store = await open(tester);
    await tester.tapAt(
      tester.getTopLeft(find.byType(NoteCanvas)) + const Offset(100, 110),
    );
    await tester.pump();
    expect(store.workspace.page.texts, hasLength(1));
    await tester.enterText(
      find.byType(TextField).last,
      'A note at this position',
    );
    await tester.pump();
    expect(store.workspace.page.texts.single.text, 'A note at this position');
    expect(store.workspace.page.texts.single.x, greaterThan(0));
  });

  testWidgets('whole stroke eraser supports undo', (tester) async {
    final store = await open(tester);
    await tester.tap(find.text('Draw'));
    await tester.pump();
    await stroke(tester, const Offset(110, 120), const Offset(100, 0));
    expect(store.workspace.page.strokes, hasLength(1));
    await tester.tap(find.text('Erase'));
    await tester.pump();
    await stroke(tester, const Offset(150, 120), Offset.zero);
    expect(store.workspace.page.strokes, isEmpty);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(store.workspace.page.strokes, hasLength(1));
  });

  testWidgets('partial erase splits a line instead of joining across its gap', (
    tester,
  ) async {
    final store = await open(tester);
    await tester.tap(find.text('Draw'));
    await tester.pump();
    await stroke(tester, const Offset(110, 120), const Offset(120, 0));
    await tester.tap(find.text('Erase'));
    await tester.pump();
    await tester.tap(find.text('Partial eraser'));
    await tester.pump();
    await stroke(tester, const Offset(170, 120), Offset.zero);
    expect(store.workspace.page.strokes, hasLength(2));
    expect(
      store.workspace.page.strokes.first.points.last.x,
      lessThan(store.workspace.page.strokes.last.points.first.x),
    );
  });

  testWidgets('image import embeds pixels and supports page history', (
    tester,
  ) async {
    final store = await open(tester);
    final bytes = await tester.runAsync(sampleImage);
    final state = tester.state<NoteCanvasState>(find.byType(NoteCanvas));
    await tester.runAsync(() => state.addImage(bytes!));
    await tester.pumpAndSettle();
    expect(store.workspace.page.images, hasLength(1));
    expect(store.workspace.page.images.single.bytes, isNotEmpty);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(store.workspace.page.images, isEmpty);
    await tester.tap(find.byTooltip('Redo'));
    await tester.pump();
    expect(store.workspace.page.images, hasLength(1));
  });

  testWidgets('duplicate page gets independent content IDs', (tester) async {
    final source = NotePage(
      title: 'Original',
      texts: [NoteText(text: 'Keep this')],
    );
    final store = await open(tester, page: source);
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate page'));
    await tester.pumpAndSettle();
    expect(store.workspace.section.pages, hasLength(2));
    expect(store.workspace.page.id, isNot(source.id));
    expect(store.workspace.page.texts.single.id, isNot(source.texts.single.id));
    store.workspace.page.texts.single.text = 'Changed copy';
    expect(source.texts.single.text, 'Keep this');
  });

  testWidgets('render desktop and phone previews when requested', (
    tester,
  ) async {
    final output = Platform.environment['POPPYS_PREVIEW_DIR'];
    if (output == null) return;
    await tester.runAsync(() async {
      final fontFile = File(r'C:\Windows\Fonts\segoeui.ttf');
      if (await fontFile.exists()) {
        final bytes = await fontFile.readAsBytes();
        final font = FontLoader('Roboto')
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await font.load();
      }
      await Directory(output).create(recursive: true);
    });
    final iconFont = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await iconFont.load();
    final page = NotePage(
      title: 'Workshop ideas',
      background: 'ruled',
      texts: [
        NoteText(
          x: 60,
          y: 80,
          width: 620,
          text: 'Everything for this project, in one place.',
          fontSize: 32,
          bold: true,
        ),
        NoteText(
          x: 60,
          y: 210,
          width: 610,
          text: 'Keep photos, handwritten sketches and typed notes together.\n\nNext visit\n• Check mounting clearance\n• Record dimensions\n• Add inspection photos',
          fontSize: 26,
        ),
      ],
      strokes: [
        InkStroke(
          points: [
            const InkPoint(x: 70, y: 510),
            const InkPoint(x: 230, y: 490),
            const InkPoint(x: 410, y: 515),
          ],
          color: 0xffb64242,
          width: 5,
        ),
      ],
    );
    final store = PreviewStore(
      Workspace(
        notebooks: [
          Notebook(
            name: 'Field notebook',
            sections: [
              NoteSection(
                name: 'Workshop',
                color: 0xff7854ac,
                pages: [
                  page,
                  NotePage(title: 'Site inspection'),
                  NotePage(title: 'Measurements'),
                ],
              ),
              NoteSection(name: 'Ideas', color: 0xff2e6b56),
              NoteSection(name: 'Reference', color: 0xff267da0),
            ],
          ),
        ],
      ),
    );
    final boundary = GlobalKey();
    final views = {
      'desktop': const Size(1280, 900),
      'phone': const Size(390, 844),
      'tablet-portrait': const Size(600, 960),
      'tablet-landscape': const Size(960, 600),
    };
    for (final entry in views.entries) {
      final view = entry.value;
      tester.view.physicalSize = view;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MyApp(store: store),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final rendered =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await rendered.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$output/${entry.key}.png')
            .writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
