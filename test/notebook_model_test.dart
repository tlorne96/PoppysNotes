import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:notebook_pro/models/notebook.dart';

Uint8List _imageBytes() =>
    Uint8List.fromList(<int>[137, 80, 78, 71, 13, 10, 26, 10]);

NotePage _populatedPage({
  String id = 'page-one',
  String title = 'Site notes',
}) => NotePage(
  id: id,
  title: title,
  background: 'grid',
  strokes: <InkStroke>[
    InkStroke(
      id: '$id-stroke',
      points: <InkPoint>[
        const InkPoint(x: 12.5, y: 30, pressure: 0.25),
        const InkPoint(x: 20, y: 41.5, pressure: 0.8),
      ],
      color: 0xff102030,
      width: 8.5,
      opacity: 0.4,
      penType: 'highlighter',
    ),
  ],
  texts: <NoteText>[
    NoteText(
      id: '$id-text',
      x: 90.5,
      y: 230,
      width: 800,
      text: 'Poppy’s notes\nA second line: café / 日本語',
      fontSize: 32,
      bold: true,
    ),
  ],
  images: <NoteImage>[
    NoteImage(
      id: '$id-image',
      bytes: _imageBytes(),
      x: 20,
      y: 50,
      width: 400,
      height: 300,
    ),
  ],
);

Workspace _workspace() => Workspace(
  notebooks: <Notebook>[
    Notebook(
      id: 'notebook-one',
      name: 'Field notes',
      color: 0xff123456,
      sections: <NoteSection>[
        NoteSection(
          id: 'section-one',
          name: 'Daily',
          color: 0xff789abc,
          pages: <NotePage>[
            _populatedPage(),
            NotePage(id: 'page-two', title: 'Tomorrow'),
          ],
        ),
        NoteSection(
          id: 'section-two',
          name: 'Sketches',
          pages: <NotePage>[NotePage(id: 'page-three')],
        ),
      ],
    ),
    Notebook(
      id: 'notebook-two',
      name: 'Ideas',
      sections: <NoteSection>[
        NoteSection(
          id: 'section-three',
          pages: <NotePage>[_populatedPage(id: 'page-four')],
        ),
      ],
    ),
  ],
  currentNotebookId: 'notebook-two',
  currentSectionId: 'section-three',
  currentPageId: 'page-four',
);

Map<String, dynamic> _document() =>
    jsonDecode(jsonEncode(_workspace().toJson())) as Map<String, dynamic>;

Map<String, dynamic> _firstNotebook(Map<String, dynamic> document) =>
    (document['notebooks'] as List<dynamic>).first as Map<String, dynamic>;

Map<String, dynamic> _firstSection(Map<String, dynamic> document) =>
    (_firstNotebook(document)['sections'] as List<dynamic>).first
        as Map<String, dynamic>;

Map<String, dynamic> _firstPage(Map<String, dynamic> document) =>
    (_firstSection(document)['pages'] as List<dynamic>).first
        as Map<String, dynamic>;

Map<String, dynamic> _firstStroke(Map<String, dynamic> document) =>
    (_firstPage(document)['strokes'] as List<dynamic>).first
        as Map<String, dynamic>;

Map<String, dynamic> _firstText(Map<String, dynamic> document) =>
    (_firstPage(document)['texts'] as List<dynamic>).first
        as Map<String, dynamic>;

Map<String, dynamic> _firstImage(Map<String, dynamic> document) =>
    (_firstPage(document)['images'] as List<dynamic>).first
        as Map<String, dynamic>;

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

Map<String, dynamic> _legacy() => <String, dynamic>{
  'notebooks': <String>['Field Notes', 'Ideas'],
  'currentNotebook': 'Ideas',
  'currentPage': 1,
  'pages': <String, dynamic>{
    'Field Notes': <dynamic>[
      <String, dynamic>{
        'name': 'Inspection',
        'photo': r'C:\photos\site.png',
        'photoOffset': <String, dynamic>{'x': 0.5, 'y': 0.48},
        'photoScale': 0.72,
        'photoAspectRatio': 1.48,
        'canvasPan': <String, dynamic>{'x': 100, 'y': -45},
        'canvasZoom': 2,
        'canvasRotation': 0.5,
        'strokes': <dynamic>[
          <String, dynamic>{
            'points': <dynamic>[
              <String, dynamic>{'x': 0.25, 'y': 0.75},
              <String, dynamic>{'x': -0.1, 'y': 1.2},
            ],
            'type': 2,
            'color': 0xff334455,
            'width': 16,
            'opacity': 0.28,
          },
        ],
      },
    ],
    'Ideas': <dynamic>[
      <String, dynamic>{'name': 'First', 'photo': null, 'strokes': <dynamic>[]},
      <String, dynamic>{
        'name': 'Second',
        'photo': null,
        'strokes': <dynamic>[],
      },
    ],
  },
};

Map<String, dynamic> _legacyPage(Map<String, dynamic> legacy) =>
    ((legacy['pages'] as Map<String, dynamic>)['Field Notes'] as List<dynamic>)
            .first
        as Map<String, dynamic>;

void main() {
  group('defaults and serialization', () {
    test('starter has selectable notebook, section and page', () {
      final Workspace workspace = Workspace.starter();
      expect(pageWidth, 1600.0);
      expect(pageHeight, 2200.0);
      expect(workspace.notebooks, hasLength(1));
      expect(workspace.notebook.name, 'My notebook');
      expect(workspace.section.name, 'Notes');
      expect(workspace.page.title, 'Untitled page');
      expect(workspace.page.background, 'plain');
      expect(workspace.currentNotebookId, workspace.notebook.id);
      expect(workspace.currentSectionId, workspace.section.id);
      expect(workspace.currentPageId, workspace.page.id);
      expect(workspace.toJson()['schemaVersion'], 4);
    });

    test(
      'every constructor creates fresh default collections and identifiers',
      () {
        final Notebook first = Notebook();
        final Notebook second = Notebook();
        expect(first.id, isNot(second.id));
        expect(first.sections, isNot(same(second.sections)));
        expect(
          first.sections.first.pages,
          isNot(same(second.sections.first.pages)),
        );
        first.sections.first.pages.first.strokes.add(InkStroke());
        expect(second.sections.first.pages.first.strokes, isEmpty);
        final List<NotePage> supplied = <NotePage>[NotePage()];
        final NoteSection section = NoteSection(pages: supplied);
        supplied.clear();
        expect(section.pages, hasLength(1));
      },
    );

    test('newId is unique and accepted by strict readers', () {
      final Set<String> ids = <String>{for (int i = 0; i < 1000; i++) newId()};
      expect(ids, hasLength(1000));
      for (final String id in ids) {
        expect(NotePage.fromJson(NotePage(id: id).toJson()).id, id);
      }
    });

    test('portable schema 4 JSON roundtrips all content and selection', () {
      final Workspace original = _workspace();
      final String encoded = jsonEncode(original.toJson());
      final Workspace restored = Workspace.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );
      expect(restored.toJson(), original.toJson());
      expect(restored.notebook.name, 'Ideas');
      expect(restored.page.id, 'page-four');
      expect(
        restored.page.images.single.bytes,
        orderedEquals(original.page.images.single.bytes),
      );
      expect(
        restored.page.images.single.bytes,
        isNot(same(original.page.images.single.bytes)),
      );
      expect(restored.page.texts.single.text, contains('日本語'));
      expect(restored.page.strokes.single.points.first.pressure, 0.25);
      expect(encoded, isNot(contains(r'C:\photos')));
    });

    test('all standalone model readers roundtrip their serialized fields', () {
      final Workspace workspace = _workspace();
      final NotePage page = workspace.page;
      final InkPoint point = page.strokes.first.points.first;
      expect(InkPoint.fromJson(point.toJson()).toJson(), point.toJson());
      expect(
        InkStroke.fromJson(page.strokes.first.toJson()).toJson(),
        page.strokes.first.toJson(),
      );
      expect(
        NoteText.fromJson(page.texts.first.toJson()).toJson(),
        page.texts.first.toJson(),
      );
      expect(
        NoteImage.fromJson(page.images.first.toJson()).toJson(),
        page.images.first.toJson(),
      );
      expect(NotePage.fromJson(page.toJson()).toJson(), page.toJson());
      expect(
        NoteSection.fromJson(workspace.section.toJson()).toJson(),
        workspace.section.toJson(),
      );
      expect(
        Notebook.fromJson(workspace.notebook.toJson()).toJson(),
        workspace.notebook.toJson(),
      );
    });

    test('empty and single-point strokes are valid in-progress content', () {
      final InkStroke empty = InkStroke();
      expect(InkStroke.fromJson(empty.toJson()).points, isEmpty);
      empty.points.add(const InkPoint(x: 0, y: 0, pressure: 0));
      expect(InkStroke.fromJson(empty.toJson()).points, hasLength(1));
      expect(InkPoint.fromJson(<String, dynamic>{'x': 1, 'y': 2}).pressure, 1);
    });

    test('selection repair respects hierarchy and updates all IDs', () {
      final Workspace workspace = _workspace();
      workspace.currentNotebookId = 'missing-notebook';
      workspace.currentSectionId = 'missing-section';
      workspace.currentPageId = 'missing-page';
      expect(workspace.page.id, 'page-one');
      expect(workspace.currentNotebookId, 'notebook-one');
      expect(workspace.currentSectionId, 'section-one');
      expect(workspace.currentPageId, 'page-one');
      workspace.currentNotebookId = 'notebook-two';
      // The old section/page belong to another notebook and must be repaired.
      expect(workspace.notebook.id, 'notebook-two');
      expect(workspace.currentSectionId, 'section-three');
      expect(workspace.currentPageId, 'page-four');
    });

    test('reader repairs stale or null selection without dropping pages', () {
      final Map<String, dynamic> document = _document();
      document['currentNotebookId'] = null;
      document['currentSectionId'] = 'stale';
      document['currentPageId'] = null;
      final Workspace workspace = Workspace.fromJson(document);
      expect(workspace.page.id, 'page-one');
      expect(_ids(workspace), _ids(_workspace()));
    });

    test('removing selected content repairs to the first surviving page', () {
      final Workspace workspace = _workspace();
      workspace.notebooks.removeLast();
      expect(workspace.page.id, 'page-one');
      workspace.section.pages.removeAt(0);
      expect(workspace.page.id, 'page-two');
    });

    test(
      'no available hierarchy throws instead of silently inventing data',
      () {
        expect(() => Workspace(notebooks: <Notebook>[]), throwsStateError);
        final Workspace workspace = Workspace.starter();
        workspace.section.pages.clear();
        expect(() => workspace.page, throwsStateError);
      },
    );
  });

  group('independent snapshots', () {
    test('page copy owns every mutable list and content object', () {
      final NotePage original = _populatedPage();
      final Map<String, dynamic> before = original.toJson();
      final NotePage snapshot = original.copy();
      expect(snapshot.id, original.id);
      expect(snapshot.strokes, isNot(same(original.strokes)));
      expect(snapshot.strokes.first, isNot(same(original.strokes.first)));
      expect(
        snapshot.strokes.first.points,
        isNot(same(original.strokes.first.points)),
      );
      expect(snapshot.texts.first, isNot(same(original.texts.first)));
      expect(snapshot.images.first, isNot(same(original.images.first)));
      expect(snapshot.images.first.bytes, same(original.images.first.bytes));
      original.title = 'Renamed';
      original.background = 'ruled';
      original.strokes.first.points.clear();
      original.strokes.first.width = 40;
      original.strokes.first.color = 0;
      original.strokes.first.opacity = 1;
      original.strokes.first.penType = 'marker';
      original.texts.first.text = 'Changed';
      original.texts.first.bold = false;
      original.images.first.x = 999;
      original.images.first.width = 123;
      original.texts.clear();
      original.images.clear();
      expect(snapshot.toJson(), before);
    });

    test('separate pages do not share the supplied stroke lists', () {
      final List<InkStroke> strokes = <InkStroke>[InkStroke()];
      final NotePage first = NotePage(strokes: strokes);
      final NotePage second = NotePage(strokes: strokes);
      first.strokes.clear();
      expect(second.strokes, hasLength(1));
      expect(strokes, hasLength(1));
    });

    test(
      'workspace copy preserves IDs but deeply isolates mutable hierarchy',
      () {
        final Workspace original = _workspace();
        final Map<String, dynamic> before = original.toJson();
        final Workspace snapshot = original.copy();
        expect(snapshot.toJson(), before);
        expect(
          snapshot.page.images.single.bytes,
          same(original.page.images.single.bytes),
        );
        original.notebook.name = 'Changed';
        original.section.name = 'Changed';
        original.page.strokes.single.points.clear();
        original.page.texts.single.text = 'Changed';
        original.page.images.single.height = 42;
        original.notebooks.clear();
        expect(snapshot.toJson(), before);
      },
    );
  });

  group('per-page history', () {
    test(
      'undo and redo restore complete content and preserve image buffers',
      () {
        NotePage page = _populatedPage();
        final Uint8List bytes = page.images.single.bytes;
        final Map<String, dynamic> before = page.toJson();
        final PageHistory history = PageHistory();
        expect(history.canUndo, isFalse);
        expect(history.canRedo, isFalse);
        expect(history.undo(page), isNull);
        expect(history.redo(page), isNull);
        history.recordBefore(page);
        page.title = 'Edited';
        page.background = 'dots';
        page.strokes.single.points.add(const InkPoint(x: 400, y: 500));
        page.texts.single.text = 'New text';
        page.images.single.x = 200;
        final Map<String, dynamic> edited = page.toJson();
        expect(history.canUndo, isTrue);
        page = history.undo(page)!;
        expect(page.toJson(), before);
        expect(page.images.single.bytes, same(bytes));
        expect(history.canUndo, isFalse);
        expect(history.canRedo, isTrue);
        page = history.redo(page)!;
        expect(page.toJson(), edited);
        expect(page.images.single.bytes, same(bytes));
        expect(history.canRedo, isFalse);
        expect(history.canUndo, isTrue);
      },
    );

    test('snapshot captures state at record time, not later mutations', () {
      final NotePage page = _populatedPage();
      final PageHistory history = PageHistory();
      history.recordBefore(page);
      page.strokes.single.points.clear();
      page.texts.single.text = 'Changed';
      page.images.single.width = 1;
      final NotePage restored = history.undo(page)!;
      expect(restored.strokes.single.points, hasLength(2));
      expect(restored.texts.single.text, contains('Poppy'));
      expect(restored.images.single.width, 400);
      // Mutating the returned page must not mutate the saved redo snapshot.
      restored.texts.single.text = 'Independent';
      final NotePage redone = history.redo(restored)!;
      expect(redone.texts.single.text, 'Changed');
    });

    test('new edit clears the redo branch', () {
      NotePage page = NotePage(title: 'A');
      final PageHistory history = PageHistory();
      history.recordBefore(page);
      page.title = 'B';
      page = history.undo(page)!;
      expect(page.title, 'A');
      expect(history.canRedo, isTrue);
      history.recordBefore(page);
      page.title = 'C';
      expect(history.canRedo, isFalse);
      expect(history.redo(page), isNull);
      expect(history.undo(page)!.title, 'A');
    });

    test('bounded history drops only oldest records', () {
      NotePage page = NotePage(title: 'A');
      final PageHistory history = PageHistory(limit: 2);
      for (final String title in <String>['B', 'C', 'D']) {
        history.recordBefore(page);
        page.title = title;
      }
      page = history.undo(page)!;
      expect(page.title, 'C');
      page = history.undo(page)!;
      expect(page.title, 'B');
      expect(history.undo(page), isNull);
      page = history.redo(page)!;
      expect(page.title, 'C');
      page = history.redo(page)!;
      expect(page.title, 'D');
      expect(history.redo(page), isNull);
    });

    test('histories remain independent when switching between pages', () {
      NotePage first = NotePage(title: 'First');
      NotePage second = NotePage(title: 'Second');
      final PageHistory firstHistory = PageHistory();
      final PageHistory secondHistory = PageHistory();
      firstHistory.recordBefore(first);
      first.title = 'First edited';
      secondHistory.recordBefore(second);
      second.title = 'Second edited';
      first = firstHistory.undo(first)!;
      expect(first.title, 'First');
      expect(second.title, 'Second edited');
      expect(secondHistory.canUndo, isTrue);
      second = secondHistory.undo(second)!;
      expect(second.title, 'Second');
      expect(firstHistory.redo(first)!.title, 'First edited');
    });

    test('accidental cross-page use fails without consuming history', () {
      final NotePage first = NotePage();
      final NotePage second = NotePage();
      final PageHistory history = PageHistory();
      history.recordBefore(first);
      expect(() => history.recordBefore(second), throwsArgumentError);
      expect(() => history.undo(second), throwsArgumentError);
      expect(history.canUndo, isTrue);
      expect(history.undo(first)!.id, first.id);
      expect(() => history.redo(second), throwsArgumentError);
      expect(history.canRedo, isTrue);
    });

    test('history rejects invalid limits', () {
      expect(() => PageHistory(limit: 0), throwsArgumentError);
      expect(() => PageHistory(limit: -1), throwsArgumentError);
      expect(() => PageHistory(limit: 1001), throwsArgumentError);
    });
  });

  group('fresh-ID fork', () {
    test(
      'fork remaps all entities and active selection without modifying source',
      () {
        final Workspace original = _workspace();
        final Map<String, dynamic> before = original.toJson();
        final Set<String> originalIds = _ids(original);
        final Workspace fork = original.fork();
        final Set<String> forkIds = _ids(fork);
        expect(forkIds, hasLength(originalIds.length));
        expect(forkIds.intersection(originalIds), isEmpty);
        expect(fork.notebook.name, original.notebook.name);
        expect(fork.section.name, original.section.name);
        expect(fork.page.title, original.page.title);
        expect(fork.page.id, fork.notebooks[1].sections.single.pages.single.id);
        expect(fork.currentNotebookId, fork.notebook.id);
        expect(fork.currentSectionId, fork.section.id);
        expect(fork.currentPageId, fork.page.id);
        expect(
          fork.page.images.single.bytes,
          same(original.page.images.single.bytes),
        );
        expect(original.toJson(), before);
        // Prove a merged backup can be validated without an ID collision.
        final Workspace merged = Workspace(
          notebooks: <Notebook>[...original.notebooks, ...fork.notebooks],
        );
        expect(() => Workspace.fromJson(merged.toJson()), returnsNormally);
      },
    );

    test('two imports are disjoint and mutable content is isolated', () {
      final Workspace original = _workspace();
      final Workspace first = original.fork();
      final Workspace second = original.fork();
      expect(_ids(first).intersection(_ids(second)), isEmpty);
      first.page.strokes.single.points.clear();
      first.page.texts.single.text = 'Imported edit';
      first.page.images.single.x = -300;
      expect(original.page.strokes.single.points, hasLength(2));
      expect(second.page.strokes.single.points, hasLength(2));
      expect(original.page.texts.single.text, isNot('Imported edit'));
      expect(second.page.images.single.x, 20);
    });
  });

  group('strict external JSON validation', () {
    void rejects(String name, void Function(Map<String, dynamic>) mutate) {
      test(name, () {
        final Map<String, dynamic> document = _document();
        mutate(document);
        expect(() => Workspace.fromJson(document), throwsFormatException);
      });
    }

    rejects(
      'rejects unsupported schema versions',
      (Map<String, dynamic> d) => d['schemaVersion'] = 5,
    );
    rejects(
      'rejects noninteger schema versions',
      (Map<String, dynamic> d) => d['schemaVersion'] = 4.0,
    );
    rejects(
      'rejects missing schema versions',
      (Map<String, dynamic> d) => d.remove('schemaVersion'),
    );
    rejects(
      'rejects unknown root fields instead of dropping them',
      (Map<String, dynamic> d) => d['futureContent'] = <int>[1],
    );
    rejects(
      'rejects unknown page fields',
      (Map<String, dynamic> d) => _firstPage(d)['attachments'] = <dynamic>[],
    );
    rejects(
      'rejects unknown stroke fields',
      (Map<String, dynamic> d) => _firstStroke(d)['futurePen'] = true,
    );
    rejects(
      'rejects empty workspaces',
      (Map<String, dynamic> d) => d['notebooks'] = <dynamic>[],
    );
    rejects(
      'rejects empty notebooks',
      (Map<String, dynamic> d) => _firstNotebook(d)['sections'] = <dynamic>[],
    );
    rejects(
      'rejects empty sections',
      (Map<String, dynamic> d) => _firstSection(d)['pages'] = <dynamic>[],
    );
    rejects(
      'rejects missing page content lists',
      (Map<String, dynamic> d) => _firstPage(d).remove('images'),
    );
    rejects(
      'rejects nested nonobjects',
      (Map<String, dynamic> d) => _firstPage(d)['strokes'] = <dynamic>[42],
    );
    rejects(
      'rejects nested nonlists',
      (Map<String, dynamic> d) => _firstPage(d)['texts'] = <String, dynamic>{},
    );
    rejects(
      'rejects object maps with nonstring keys',
      (Map<String, dynamic> d) => _firstPage(d)['texts'] = <dynamic>[
        <int, int>{1: 2},
      ],
    );
    rejects('rejects duplicate page identifiers', (Map<String, dynamic> d) {
      final List<dynamic> pages = _firstSection(d)['pages'] as List<dynamic>;
      (pages[1] as Map<String, dynamic>)['id'] = _firstPage(d)['id'];
    });
    rejects(
      'rejects duplicate identifiers across kinds',
      (Map<String, dynamic> d) => _firstText(d)['id'] = _firstStroke(d)['id'],
    );
    rejects('rejects duplicate identifiers across notebooks', (
      Map<String, dynamic> d,
    ) {
      final Map<String, dynamic> notebook =
          (d['notebooks'] as List<dynamic>)[1] as Map<String, dynamic>;
      notebook['id'] = _firstNotebook(d)['id'];
    });
    rejects(
      'rejects missing identifiers',
      (Map<String, dynamic> d) => _firstImage(d).remove('id'),
    );
    rejects(
      'rejects empty identifiers',
      (Map<String, dynamic> d) => _firstPage(d)['id'] = '',
    );
    rejects(
      'rejects unsafe identifiers',
      (Map<String, dynamic> d) => _firstPage(d)['id'] = '../page',
    );
    rejects(
      'rejects excessive identifiers',
      (Map<String, dynamic> d) => _firstPage(d)['id'] = 'a' * 129,
    );
    rejects(
      'rejects selection of wrong type',
      (Map<String, dynamic> d) => d['currentPageId'] = 42,
    );
    rejects(
      'rejects blank page titles',
      (Map<String, dynamic> d) => _firstPage(d)['title'] = '  ',
    );
    rejects(
      'rejects nontext names',
      (Map<String, dynamic> d) => _firstNotebook(d)['name'] = 4,
    );
    rejects(
      'rejects unsupported backgrounds',
      (Map<String, dynamic> d) =>
          _firstPage(d)['background'] = 'future-background',
    );
    rejects(
      'rejects unsupported pens',
      (Map<String, dynamic> d) => _firstStroke(d)['penType'] = 'unknown',
    );
    rejects('rejects nonfinite stroke coordinates', (Map<String, dynamic> d) {
      final Map<String, dynamic> point =
          (_firstStroke(d)['points'] as List<dynamic>).first
              as Map<String, dynamic>;
      point['x'] = double.nan;
    });
    rejects(
      'rejects infinite image coordinates',
      (Map<String, dynamic> d) => _firstImage(d)['y'] = double.infinity,
    );
    rejects(
      'rejects extreme coordinates',
      (Map<String, dynamic> d) => _firstText(d)['x'] = 10000001,
    );
    rejects('rejects pressures outside normalized range', (
      Map<String, dynamic> d,
    ) {
      final Map<String, dynamic> point =
          (_firstStroke(d)['points'] as List<dynamic>).first
              as Map<String, dynamic>;
      point['pressure'] = 1.1;
    });
    rejects(
      'rejects numeric strings',
      (Map<String, dynamic> d) => _firstText(d)['fontSize'] = '24',
    );
    rejects(
      'rejects zero dimensions',
      (Map<String, dynamic> d) => _firstImage(d)['width'] = 0,
    );
    rejects(
      'rejects negative dimensions',
      (Map<String, dynamic> d) => _firstText(d)['width'] = -1,
    );
    rejects(
      'rejects oversized dimensions',
      (Map<String, dynamic> d) => _firstImage(d)['height'] = 100001,
    );
    rejects(
      'rejects zero pen width',
      (Map<String, dynamic> d) => _firstStroke(d)['width'] = 0,
    );
    rejects(
      'rejects invalid opacity',
      (Map<String, dynamic> d) => _firstStroke(d)['opacity'] = -0.1,
    );
    rejects(
      'rejects nonfinite font sizes',
      (Map<String, dynamic> d) =>
          _firstText(d)['fontSize'] = double.negativeInfinity,
    );
    rejects(
      'rejects invalid boolean values',
      (Map<String, dynamic> d) => _firstText(d)['bold'] = 1,
    );
    rejects(
      'rejects negative ARGB colors',
      (Map<String, dynamic> d) => _firstStroke(d)['color'] = -1,
    );
    rejects(
      'rejects oversized ARGB colors',
      (Map<String, dynamic> d) => _firstSection(d)['color'] = 0x100000000,
    );
    rejects(
      'rejects noninteger colors',
      (Map<String, dynamic> d) => _firstNotebook(d)['color'] = 1.5,
    );
    rejects(
      'rejects malformed base64',
      (Map<String, dynamic> d) => _firstImage(d)['bytes'] = 'not image data',
    );
    rejects(
      'rejects invalid base64 padding',
      (Map<String, dynamic> d) => _firstImage(d)['bytes'] = 'A===',
    );
    rejects(
      'rejects noncanonical base64',
      (Map<String, dynamic> d) => _firstImage(d)['bytes'] = 'AB==',
    );
    rejects(
      'rejects unpadded base64',
      (Map<String, dynamic> d) => _firstImage(d)['bytes'] = 'AQ',
    );
    rejects(
      'rejects empty image payloads',
      (Map<String, dynamic> d) => _firstImage(d)['bytes'] = '',
    );
    rejects(
      'rejects binary arrays in place of portable base64',
      (Map<String, dynamic> d) => _firstImage(d)['bytes'] = <int>[1, 2, 3],
    );
    rejects(
      'rejects excessive text lengths',
      (Map<String, dynamic> d) => _firstText(d)['text'] = 'x' * 1000001,
    );
    rejects('rejects excessive notebook counts before parsing children', (
      Map<String, dynamic> d,
    ) {
      d['notebooks'] = List<dynamic>.filled(101, null);
    });
    rejects('rejects excessive point counts before parsing points', (
      Map<String, dynamic> d,
    ) {
      _firstStroke(d)['points'] = List<dynamic>.filled(100001, null);
    });

    test('standalone hierarchy readers also reject duplicate content IDs', () {
      final NotePage page = _populatedPage();
      page.strokes.add(page.strokes.single.copy());
      expect(() => NotePage.fromJson(page.toJson()), throwsFormatException);
    });

    test(
      'aggregate text limit applies across individually valid text blocks',
      () {
        final Map<String, dynamic> document = _document();
        final String text = 'x' * 1000000;
        _firstPage(document)['texts'] = <dynamic>[
          for (int i = 0; i < 17; i++)
            NoteText(id: 'large-text-$i', text: text).toJson(),
        ];
        expect(() => Workspace.fromJson(document), throwsFormatException);
      },
    );

    test('aggregate page limit applies across individually valid sections', () {
      final Map<String, dynamic> document = _document();
      _firstNotebook(document)['sections'] = <dynamic>[
        for (int section = 0; section < 11; section++)
          <String, dynamic>{
            'id': 'many-pages-section-$section',
            'name': 'Notes',
            'color': 0xffee7657,
            'pages': <dynamic>[
              for (int page = 0; page < 1000; page++)
                NotePage(id: 'many-pages-$section-$page').toJson(),
            ],
          },
      ];
      expect(() => Workspace.fromJson(document), throwsFormatException);
    });

    test('negative and off-page finite points are preserved, not clamped', () {
      final InkStroke stroke = InkStroke(
        points: <InkPoint>[const InkPoint(x: -30, y: pageHeight + 500)],
      );
      final InkPoint restored = InkStroke.fromJson(stroke.toJson())
          .points
          .single;
      expect(restored.x, -30);
      expect(restored.y, pageHeight + 500);
    });
  });

  group('legacy v3 migration', () {
    test(
      'converts names, ink style, normalized positions and selected page',
      () {
        final Map<String, dynamic> legacy = _legacy();
        final String before = jsonEncode(legacy);
        final Uint8List bytes = _imageBytes();
        final Workspace migrated = Workspace.fromLegacy(
          legacy,
          legacyImages: <String, Uint8List>{r'C:\photos\site.png': bytes},
        );
        expect(
          migrated.notebooks.map((Notebook notebook) => notebook.name),
          <String>['Field Notes', 'Ideas'],
        );
        expect(migrated.notebooks.first.sections, hasLength(1));
        expect(migrated.notebook.name, 'Ideas');
        expect(migrated.page.title, 'Second');
        final NotePage page =
            migrated.notebooks.first.sections.single.pages.single;
        expect(page.title, 'Inspection');
        expect(page.background, 'plain');
        final InkStroke stroke = page.strokes.single;
        expect(stroke.penType, 'highlighter');
        expect(stroke.color, 0xff334455);
        expect(stroke.width, 16);
        expect(stroke.opacity, 0.28);
        expect(stroke.points.first.x, 0.25 * pageWidth);
        expect(stroke.points.first.y, 0.75 * pageHeight);
        expect(stroke.points.first.pressure, 1);
        expect(stroke.points.last.x, -0.1 * pageWidth);
        expect(stroke.points.last.y, 1.2 * pageHeight);
        final NoteImage image = page.images.single;
        expect(image.bytes, same(bytes));
        expect(image.width, closeTo(pageWidth * 0.72, 0.000001));
        expect(image.height, closeTo(image.width / 1.48, 0.000001));
        expect(image.x + image.width / 2, closeTo(0.5 * pageWidth, 0.000001));
        expect(
          image.y + image.height / 2,
          closeTo(0.48 * pageHeight, 0.000001),
        );
        // View pan/zoom/rotation must not distort persisted scene coordinates.
        expect(jsonEncode(legacy), before);
        expect(() => Workspace.fromJson(migrated.toJson()), returnsNormally);
      },
    );

    test(
      'portrait photo uses the legacy height-constrained sizing formula',
      () {
        final Map<String, dynamic> legacy = _legacy();
        _legacyPage(legacy)['photoScale'] = 0.5;
        _legacyPage(legacy)['photoAspectRatio'] = 0.25;
        _legacyPage(legacy)['photoOffset'] = <String, dynamic>{
          'x': 0.2,
          'y': 0.3,
        };
        final Workspace migrated = Workspace.fromLegacy(
          legacy,
          legacyImages: <String, Uint8List>{
            r'C:\photos\site.png': _imageBytes(),
          },
        );
        final NoteImage image =
            migrated.notebooks.first.sections.single.pages.single.images.single;
        expect(image.width, pageHeight * 0.5 * 0.25);
        expect(image.height, pageHeight * 0.5);
        expect(image.x, 0.2 * pageWidth - image.width / 2);
        expect(image.y, 0.3 * pageHeight - image.height / 2);
      },
    );

    test(
      'missing legacy photo retains ink and does not create an empty image',
      () {
        final Workspace migrated = Workspace.fromLegacy(_legacy());
        final NotePage page =
            migrated.notebooks.first.sections.single.pages.single;
        expect(page.images, isEmpty);
        expect(page.strokes, hasLength(1));
        expect(page.title, 'Inspection');
      },
    );

    test('optional legacy values use old defaults without losing ink', () {
      final Map<String, dynamic> legacy = <String, dynamic>{
        'notebooks': <String>['Old notes'],
        'pages': <String, dynamic>{
          'Old notes': <dynamic>[
            <String, dynamic>{
              'strokes': <dynamic>[
                <String, dynamic>{
                  'points': <dynamic>[
                    <String, dynamic>{'x': 0, 'y': 1},
                  ],
                },
              ],
            },
          ],
        },
      };
      final Workspace migrated = Workspace.fromLegacy(legacy);
      expect(migrated.page.title, 'Page 1');
      expect(migrated.page.strokes.single.penType, 'ballpoint');
      expect(migrated.page.strokes.single.color, 0xff263f52);
      expect(migrated.page.strokes.single.width, 2.4);
      expect(migrated.page.strokes.single.opacity, 0.95);
    });

    test('legacy pen indices map to all three supported styles', () {
      for (int type = 0; type < 3; type++) {
        final Map<String, dynamic> legacy = _legacy();
        final Map<String, dynamic> stroke =
            (_legacyPage(legacy)['strokes'] as List<dynamic>).single
                as Map<String, dynamic>;
        stroke['type'] = type;
        final Workspace migrated = Workspace.fromLegacy(legacy);
        expect(
          migrated
              .notebooks
              .first
              .sections
              .single
              .pages
              .single
              .strokes
              .single
              .penType,
          <String>['ballpoint', 'marker', 'highlighter'][type],
        );
      }
    });

    test('legacy stale selections repair without dropping content', () {
      final Map<String, dynamic> legacy = _legacy();
      legacy['currentNotebook'] = 'Gone';
      legacy['currentPage'] = 999;
      final Workspace migrated = Workspace.fromLegacy(legacy);
      expect(migrated.notebook.name, 'Field Notes');
      expect(migrated.page.title, 'Inspection');
      legacy['currentNotebook'] = 'Ideas';
      expect(Workspace.fromLegacy(legacy).page.title, 'Second');
    });

    void rejectsLegacy(
      String name,
      void Function(Map<String, dynamic>) mutate,
    ) {
      test(name, () {
        final Map<String, dynamic> legacy = _legacy();
        mutate(legacy);
        expect(() => Workspace.fromLegacy(legacy), throwsFormatException);
      });
    }

    rejectsLegacy(
      'rejects nonstring notebook names',
      (Map<String, dynamic> d) => d['notebooks'] = <dynamic>[12],
    );
    rejectsLegacy(
      'rejects duplicate legacy notebooks',
      (Map<String, dynamic> d) => d['notebooks'] = <String>['Ideas', 'Ideas'],
    );
    rejectsLegacy(
      'rejects missing legacy page arrays',
      (Map<String, dynamic> d) =>
          (d['pages'] as Map<String, dynamic>).remove('Ideas'),
    );
    rejectsLegacy(
      'rejects empty legacy hierarchy',
      (Map<String, dynamic> d) =>
          (d['pages'] as Map<String, dynamic>)['Ideas'] = <dynamic>[],
    );
    rejectsLegacy('rejects unlisted legacy pages rather than dropping them', (
      Map<String, dynamic> d,
    ) {
      (d['pages'] as Map<String, dynamic>)['Unlisted'] = <dynamic>[
        <String, dynamic>{},
      ];
    });
    rejectsLegacy('rejects unsupported legacy stroke types', (
      Map<String, dynamic> d,
    ) {
      ((_legacyPage(d)['strokes'] as List<dynamic>).single
              as Map<String, dynamic>)['type'] =
          3;
    });
    rejectsLegacy('rejects noninteger legacy stroke types', (
      Map<String, dynamic> d,
    ) {
      ((_legacyPage(d)['strokes'] as List<dynamic>).single
              as Map<String, dynamic>)['type'] =
          1.2;
    });
    rejectsLegacy('rejects invalid legacy normalized points', (
      Map<String, dynamic> d,
    ) {
      final Map<String, dynamic> stroke =
          (_legacyPage(d)['strokes'] as List<dynamic>).single
              as Map<String, dynamic>;
      ((stroke['points'] as List<dynamic>).first as Map<String, dynamic>)['y'] =
          double.nan;
    });
    rejectsLegacy(
      'rejects zero legacy photo aspect ratios',
      (Map<String, dynamic> d) => _legacyPage(d)['photoAspectRatio'] = 0,
    );
    rejectsLegacy(
      'rejects malformed legacy photo offsets',
      (Map<String, dynamic> d) => _legacyPage(d)['photoOffset'] = 'bad',
    );
    rejectsLegacy(
      'rejects nonfinite legacy view metadata',
      (Map<String, dynamic> d) =>
          _legacyPage(d)['canvasZoom'] = double.infinity,
    );
    rejectsLegacy(
      'rejects unknown legacy page content',
      (Map<String, dynamic> d) => _legacyPage(d)['futureAttachment'] = true,
    );
    rejectsLegacy(
      'rejects noninteger legacy selection indices',
      (Map<String, dynamic> d) => d['currentPage'] = 0.5,
    );

    test('empty resolved legacy image buffers are rejected', () {
      expect(
        () => Workspace.fromLegacy(
          _legacy(),
          legacyImages: <String, Uint8List>{
            r'C:\photos\site.png': Uint8List(0),
          },
        ),
        throwsFormatException,
      );
    });
  });
}
