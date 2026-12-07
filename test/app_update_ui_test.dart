import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
// Match the production SDK facade.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:notebook_pro/main.dart';
import 'package:notebook_pro/services/app_update_service.dart';
import 'package:notebook_pro/widgets/note_canvas.dart';

import 'widget_test.dart' show MemoryStore, fixture;

AppUpdate nextUpdate() => AppUpdate(
  version: '1.2.3',
  tag: 'v1.2.3',
  title: 'Poppy’s Notes 1.2.3',
  notes: 'Improvements in this release.',
  releaseUrl: Uri.parse(
    'https://github.com/tlorne96/PoppysNotes/releases/tag/v1.2.3',
  ),
  downloadUri: Uri.parse(
    'https://github.com/tlorne96/PoppysNotes/releases/download/v1.2.3/PoppysNotes-1.2.3-arm64-release.apk',
  ),
  assetName: 'PoppysNotes-1.2.3-arm64-release.apk',
  sha256: 'ab' * 32,
  bytes: 22352841,
  prerelease: true,
);

class FakeUpdates implements UpdateClient {
  FakeUpdates({this.available, this.isSupported = true});
  AppUpdate? available;
  @override
  final bool isSupported;
  bool allowed = true;
  int checks = 0;
  int downloads = 0;
  int installs = 0;
  int permissionRequests = 0;
  int disposals = 0;
  Object? checkError;
  Object? downloadError;
  Completer<PreparedUpdate>? pendingDownload;
  UpdateCancellation? activeCancellation;

  @override
  Future<InstalledApp> installedApp() async => InstalledApp(
    versionName: '1.2.2',
    versionCode: 2006,
    abi: 'arm64-v8a',
    updateDirectory: 'updates',
  );

  @override
  Future<AppUpdate?> check() async {
    checks++;
    if (checkError != null) throw checkError!;
    return available;
  }

  @override
  Future<PreparedUpdate> download(
    AppUpdate update, {
    required void Function(int, int) onProgress,
    required UpdateCancellation cancellation,
  }) async {
    downloads++;
    activeCancellation = cancellation;
    onProgress(512, update.bytes);
    if (pendingDownload != null) return pendingDownload!.future;
    if (downloadError != null) throw downloadError!;
    onProgress(update.bytes, update.bytes);
    return PreparedUpdate(update: update, file: File('updates/verified.apk'));
  }

  @override
  Future<bool> canInstallUpdates() async => allowed;
  @override
  Future<void> requestInstallPermission() async {
    permissionRequests++;
  }

  @override
  Future<void> install(PreparedUpdate update) async {
    installs++;
  }

  @override
  void dispose() {
    disposals++;
    activeCancellation?.cancel();
  }
}

Future<MemoryStore> openUpdaterApp(
  WidgetTester tester,
  FakeUpdates updates, {
  Size size = const Size(600, 960),
  MemoryStore? store,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final memory = store ?? MemoryStore(fixture());
  await tester.pumpWidget(MyApp(store: memory, updates: updates));
  await tester.pumpAndSettle();
  return memory;
}

Future<void> openUpdateMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Notebook actions'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Check for updates'));
  await tester.pumpAndSettle();
  expect(find.text('App updates'), findsOneWidget);
}

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'notebook_pro.auto_updates': false,
    }),
  );

  testWidgets(
    'manual check shows up-to-date without downloading or editing notes',
    (tester) async {
      final updates = FakeUpdates();
      final store = await openUpdaterApp(tester, updates);
      await tester.pump(const Duration(seconds: 10));
      expect(updates.checks, 0);
      await openUpdateMenu(tester);
      expect(find.textContaining('You’re up to date'), findsOneWidget);
      expect(updates.checks, 1);
      expect(updates.downloads, 0);
      expect(store.saves, 0);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        updates.disposals,
        0,
        reason: 'Closing the dialog must not dispose the app update client',
      );
    },
  );

  testWidgets(
    'available preview requires separate download and install choices',
    (tester) async {
      final updates = FakeUpdates(available: nextUpdate());
      await openUpdaterApp(tester, updates);
      await openUpdateMenu(tester);
      expect(find.text('Version 1.2.3 — preview'), findsOneWidget);
      expect(find.text('Download update'), findsOneWidget);
      expect(updates.downloads, 0);
      expect(updates.installs, 0);
      await tester.tap(find.text('Download update'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Downloaded and verified'), findsOneWidget);
      expect(updates.downloads, 1);
      expect(updates.installs, 0);
      await tester.tap(find.text('Install update'));
      await tester.pumpAndSettle();
      expect(updates.installs, 1);
      expect(
        find.textContaining('Android’s installer was opened'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cancel during download aborts the operation and never installs',
    (tester) async {
      final updates = FakeUpdates(available: nextUpdate())
        ..pendingDownload = Completer<PreparedUpdate>();
      await openUpdaterApp(tester, updates);
      await openUpdateMenu(tester);
      await tester.tap(find.text('Download update'));
      await tester.pump();
      expect(find.textContaining('Downloading:'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(updates.activeCancellation!.isCancelled, isTrue);
      updates.pendingDownload!.complete(
        PreparedUpdate(update: nextUpdate(), file: File('updates/late.apk')),
      );
      await tester.pump();
      expect(find.text('App updates'), findsNothing);
      expect(updates.installs, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'permission flow opens settings but installation still needs another tap',
    (tester) async {
      final updates = FakeUpdates(available: nextUpdate())..allowed = false;
      await openUpdaterApp(tester, updates);
      await openUpdateMenu(tester);
      await tester.tap(find.text('Download update'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow installation'));
      await tester.pumpAndSettle();
      expect(updates.permissionRequests, 1);
      expect(updates.installs, 0);
      updates.allowed = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Install update'), findsOneWidget);
      expect(updates.installs, 0);
      await tester.tap(find.text('Install update'));
      await tester.pumpAndSettle();
      expect(updates.installs, 1);
    },
  );

  testWidgets('unsaved-note failure blocks the installer', (tester) async {
    final updates = FakeUpdates(available: nextUpdate());
    final store = MemoryStore(fixture())..failSave = true;
    await openUpdaterApp(tester, updates, store: store);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Text'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add text box'));
    await tester.pump();
    await tester.enterText(
      find.byType(TextField).last,
      'Do not lose these notes',
    );
    await tester.pump();
    await openUpdateMenu(tester);
    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install update'));
    await tester.pumpAndSettle();
    expect(updates.installs, 0);
    expect(
      find.textContaining('Your notes could not be saved'),
      findsOneWidget,
    );
    expect(store.workspace.page.texts.single.text, 'Do not lose these notes');
  });

  testWidgets('offline check fails safely and retry works', (tester) async {
    final updates = FakeUpdates()
      ..checkError = const SocketException('Offline');
    final store = await openUpdaterApp(tester, updates);
    await openUpdateMenu(tester);
    expect(
      find.textContaining('Your notes still work offline'),
      findsOneWidget,
    );
    updates.checkError = null;
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('You’re up to date'), findsOneWidget);
    expect(updates.checks, 2);
    expect(store.saves, 0);
  });

  testWidgets('controlled service errors explain rate limits safely', (
    tester,
  ) async {
    final updates = FakeUpdates()
      ..checkError = const UpdateException(
        'GitHub rate limit reached. Try again later.',
      );
    final store = await openUpdaterApp(tester, updates);
    await openUpdateMenu(tester);
    expect(find.textContaining('GitHub rate limit reached'), findsOneWidget);
    expect(find.textContaining('nothing was installed'), findsOneWidget);
    expect(updates.downloads, 0);
    expect(store.saves, 0);
  });

  testWidgets('failed APK verification offers retry without install', (
    tester,
  ) async {
    final updates = FakeUpdates(available: nextUpdate())
      ..downloadError = const FormatException('Bad hash');
    await openUpdaterApp(tester, updates);
    await openUpdateMenu(tester);
    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('did not pass validation'), findsOneWidget);
    expect(updates.installs, 0);
    updates.downloadError = null;
    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();
    expect(updates.downloads, 2);
    expect(find.text('Install update'), findsOneWidget);
    expect(updates.installs, 0);
  });

  testWidgets('automatic idle check only notifies and is rate-limited', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'notebook_pro.auto_updates': true});
    final updates = FakeUpdates(available: nextUpdate());
    await openUpdaterApp(tester, updates);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(updates.checks, 1);
    expect(find.text('View update'), findsOneWidget);
    expect(find.text('App updates'), findsNothing);
    expect(updates.downloads, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(updates.checks, 1);
  });

  testWidgets(
    'automatic check is postponed throughout an active S Pen stroke',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'notebook_pro.auto_updates': true,
      });
      final updates = FakeUpdates(available: nextUpdate());
      await openUpdaterApp(tester, updates);
      final origin = tester.getTopLeft(find.byType(NoteCanvas));
      final pen = await tester.startGesture(
        origin + const Offset(120, 110),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(80, 20));
      await tester.pump(const Duration(seconds: 7));
      expect(updates.checks, 0);
      expect(find.text('View update'), findsNothing);
      await pen.up();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      expect(updates.checks, 1);
      expect(updates.downloads, 0);
    },
  );

  testWidgets(
    'automatic preference is saved without changing notebook history',
    (tester) async {
      final updates = FakeUpdates();
      final store = await openUpdaterApp(tester, updates);
      await openUpdateMenu(tester);
      await tester.tap(find.byKey(const ValueKey('automatic-update-checks')));
      await tester.pumpAndSettle();
      expect(
        (await SharedPreferences.getInstance()).getBool(
          'notebook_pro.auto_updates',
        ),
        isTrue,
      );
      expect(store.saves, 0);
    },
  );

  testWidgets(
    'unsupported desktop update UI is clear and performs no network work',
    (tester) async {
      final updates = FakeUpdates(isSupported: false);
      await openUpdaterApp(tester, updates);
      await openUpdateMenu(tester);
      expect(
        find.textContaining('available in the Android app'),
        findsOneWidget,
      );
      expect(updates.checks, 0);
      expect(find.text('Download update'), findsNothing);
    },
  );

  testWidgets('update dialog fits a small phone', (tester) async {
    final updates = FakeUpdates(available: nextUpdate());
    await openUpdaterApp(tester, updates, size: const Size(360, 640));
    await openUpdateMenu(tester);
    expect(find.text('Download update'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
