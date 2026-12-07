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

import 'app_update_ui_test.dart' show FakeUpdates, nextUpdate, openUpdateMenu;
import 'widget_test.dart' show MemoryStore, fixture;

void main() {
  testWidgets('render actual update offer and ready previews when requested', (
    tester,
  ) async {
    final output = Platform.environment['POPPYS_PREVIEW_DIR'];
    if (output == null) return;
    SharedPreferences.setMockInitialValues({
      'notebook_pro.auto_updates': false,
    });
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
    for (final entry in {
      'updater-tablet': const Size(600, 960),
      'updater-phone': const Size(360, 640),
    }.entries) {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      final boundary = GlobalKey();
      final updates = FakeUpdates(available: nextUpdate());
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MyApp(store: MemoryStore(fixture()), updates: updates),
        ),
      );
      await tester.pumpAndSettle();
      await openUpdateMenu(tester);
      for (final phase in ['offer', 'ready']) {
        if (phase == 'ready') {
          await tester.tap(find.text('Download update'));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        expect(updates.installs, 0);
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$output/${entry.key}-$phase.png')
              .writeAsBytes(png!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
