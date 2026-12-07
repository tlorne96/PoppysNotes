import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/services/workspace_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Cover the former page edge and every far-away quadrant. Each stroke remains
// only 0.2 scene units across, even beside coordinates of magnitude 500000.
const List<InkPoint> _anchors = <InkPoint>[
  InkPoint(x: -1600.1, y: -2200.1),
  InkPoint(x: 1600.1, y: 2200.1),
  InkPoint(x: -500000, y: -500000),
  InkPoint(x: -500000, y: 499999.8),
  InkPoint(x: 499999.8, y: -500000),
  InkPoint(x: 499999.8, y: 499999.8),
];

Uint8List _imageBytes() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
  '/x8AAwMCAO+jr1kAAAAASUVORK5CYII=',
);

Workspace _largeWorkspace() {
  final NotePage page = NotePage(
    id: 'large-page',
    title: 'Tiny handwriting far from the origin',
    background: 'grid',
    strokes: <InkStroke>[
      for (int i = 0; i < _anchors.length; i++)
        InkStroke(
          id: 'far-stroke-$i',
          width: 0.1,
          opacity: 0.65,
          points: <InkPoint>[
            InkPoint(x: _anchors[i].x, y: _anchors[i].y, pressure: 0.1),
            InkPoint(
              x: _anchors[i].x + 0.1,
              y: _anchors[i].y + 0.1,
              pressure: 0.35,
            ),
            InkPoint(
              x: _anchors[i].x + 0.2,
              y: _anchors[i].y + 0.2,
              pressure: 0.8,
            ),
          ],
        ),
    ],
    texts: <NoteText>[
      for (int i = 0; i < _anchors.length; i++)
        NoteText(
          id: 'far-text-$i',
          x: _anchors[i].x,
          y: _anchors[i].y,
          width: 120.25,
          text: 'Annotation $i: tiny ink\nPoppy’s café',
          fontSize: 14.5,
          bold: i.isEven,
        ),
    ],
    images: <NoteImage>[
      for (int i = 0; i < _anchors.length; i++)
        NoteImage(
          id: 'far-image-$i',
          bytes: _imageBytes(),
          x: _anchors[i].x,
          y: _anchors[i].y,
          width: 80.25,
          height: 60.5,
        ),
    ],
  );
  return Workspace(
    notebooks: <Notebook>[
      Notebook(
        id: 'large-notebook',
        name: 'Large canvas notebook',
        sections: <NoteSection>[
          NoteSection(
            id: 'large-section',
            name: 'Far-away notes',
            pages: <NotePage>[
              NotePage(id: 'origin-page', title: 'Origin'),
              page,
            ],
          ),
        ],
      ),
    ],
    currentNotebookId: 'large-notebook',
    currentSectionId: 'large-section',
    currentPageId: page.id,
  );
}

Object? _withoutIdentity(Object? value) {
  if (value is Map<String, dynamic>) {
    return <String, Object?>{
      for (final MapEntry<String, dynamic> entry in value.entries)
        if (!<String>{
          'id',
          'currentNotebookId',
          'currentSectionId',
          'currentPageId',
        }.contains(entry.key))
          entry.key: _withoutIdentity(entry.value),
    };
  }
  if (value is List) {
    return value.map<Object?>(_withoutIdentity).toList();
  }
  return value;
}

Set<String> _ids(Workspace workspace) => <String>{
  for (final Notebook notebook in workspace.notebooks) ...<String>{
    notebook.id,
    for (final NoteSection section in notebook.sections) ...<String>{
      section.id,
      for (final NotePage page in section.pages) ...<String>{
        page.id,
        ...page.strokes.map((InkStroke stroke) => stroke.id),
        ...page.texts.map((NoteText text) => text.id),
        ...page.images.map((NoteImage image) => image.id),
      },
    },
  },
};

void _expectTinyInk(NotePage page) {
  expect(page.strokes, hasLength(_anchors.length));
  for (int i = 0; i < _anchors.length; i++) {
    final InkStroke stroke = page.strokes[i];
    expect(stroke.width, 0.1);
    expect(stroke.points, hasLength(3));
    expect(stroke.points.first.x, _anchors[i].x);
    expect(stroke.points.first.y, _anchors[i].y);
    expect(
      stroke.points.map((InkPoint point) => point.pressure),
      orderedEquals(<double>[0.1, 0.35, 0.8]),
    );
    for (int j = 1; j < stroke.points.length; j++) {
      expect(stroke.points[j].x - stroke.points[j - 1].x, closeTo(0.1, 1e-9));
      expect(stroke.points[j].y - stroke.points[j - 1].y, closeTo(0.1, 1e-9));
    }
  }
}

void _expectFarSelection(Workspace workspace) {
  expect(workspace.currentNotebookId, workspace.notebook.id);
  expect(workspace.currentSectionId, workspace.section.id);
  expect(workspace.currentPageId, workspace.section.pages[1].id);
  expect(workspace.page.title, 'Tiny handwriting far from the origin');
}

void _editFarPage(NotePage page) {
  page.strokes.first.points[1] = const InkPoint(
    x: 499999.9,
    y: -499999.9,
    pressure: 0.65,
  );
  page.strokes.first.width = 0.05;
  page.texts.first
    ..x = 499999.9
    ..y = -499999.9
    ..text = 'Edited far-away annotation';
  page.images.first
    ..x = -499999.9
    ..y = 499999.9
    ..width = 75.25
    ..height = 55.5;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('large canvas model preservation', () {
    test('standalone ink readers retain sub-unit detail in every quadrant', () {
      final NotePage source = _largeWorkspace().page;
      final NotePage restored = NotePage.fromJson(source.toJson());
      _expectTinyInk(restored);
      expect(restored.toJson(), source.toJson());
      for (final InkStroke stroke in source.strokes) {
        expect(InkStroke.fromJson(stroke.toJson()).toJson(), stroke.toJson());
        for (final InkPoint point in stroke.points) {
          expect(InkPoint.fromJson(point.toJson()).toJson(), point.toJson());
        }
      }
    });

    test(
      'typed text and embedded images retain far-away positions and sizes',
      () {
        final NotePage page = _largeWorkspace().page;
        for (int i = 0; i < _anchors.length; i++) {
          final NoteText text = NoteText.fromJson(page.texts[i].toJson());
          final NoteImage image = NoteImage.fromJson(page.images[i].toJson());
          expect(text.toJson(), page.texts[i].toJson());
          expect(image.toJson(), page.images[i].toJson());
          expect(text.x, _anchors[i].x);
          expect(text.y, _anchors[i].y);
          expect(text.width, 120.25);
          expect(text.fontSize, 14.5);
          expect(image.x, _anchors[i].x);
          expect(image.y, _anchors[i].y);
          expect(image.width, 80.25);
          expect(image.height, 60.5);
          expect(image.bytes, orderedEquals(_imageBytes()));
        }
      },
    );

    test('schema 4 JSON roundtrip retains tiny ink, objects and selection', () {
      final Workspace source = _largeWorkspace();
      final Map<String, dynamic> before = source.toJson();
      final Workspace restored = Workspace.fromJson(
        jsonDecode(jsonEncode(before)) as Map<String, dynamic>,
      );
      expect(restored.toJson()['schemaVersion'], 4);
      expect(restored.toJson(), before);
      _expectTinyInk(restored.page);
      _expectFarSelection(restored);
    });

    test(
      'workspace copy keeps precision and isolates mutable far-away objects',
      () {
        final Workspace source = _largeWorkspace();
        final Map<String, dynamic> before = source.toJson();
        final Workspace copy = source.copy();
        expect(copy.toJson(), before);
        expect(_ids(copy), _ids(source));
        _expectTinyInk(copy.page);
        _expectFarSelection(copy);
        expect(
          copy.page.images.first.bytes,
          same(source.page.images.first.bytes),
        );
        _editFarPage(source.page);
        expect(copy.toJson(), before);
        expect(source.toJson(), isNot(before));
      },
    );

    test(
      'workspace fork changes identity without moving or rounding content',
      () {
        final Workspace source = _largeWorkspace();
        final Map<String, dynamic> before = source.toJson();
        final Workspace fork = source.fork();
        expect(_withoutIdentity(fork.toJson()), _withoutIdentity(before));
        expect(_ids(fork), hasLength(_ids(source).length));
        expect(_ids(fork).intersection(_ids(source)), isEmpty);
        _expectTinyInk(fork.page);
        _expectFarSelection(fork);
        expect(Workspace.fromJson(fork.toJson()).toJson(), fork.toJson());
        _editFarPage(fork.page);
        expect(source.toJson(), before);
      },
    );

    test(
      'page history restores exact far-away ink, text and image snapshots',
      () {
        NotePage page = _largeWorkspace().page;
        final Uint8List imageBytes = page.images.first.bytes;
        final Map<String, dynamic> before = page.toJson();
        final PageHistory history = PageHistory();
        history.recordBefore(page);
        _editFarPage(page);
        final Map<String, dynamic> edited = page.toJson();

        page = history.undo(page)!;
        expect(page.toJson(), before);
        _expectTinyInk(page);
        expect(page.images.first.bytes, same(imageBytes));
        expect(history.canRedo, isTrue);
        // Returned mutable content must not corrupt the captured redo snapshot.
        page.strokes.first.points.clear();
        page.texts.first.x = -499999.75;
        page.images.first.y = -499999.75;
        page = history.redo(page)!;
        expect(page.toJson(), edited);
        expect(page.strokes.first.width, 0.05);
        expect(page.strokes.first.points[1].pressure, 0.65);
        expect(page.images.first.bytes, same(imageBytes));
        expect(NotePage.fromJson(page.toJson()).toJson(), edited);
        expect(history.canRedo, isFalse);
      },
    );

    test(
      'finite coordinate guard remains inclusive at plus or minus ten million',
      () {
        for (final double coordinate in <double>[-10000000, 10000000]) {
          final InkPoint point = InkPoint(x: coordinate, y: coordinate);
          final NoteText text = NoteText(x: coordinate, y: coordinate);
          final NoteImage image = NoteImage(
            bytes: _imageBytes(),
            x: coordinate,
            y: coordinate,
          );
          expect(InkPoint.fromJson(point.toJson()).toJson(), point.toJson());
          expect(NoteText.fromJson(text.toJson()).toJson(), text.toJson());
          expect(NoteImage.fromJson(image.toJson()).toJson(), image.toJson());
        }
        for (final double coordinate in <double>[
          -10000000.1,
          10000000.1,
          double.nan,
          double.infinity,
          double.negativeInfinity,
        ]) {
          expect(
            () => InkPoint.fromJson(InkPoint(x: coordinate, y: 0).toJson()),
            throwsFormatException,
          );
          expect(
            () => NoteText.fromJson(NoteText(x: 0, y: coordinate).toJson()),
            throwsFormatException,
          );
          expect(
            () => NoteImage.fromJson(
              NoteImage(bytes: _imageBytes(), x: coordinate, y: 0).toJson(),
            ),
            throwsFormatException,
          );
        }
      },
    );
  });

  group('large canvas offline storage preservation', () {
    late Directory directory;
    late SharedPreferences preferences;
    late WorkspaceStore store;

    File file(String name) =>
        File('${directory.path}${Platform.pathSeparator}$name');

    setUp(() async {
      // Keep every file inside a uniquely created, test-owned directory under
      // the repository, never the application's real support directory.
      directory = await Directory.current.createTemp(
        '.large_canvas_model_test_',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      SharedPreferences.setMockInitialValues(<String, Object>{});
      preferences = await SharedPreferences.getInstance();
      store = WorkspaceStore(directory: directory, preferences: preferences);
    });

    test(
      'durable saves and reloads retain precise current and recovery snapshots',
      () async {
        final Workspace source = _largeWorkspace();
        final Map<String, dynamic> before = source.toJson();
        final Future<void> saving = store.save(source);
        // save must capture these small coordinates and widths before yielding.
        _editFarPage(source.page);
        await saving;

        final LoadResult loaded = await WorkspaceStore(
          directory: directory,
          preferences: preferences,
        ).load();
        expect(loaded.warnings, isEmpty);
        expect(loaded.workspace.toJson(), before);
        _expectTinyInk(loaded.workspace.page);
        _expectFarSelection(loaded.workspace);
        expect(jsonDecode(await file('workspace.json').readAsString()), before);
        expect(
          jsonDecode(await file('workspace.backup.json').readAsString()),
          before,
        );
        expect(await file('workspace.tmp.json').exists(), isFalse);

        final Map<String, dynamic> edited = source.toJson();
        await store.save(source);
        final LoadResult reloaded = await WorkspaceStore(
          directory: directory,
          preferences: preferences,
        ).load();
        expect(reloaded.warnings, isEmpty);
        expect(reloaded.workspace.toJson(), edited);
        expect(
          jsonDecode(await file('workspace.backup.json').readAsString()),
          before,
        );
        expect(preferences.getKeys(), isEmpty);
      },
    );

    test(
      'portable export and file import preserve far-away detail with fresh IDs',
      () async {
        final Workspace source = _largeWorkspace();
        final Map<String, dynamic> before = source.toJson();
        final Uint8List exported = store.exportBackup(source);
        await file('portable-backup.json').writeAsBytes(exported, flush: true);
        final Map<String, dynamic> envelope =
            jsonDecode(utf8.decode(exported)) as Map<String, dynamic>;
        expect(envelope['format'], 'poppys-notes');
        expect(envelope['version'], 1);
        expect(envelope['workspace'], before);
        expect(source.toJson(), before);
        final Set<String> sourceIds = _ids(source);
        _editFarPage(source.page);

        final Workspace imported = store.importBackup(
          await file('portable-backup.json').readAsBytes(),
        );
        expect(_withoutIdentity(imported.toJson()), _withoutIdentity(before));
        expect(imported.toJson()['schemaVersion'], 4);
        expect(_ids(imported), hasLength(sourceIds.length));
        expect(_ids(imported).intersection(sourceIds), isEmpty);
        _expectTinyInk(imported.page);
        _expectFarSelection(imported);
        for (final NoteImage image in imported.page.images) {
          expect(image.bytes, orderedEquals(_imageBytes()));
        }
        expect(await directory.list().length, 1);
        expect(preferences.getKeys(), isEmpty);

        // Imported content must also survive the durable storage validator.
        await store.save(imported);
        final LoadResult reloaded = await WorkspaceStore(
          directory: directory,
          preferences: preferences,
        ).load();
        expect(reloaded.warnings, isEmpty);
        expect(reloaded.workspace.toJson(), imported.toJson());
        _expectTinyInk(reloaded.workspace.page);
      },
    );
  });
}
