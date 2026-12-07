import 'dart:io';
import 'dart:ui' as ui;

// Match production's retained SDK facade.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:notebook_pro/main.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

import 'canvas_test.dart' show PreviewStore;

void main() {
  testWidgets('render precision-writing tablet previews when requested', (
    tester,
  ) async {
    final output = Platform.environment['POPPYS_PREVIEW_DIR'];
    if (output == null) return;
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(() async {
      final fontFile = File(r'C:\Windows\Fonts\segoeui.ttf');
      if (await fontFile.exists()) {
        final font = FontLoader('Roboto')
          ..addFont(
            Future.value(ByteData.sublistView(await fontFile.readAsBytes())),
          );
        await font.load();
      }
      await Directory(output).create(recursive: true);
    });
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    // Scripted ink fixture: the whole word is only ~14 page units wide,
    // drawn half a million units from the origin. No screenshot overlays.
    final lines = <List<Offset>>[
      [
        const Offset(1.6, 0),
        const Offset(1.2, 1.5),
        const Offset(0.9, 3),
        const Offset(0.9, 4),
        const Offset(1.5, 4.3),
        const Offset(2.5, 4),
      ],
      [const Offset(0, 1.6), const Offset(1.5, 1.4), const Offset(3, 1.3)],
      [
        const Offset(4.6, 1.7),
        const Offset(4.2, 3),
        const Offset(4.2, 4),
        const Offset(4.7, 4.2),
        const Offset(5.3, 4),
      ],
      [const Offset(4.9, 0.4)],
      [
        const Offset(6.3, 4.2),
        const Offset(6.8, 1.6),
        const Offset(7, 1.6),
        const Offset(6.8, 2.8),
        const Offset(7.8, 1.6),
        const Offset(8.5, 1.5),
        const Offset(9, 2.1),
        const Offset(8.6, 4.2),
      ],
      [
        const Offset(10.8, 1.6),
        const Offset(10.4, 2.8),
        const Offset(10.5, 3.8),
        const Offset(11.1, 4),
        const Offset(12.4, 2.4),
        const Offset(12.9, 1.6),
        const Offset(12.1, 4),
        const Offset(11.4, 5.8),
        const Offset(10.5, 6.4),
        const Offset(10, 6),
        const Offset(10.7, 5),
        const Offset(12.5, 4),
        const Offset(13.9, 3.6),
      ],
    ];
    for (final entry in {
      'precision-portrait': const Size(600, 960),
      'precision-landscape': const Size(960, 600),
    }.entries) {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      final page = NotePage(
        title: 'Precision writing',
        background: 'grid',
        strokes: [
          for (final line in lines)
            InkStroke(
              width: 0.1,
              color: 0xff265a8f,
              points: [
                for (final point in line)
                  InkPoint(
                    x: 500000 + point.dx,
                    y: -500000 + point.dy,
                    pressure: 0.85,
                  ),
              ],
            ),
        ],
      );
      final store = PreviewStore(
        Workspace(
          notebooks: [
            Notebook(
              name: 'Field notebook',
              sections: [
                NoteSection(name: 'Ideas', pages: [page]),
              ],
            ),
          ],
        ),
      );
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MyApp(store: store),
        ),
      );
      await tester.pumpAndSettle();
      tester.widget<Slider>(find.byType(Slider)).onChanged!(0);
      await tester.pump();
      final state = tester.state<NoteCanvasState>(find.byType(NoteCanvas));
      state.zoomTo(32);
      final center = tester
          .getSize(find.byType(NoteCanvas))
          .center(Offset.zero);
      state.panBy(center - state.pageToScreen(const Offset(500007, -499997)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(state.zoomScale, 32);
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
