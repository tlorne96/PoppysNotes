import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// All persisted content uses page coordinates, independent of the viewport.
const double pageWidth = 1600.0;
const double pageHeight = 2200.0;

final math.Random _idRandom = math.Random.secure();
int _idSequence = 0;

/// Dependency-free, collision-resistant identifiers, including across launches.
String newId() {
  final String time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final String sequence = (_idSequence++).toRadixString(36);
  final String random = List<String>.generate(
    4,
    (_) => _idRandom.nextInt(0x100000000).toRadixString(16).padLeft(8, '0'),
  ).join();
  return '$time-$sequence-$random';
}

// Limits apply to external input, not just individual nested objects. This
// prevents a small-per-page document from allocating unbounded total content.
const int _maxImageBytes = 32 * 1024 * 1024;
const int _maxTotalImageBytes = 256 * 1024 * 1024;
const int _maxTotalPoints = 1000000;
const int _maxTotalObjects = 100000;
const int _maxTotalPages = 10000;
const int _maxTextLength = 1000000;
const int _maxTotalTextLength = 16000000;
const double _coordinateLimit = 10000000;
const double _dimensionLimit = 100000;
const Set<String> _penTypes = <String>{'ballpoint', 'marker', 'highlighter'};
const Set<String> _backgrounds = <String>{
  'plain',
  'ruled',
  'lined',
  'grid',
  'dots',
  'dotted',
};

class InkPoint {
  const InkPoint({required this.x, required this.y, this.pressure = 1});

  final double x;
  final double y;
  final double pressure;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'x': x,
    'y': y,
    'pressure': pressure,
  };

  factory InkPoint.fromJson(Map<String, dynamic> json) =>
      _readPoint(json, 'point');
}

class InkStroke {
  InkStroke({
    String? id,
    List<InkPoint>? points,
    this.color = 0xff263f52,
    this.width = 3,
    this.opacity = 1,
    this.penType = 'ballpoint',
  }) : id = id ?? newId(),
       points = List<InkPoint>.of(points ?? <InkPoint>[]);

  final String id;
  List<InkPoint> points;
  int color;
  double width;
  double opacity;
  String penType;
  List<InkPoint>? _frozenPoints;

  /// The canvas only appends to the live stroke. Completed points can be shared
  /// safely by ink-only history checkpoints instead of recopied for each letter.
  void freezePoints() {
    if (identical(points, _frozenPoints)) return;
    points = List<InkPoint>.unmodifiable(points);
    _frozenPoints = points;
  }

  InkStroke._shared({
    required this.id,
    required this.points,
    required this.color,
    required this.width,
    required this.opacity,
    required this.penType,
  }) : _frozenPoints = points;

  InkStroke _inkHistoryCopy() => identical(points, _frozenPoints)
      ? InkStroke._shared(
          id: id,
          points: points,
          color: color,
          width: width,
          opacity: opacity,
          penType: penType,
        )
      : copy();

  InkStroke copy() => InkStroke(
    id: id,
    points: points,
    color: color,
    width: width,
    opacity: opacity,
    penType: penType,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'points': points.map((InkPoint point) => point.toJson()).toList(),
    'color': color,
    'width': width,
    'opacity': opacity,
    'penType': penType,
  };

  factory InkStroke.fromJson(Map<String, dynamic> json) =>
      _readStroke(json, 'stroke', _ReadContext());
}

class NoteText {
  NoteText({
    String? id,
    this.x = 80,
    this.y = 100,
    this.width = 600,
    this.text = '',
    this.fontSize = 24,
    this.bold = false,
  }) : id = id ?? newId();

  final String id;
  double x;
  double y;
  double width;
  String text;
  double fontSize;
  bool bold;

  NoteText copy() => NoteText(
    id: id,
    x: x,
    y: y,
    width: width,
    text: text,
    fontSize: fontSize,
    bold: bold,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'text': text,
    'fontSize': fontSize,
    'bold': bold,
  };

  factory NoteText.fromJson(Map<String, dynamic> json) =>
      _readText(json, 'text', _ReadContext());
}

class NoteImage {
  NoteImage({
    String? id,
    required this.bytes,
    this.x = 80,
    this.y = 180,
    this.width = 700,
    this.height = 500,
  }) : id = id ?? newId();

  final String id;

  /// Treat the buffer as immutable after construction. Copies and undo history
  /// deliberately share it instead of duplicating potentially large images.
  final Uint8List bytes;
  double x;
  double y;
  double width;
  double height;

  NoteImage copy() =>
      NoteImage(id: id, bytes: bytes, x: x, y: y, width: width, height: height);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'bytes': base64Encode(bytes),
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };

  factory NoteImage.fromJson(Map<String, dynamic> json) =>
      _readImage(json, 'image', _ReadContext());
}

class NotePage {
  NotePage({
    String? id,
    this.title = 'Untitled page',
    this.background = 'plain',
    List<InkStroke>? strokes,
    List<NoteText>? texts,
    List<NoteImage>? images,
  }) : id = id ?? newId(),
       strokes = List<InkStroke>.of(strokes ?? <InkStroke>[]),
       texts = List<NoteText>.of(texts ?? <NoteText>[]),
       images = List<NoteImage>.of(images ?? <NoteImage>[]);

  final String id;
  String title;
  String background;
  List<InkStroke> strokes;
  List<NoteText> texts;
  List<NoteImage> images;

  NotePage copy() => NotePage(
    id: id,
    title: title,
    background: background,
    strokes: strokes.map((InkStroke stroke) => stroke.copy()).toList(),
    texts: texts.map((NoteText text) => text.copy()).toList(),
    images: images.map((NoteImage image) => image.copy()).toList(),
  );

  NotePage _inkHistoryCopy() => NotePage(
    id: id,
    title: title,
    background: background,
    strokes: strokes.map((stroke) => stroke._inkHistoryCopy()).toList(),
    texts: texts.map((text) => text.copy()).toList(),
    images: images.map((image) => image.copy()).toList(),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'background': background,
    'strokes': strokes.map((InkStroke stroke) => stroke.toJson()).toList(),
    'texts': texts.map((NoteText text) => text.toJson()).toList(),
    'images': images.map((NoteImage image) => image.toJson()).toList(),
  };

  factory NotePage.fromJson(Map<String, dynamic> json) =>
      _readPage(json, 'page', _ReadContext());
}

class NoteSection {
  NoteSection({
    String? id,
    this.name = 'Notes',
    this.color = 0xffee7657,
    List<NotePage>? pages,
  }) : id = id ?? newId(),
       pages = List<NotePage>.of(pages ?? <NotePage>[NotePage()]);

  final String id;
  String name;
  int color;
  List<NotePage> pages;

  NoteSection copy() => NoteSection(
    id: id,
    name: name,
    color: color,
    pages: pages.map((NotePage page) => page.copy()).toList(),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'color': color,
    'pages': pages.map((NotePage page) => page.toJson()).toList(),
  };

  factory NoteSection.fromJson(Map<String, dynamic> json) =>
      _readSection(json, 'section', _ReadContext());
}

class Notebook {
  Notebook({
    String? id,
    this.name = 'My notebook',
    this.color = 0xffee7657,
    List<NoteSection>? sections,
  }) : id = id ?? newId(),
       sections = List<NoteSection>.of(
         sections ?? <NoteSection>[NoteSection()],
       );

  final String id;
  String name;
  int color;
  List<NoteSection> sections;

  Notebook copy() => Notebook(
    id: id,
    name: name,
    color: color,
    sections: sections.map((NoteSection section) => section.copy()).toList(),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'color': color,
    'sections': sections
        .map((NoteSection section) => section.toJson())
        .toList(),
  };

  factory Notebook.fromJson(Map<String, dynamic> json) =>
      _readNotebook(json, 'notebook', _ReadContext());
}

class Workspace {
  Workspace({
    required List<Notebook> notebooks,
    this.currentNotebookId,
    this.currentSectionId,
    this.currentPageId,
  }) : notebooks = List<Notebook>.of(notebooks) {
    _repairSelection();
  }

  List<Notebook> notebooks;
  String? currentNotebookId;
  String? currentSectionId;
  String? currentPageId;

  factory Workspace.starter() => Workspace(notebooks: <Notebook>[Notebook()]);

  Notebook get notebook {
    _repairSelection();
    return notebooks.firstWhere(
      (Notebook value) => value.id == currentNotebookId,
    );
  }

  NoteSection get section {
    final Notebook selected = notebook;
    return selected.sections.firstWhere(
      (NoteSection value) => value.id == currentSectionId,
    );
  }

  NotePage get page {
    final NoteSection selected = section;
    return selected.pages.firstWhere(
      (NotePage value) => value.id == currentPageId,
    );
  }

  void _repairSelection() {
    if (notebooks.isEmpty) {
      throw StateError('A workspace must contain at least one notebook.');
    }
    final Notebook selectedNotebook = notebooks.firstWhere(
      (Notebook value) => value.id == currentNotebookId,
      orElse: () => notebooks.first,
    );
    if (selectedNotebook.sections.isEmpty) {
      throw StateError('The selected notebook must contain a section.');
    }
    currentNotebookId = selectedNotebook.id;
    final NoteSection selectedSection = selectedNotebook.sections.firstWhere(
      (NoteSection value) => value.id == currentSectionId,
      orElse: () => selectedNotebook.sections.first,
    );
    if (selectedSection.pages.isEmpty) {
      throw StateError('The selected section must contain a page.');
    }
    currentSectionId = selectedSection.id;
    currentPageId = selectedSection.pages
        .firstWhere(
          (NotePage value) => value.id == currentPageId,
          orElse: () => selectedSection.pages.first,
        )
        .id;
  }

  Map<String, dynamic> toJson() {
    _repairSelection();
    return <String, dynamic>{
      'schemaVersion': 4,
      'notebooks': notebooks
          .map((Notebook notebook) => notebook.toJson())
          .toList(),
      'currentNotebookId': currentNotebookId,
      'currentSectionId': currentSectionId,
      'currentPageId': currentPageId,
    };
  }

  factory Workspace.fromJson(Map<String, dynamic> json) {
    _keys(json, 'workspace', <String>{
      'schemaVersion',
      'notebooks',
      'currentNotebookId',
      'currentSectionId',
      'currentPageId',
    });
    if (json['schemaVersion'] != 4 || json['schemaVersion'] is! int) {
      _invalid('workspace.schemaVersion', 'unsupported schema (expected 4)');
    }
    final _ReadContext context = _ReadContext();
    final List<dynamic> raw = _list(
      json['notebooks'],
      'workspace.notebooks',
      100,
      nonEmpty: true,
    );
    return Workspace(
      notebooks: <Notebook>[
        for (int i = 0; i < raw.length; i++)
          _readNotebook(
            _map(raw[i], 'workspace.notebooks[$i]'),
            'workspace.notebooks[$i]',
            context,
          ),
      ],
      currentNotebookId: _selection(
        json['currentNotebookId'],
        'workspace.currentNotebookId',
      ),
      currentSectionId: _selection(
        json['currentSectionId'],
        'workspace.currentSectionId',
      ),
      currentPageId: _selection(
        json['currentPageId'],
        'workspace.currentPageId',
      ),
    );
  }

  /// Migrates the value stored under notebook_pro.workspace.v3. Stroke points
  /// and photo centers are normalized scene coordinates, not screen coordinates.
  /// Legacy pan/zoom/rotation are view-only and are intentionally not applied.
  /// The store resolves photo paths beforehand and reports missing-photo warnings;
  /// a missing entry in [legacyImages] leaves the page's surviving ink intact.
  factory Workspace.fromLegacy(
    Map<String, dynamic> json, {
    Map<String, Uint8List> legacyImages = const <String, Uint8List>{},
  }) {
    _keys(
      json,
      'legacy',
      <String>{'notebooks', 'pages', 'currentNotebook', 'currentPage'},
      optional: <String>{'currentNotebook', 'currentPage'},
    );
    final List<dynamic> names = _list(
      json['notebooks'],
      'legacy.notebooks',
      100,
      nonEmpty: true,
    );
    final Map<String, dynamic> pages = _map(json['pages'], 'legacy.pages');
    final Set<String> uniqueNames = <String>{};
    final _ReadContext context = _ReadContext();
    final List<Notebook> notebooks = <Notebook>[];
    for (int i = 0; i < names.length; i++) {
      final String name = _string(
        names[i],
        'legacy.notebooks[$i]',
        1000,
        nonEmpty: true,
      );
      if (!uniqueNames.add(name)) {
        _invalid('legacy.notebooks[$i]', 'duplicate notebook name');
      }
      context.object('legacy.notebooks[$i]');
      context.object('legacy.notebooks[$i].section');
      final List<dynamic> rawPages = _list(
        pages[name],
        'legacy.pages.$name',
        1000,
        nonEmpty: true,
      );
      final List<NotePage> migratedPages = <NotePage>[];
      for (int j = 0; j < rawPages.length; j++) {
        final String path = 'legacy.pages.$name[$j]';
        migratedPages.add(
          _readLegacyPage(_map(rawPages[j], path), path, context, legacyImages),
        );
      }
      notebooks.add(
        Notebook(
          name: name,
          sections: <NoteSection>[NoteSection(pages: migratedPages)],
        ),
      );
    }
    if (pages.keys.any((String name) => !uniqueNames.contains(name))) {
      _invalid('legacy.pages', 'contains pages for an unlisted notebook');
    }
    final String? currentName = json.containsKey('currentNotebook')
        ? _string(json['currentNotebook'], 'legacy.currentNotebook', 1000)
        : null;
    final int currentIndex = json.containsKey('currentPage')
        ? _integer(
            json['currentPage'],
            'legacy.currentPage',
            min: 0,
            max: 1000000,
          )
        : 0;
    final Notebook selected = notebooks.firstWhere(
      (Notebook value) => value.name == currentName,
      orElse: () => notebooks.first,
    );
    final NoteSection selectedSection = selected.sections.first;
    final int repairedIndex = math.min(
      currentIndex,
      selectedSection.pages.length - 1,
    );
    return Workspace(
      notebooks: notebooks,
      currentNotebookId: selected.id,
      currentSectionId: selectedSection.id,
      currentPageId: selectedSection.pages[repairedIndex].id,
    );
  }

  /// A full snapshot preserving identity (unlike [fork]). Image buffers are shared.
  Workspace copy() => Workspace(
    notebooks: notebooks.map((Notebook notebook) => notebook.copy()).toList(),
    currentNotebookId: currentNotebookId,
    currentSectionId: currentSectionId,
    currentPageId: currentPageId,
  );

  /// Non-destructive backup import: every entity receives a new identifier and
  /// the active selection is remapped to the corresponding cloned page.
  Workspace fork() {
    _repairSelection();
    final Map<String, String> ids = <String, String>{};
    String remap(String id) => ids.putIfAbsent(id, newId);
    final List<Notebook> cloned = <Notebook>[
      for (final Notebook notebook in notebooks)
        Notebook(
          id: remap(notebook.id),
          name: notebook.name,
          color: notebook.color,
          sections: <NoteSection>[
            for (final NoteSection section in notebook.sections)
              NoteSection(
                id: remap(section.id),
                name: section.name,
                color: section.color,
                pages: <NotePage>[
                  for (final NotePage page in section.pages)
                    NotePage(
                      id: remap(page.id),
                      title: page.title,
                      background: page.background,
                      strokes: <InkStroke>[
                        for (final InkStroke stroke in page.strokes)
                          InkStroke(
                            id: remap(stroke.id),
                            points: stroke.points,
                            color: stroke.color,
                            width: stroke.width,
                            opacity: stroke.opacity,
                            penType: stroke.penType,
                          ),
                      ],
                      texts: <NoteText>[
                        for (final NoteText text in page.texts)
                          NoteText(
                            id: remap(text.id),
                            x: text.x,
                            y: text.y,
                            width: text.width,
                            text: text.text,
                            fontSize: text.fontSize,
                            bold: text.bold,
                          ),
                      ],
                      images: <NoteImage>[
                        for (final NoteImage image in page.images)
                          NoteImage(
                            id: remap(image.id),
                            bytes: image.bytes,
                            x: image.x,
                            y: image.y,
                            width: image.width,
                            height: image.height,
                          ),
                      ],
                    ),
                ],
              ),
          ],
        ),
    ];
    return Workspace(
      notebooks: cloned,
      currentNotebookId: ids[currentNotebookId],
      currentSectionId: ids[currentSectionId],
      currentPageId: ids[currentPageId],
    );
  }
}

/// One instance belongs to one page; the UI should keep histories keyed by ID.
/// Snapshots own all mutable objects but share immutable image buffers.
class PageHistory {
  PageHistory({this.limit = 50}) {
    if (limit < 1 || limit > 1000) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 1000');
    }
  }

  final int limit;
  String? _pageId;
  final List<NotePage> _undo = <NotePage>[];
  final List<NotePage> _redo = <NotePage>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void _checkPage(NotePage page) {
    if (_pageId != null && _pageId != page.id) {
      throw ArgumentError('A PageHistory cannot be used for a different page.');
    }
    _pageId = page.id;
  }

  void _push(List<NotePage> stack, NotePage page) {
    stack.add(page.copy());
    if (stack.length > limit) stack.removeAt(0);
  }

  void recordBefore(NotePage page) {
    _checkPage(page);
    _push(_undo, page);
    _redo.clear();
  }

  /// For the UI's append-only pen action. Mutable/imported strokes still receive
  /// a deep copy; only explicitly frozen completed point arrays are shared.
  /// Metadata, object lists, text and image placement remain independent.
  void recordBeforeInkAppend(NotePage page) {
    _checkPage(page);
    _undo.add(page._inkHistoryCopy());
    if (_undo.length > limit) _undo.removeAt(0);
    _redo.clear();
  }

  NotePage? undo(NotePage current) {
    if (!canUndo) return null;
    _checkPage(current);
    _push(_redo, current);
    return _undo.removeLast();
  }

  NotePage? redo(NotePage current) {
    if (!canRedo) return null;
    _checkPage(current);
    _push(_undo, current);
    return _redo.removeLast();
  }
}

Never _invalid(String path, String reason) =>
    throw FormatException('$path: $reason');

Map<String, dynamic> _map(dynamic value, String path) {
  if (value is! Map || value.keys.any((dynamic key) => key is! String)) {
    _invalid(path, 'expected an object with string keys');
  }
  return Map<String, dynamic>.from(value);
}

void _keys(
  Map<String, dynamic> json,
  String path,
  Set<String> allowed, {
  Set<String> optional = const <String>{},
}) {
  for (final String key in json.keys) {
    if (!allowed.contains(key)) _invalid('$path.$key', 'unsupported field');
  }
  for (final String key in allowed) {
    if (!optional.contains(key) && !json.containsKey(key)) {
      _invalid('$path.$key', 'missing required field');
    }
  }
}

List<dynamic> _list(
  dynamic value,
  String path,
  int max, {
  bool nonEmpty = false,
}) {
  if (value is! List) _invalid(path, 'expected a list');
  if (value.length > max || (nonEmpty && value.isEmpty)) {
    _invalid(
      path,
      'invalid list length (maximum $max${nonEmpty ? ', nonempty' : ''})',
    );
  }
  return value;
}

String _string(dynamic value, String path, int max, {bool nonEmpty = false}) {
  if (value is! String ||
      value.length > max ||
      (nonEmpty && value.trim().isEmpty)) {
    _invalid(
      path,
      'expected ${nonEmpty ? 'nonempty ' : ''}text of at most $max characters',
    );
  }
  return value;
}

String _identifier(dynamic value, String path) {
  final String id = _string(value, path, 128, nonEmpty: true);
  if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]*$').hasMatch(id)) {
    _invalid(path, 'invalid identifier');
  }
  return id;
}

String? _selection(dynamic value, String path) =>
    value == null ? null : _identifier(value, path);

double _number(
  dynamic value,
  String path, {
  double min = -_coordinateLimit,
  double max = _coordinateLimit,
}) {
  if (value is! num) _invalid(path, 'expected a finite number');
  final double number = value.toDouble();
  if (!number.isFinite || number < min || number > max) {
    _invalid(path, 'number must be finite and between $min and $max');
  }
  return number;
}

double _positive(dynamic value, String path, {double max = _dimensionLimit}) {
  final double number = _number(value, path, min: 0, max: max);
  if (number == 0) _invalid(path, 'must be positive');
  return number;
}

int _integer(dynamic value, String path, {int min = 0, int max = 0xffffffff}) {
  if (value is! int || value < min || value > max) {
    _invalid(path, 'expected an integer between $min and $max');
  }
  return value;
}

String _choice(dynamic value, String path, Set<String> choices) {
  if (value is! String || !choices.contains(value)) {
    _invalid(path, 'unsupported value');
  }
  return value;
}

class _ReadContext {
  final Set<String> ids = <String>{};
  int points = 0;
  int pages = 0;
  int objects = 0;
  int imageBytes = 0;
  int textLength = 0;

  String id(dynamic value, String path) {
    final String id = _identifier(value, '$path.id');
    if (!ids.add(id)) _invalid('$path.id', 'duplicate identifier');
    object(path);
    return id;
  }

  void object(String path) {
    if (++objects > _maxTotalObjects) {
      _invalid(path, 'too many objects in document');
    }
  }

  void addPoints(int count, String path) {
    points += count;
    if (points > _maxTotalPoints) {
      _invalid(path, 'too many ink points in document');
    }
  }

  void addPage(String path) {
    if (++pages > _maxTotalPages) _invalid(path, 'too many pages in document');
  }

  void addImage(int count, String path) {
    imageBytes += count;
    if (count == 0 ||
        count > _maxImageBytes ||
        imageBytes > _maxTotalImageBytes) {
      _invalid(path, 'image data is empty or exceeds document size limits');
    }
  }

  void addText(int count, String path) {
    textLength += count;
    if (textLength > _maxTotalTextLength) {
      _invalid(path, 'too much text in document');
    }
  }
}

InkPoint _readPoint(Map<String, dynamic> json, String path) {
  _keys(
    json,
    path,
    <String>{'x', 'y', 'pressure'},
    optional: <String>{'pressure'},
  );
  return InkPoint(
    x: _number(json['x'], '$path.x'),
    y: _number(json['y'], '$path.y'),
    pressure: json.containsKey('pressure')
        ? _number(json['pressure'], '$path.pressure', min: 0, max: 1)
        : 1,
  );
}

InkStroke _readStroke(
  Map<String, dynamic> json,
  String path,
  _ReadContext context,
) {
  _keys(json, path, <String>{
    'id',
    'points',
    'color',
    'width',
    'opacity',
    'penType',
  });
  final String id = context.id(json['id'], path);
  final List<dynamic> raw = _list(json['points'], '$path.points', 100000);
  context.addPoints(raw.length, path);
  return InkStroke(
    id: id,
    points: <InkPoint>[
      for (int i = 0; i < raw.length; i++)
        _readPoint(_map(raw[i], '$path.points[$i]'), '$path.points[$i]'),
    ],
    color: _integer(json['color'], '$path.color'),
    width: _positive(json['width'], '$path.width', max: 1000),
    opacity: _number(json['opacity'], '$path.opacity', min: 0, max: 1),
    penType: _choice(json['penType'], '$path.penType', _penTypes),
  );
}

NoteText _readText(
  Map<String, dynamic> json,
  String path,
  _ReadContext context,
) {
  _keys(json, path, <String>{
    'id',
    'x',
    'y',
    'width',
    'text',
    'fontSize',
    'bold',
  });
  final String id = context.id(json['id'], path);
  final String text = _string(json['text'], '$path.text', _maxTextLength);
  context.addText(text.length, path);
  if (json['bold'] is! bool) _invalid('$path.bold', 'expected a boolean');
  return NoteText(
    id: id,
    x: _number(json['x'], '$path.x'),
    y: _number(json['y'], '$path.y'),
    width: _positive(json['width'], '$path.width'),
    text: text,
    fontSize: _positive(json['fontSize'], '$path.fontSize', max: 1000),
    bold: json['bold'] as bool,
  );
}

NoteImage _readImage(
  Map<String, dynamic> json,
  String path,
  _ReadContext context,
) {
  _keys(json, path, <String>{'id', 'bytes', 'x', 'y', 'width', 'height'});
  final String id = context.id(json['id'], path);
  final String encoded = _string(
    json['bytes'],
    '$path.bytes',
    ((_maxImageBytes + 2) ~/ 3) * 4,
  );
  // Accept only canonical standard Base64, not URI-escaped or URL-safe strings.
  if (encoded.isEmpty ||
      encoded.length % 4 != 0 ||
      !RegExp(r'^[A-Za-z0-9+/]*={0,2}$').hasMatch(encoded)) {
    _invalid('$path.bytes', 'expected canonical base64 image data');
  }
  final int padding = encoded.endsWith('==')
      ? 2
      : (encoded.endsWith('=') ? 1 : 0);
  context.addImage(encoded.length ~/ 4 * 3 - padding, path);
  Uint8List bytes;
  try {
    bytes = base64Decode(encoded);
  } on FormatException {
    _invalid('$path.bytes', 'invalid base64 image data');
  }
  if (base64Encode(bytes) != encoded) {
    _invalid('$path.bytes', 'noncanonical base64 image data');
  }
  return NoteImage(
    id: id,
    bytes: bytes,
    x: _number(json['x'], '$path.x'),
    y: _number(json['y'], '$path.y'),
    width: _positive(json['width'], '$path.width'),
    height: _positive(json['height'], '$path.height'),
  );
}

NotePage _readPage(
  Map<String, dynamic> json,
  String path,
  _ReadContext context,
) {
  _keys(json, path, <String>{
    'id',
    'title',
    'background',
    'strokes',
    'texts',
    'images',
  });
  final String id = context.id(json['id'], path);
  context.addPage(path);
  final List<dynamic> strokes = _list(json['strokes'], '$path.strokes', 100000);
  final List<dynamic> texts = _list(json['texts'], '$path.texts', 10000);
  final List<dynamic> images = _list(json['images'], '$path.images', 1000);
  return NotePage(
    id: id,
    title: _string(json['title'], '$path.title', 1000, nonEmpty: true),
    background: _choice(json['background'], '$path.background', _backgrounds),
    strokes: <InkStroke>[
      for (int i = 0; i < strokes.length; i++)
        _readStroke(
          _map(strokes[i], '$path.strokes[$i]'),
          '$path.strokes[$i]',
          context,
        ),
    ],
    texts: <NoteText>[
      for (int i = 0; i < texts.length; i++)
        _readText(
          _map(texts[i], '$path.texts[$i]'),
          '$path.texts[$i]',
          context,
        ),
    ],
    images: <NoteImage>[
      for (int i = 0; i < images.length; i++)
        _readImage(
          _map(images[i], '$path.images[$i]'),
          '$path.images[$i]',
          context,
        ),
    ],
  );
}

NoteSection _readSection(
  Map<String, dynamic> json,
  String path,
  _ReadContext context,
) {
  _keys(json, path, <String>{'id', 'name', 'color', 'pages'});
  final String id = context.id(json['id'], path);
  final List<dynamic> pages = _list(
    json['pages'],
    '$path.pages',
    1000,
    nonEmpty: true,
  );
  return NoteSection(
    id: id,
    name: _string(json['name'], '$path.name', 1000, nonEmpty: true),
    color: _integer(json['color'], '$path.color'),
    pages: <NotePage>[
      for (int i = 0; i < pages.length; i++)
        _readPage(
          _map(pages[i], '$path.pages[$i]'),
          '$path.pages[$i]',
          context,
        ),
    ],
  );
}

Notebook _readNotebook(
  Map<String, dynamic> json,
  String path,
  _ReadContext context,
) {
  _keys(json, path, <String>{'id', 'name', 'color', 'sections'});
  final String id = context.id(json['id'], path);
  final List<dynamic> sections = _list(
    json['sections'],
    '$path.sections',
    100,
    nonEmpty: true,
  );
  return Notebook(
    id: id,
    name: _string(json['name'], '$path.name', 1000, nonEmpty: true),
    color: _integer(json['color'], '$path.color'),
    sections: <NoteSection>[
      for (int i = 0; i < sections.length; i++)
        _readSection(
          _map(sections[i], '$path.sections[$i]'),
          '$path.sections[$i]',
          context,
        ),
    ],
  );
}

NotePage _readLegacyPage(
  Map<String, dynamic> json,
  String path,
  _ReadContext context,
  Map<String, Uint8List> legacyImages,
) {
  _keys(
    json,
    path,
    <String>{
      'name',
      'photo',
      'photoOffset',
      'photoScale',
      'photoAspectRatio',
      'canvasPan',
      'canvasZoom',
      'canvasRotation',
      'strokes',
    },
    optional: <String>{
      'name',
      'photo',
      'photoOffset',
      'photoScale',
      'photoAspectRatio',
      'canvasPan',
      'canvasZoom',
      'canvasRotation',
      'strokes',
    },
  );
  context.addPage(path);
  context.object(path);
  final String title = json.containsKey('name')
      ? _string(json['name'], '$path.name', 1000, nonEmpty: true)
      : 'Page 1';
  final List<dynamic> rawStrokes = json.containsKey('strokes')
      ? _list(json['strokes'], '$path.strokes', 100000)
      : <dynamic>[];
  final List<InkStroke> strokes = <InkStroke>[];
  for (int i = 0; i < rawStrokes.length; i++) {
    final String strokePath = '$path.strokes[$i]';
    final Map<String, dynamic> stroke = _map(rawStrokes[i], strokePath);
    _keys(
      stroke,
      strokePath,
      <String>{'points', 'type', 'color', 'width', 'opacity'},
      optional: <String>{'type', 'color', 'width', 'opacity'},
    );
    context.object(strokePath);
    final List<dynamic> rawPoints = _list(
      stroke['points'],
      '$strokePath.points',
      100000,
    );
    context.addPoints(rawPoints.length, strokePath);
    final List<InkPoint> points = <InkPoint>[];
    for (int j = 0; j < rawPoints.length; j++) {
      final String pointPath = '$strokePath.points[$j]';
      final Map<String, dynamic> point = _map(rawPoints[j], pointPath);
      _keys(point, pointPath, <String>{'x', 'y'});
      points.add(
        InkPoint(
          x:
              _number(
                point['x'],
                '$pointPath.x',
                min: -_coordinateLimit / pageWidth,
                max: _coordinateLimit / pageWidth,
              ) *
              pageWidth,
          y:
              _number(
                point['y'],
                '$pointPath.y',
                min: -_coordinateLimit / pageHeight,
                max: _coordinateLimit / pageHeight,
              ) *
              pageHeight,
        ),
      );
    }
    final int type = stroke.containsKey('type')
        ? _integer(stroke['type'], '$strokePath.type', max: 2)
        : 0;
    strokes.add(
      InkStroke(
        points: points,
        penType: <String>['ballpoint', 'marker', 'highlighter'][type],
        color: stroke.containsKey('color')
            ? _integer(stroke['color'], '$strokePath.color')
            : 0xff263f52,
        width: stroke.containsKey('width')
            ? _positive(stroke['width'], '$strokePath.width', max: 1000)
            : 2.4,
        opacity: stroke.containsKey('opacity')
            ? _number(stroke['opacity'], '$strokePath.opacity', min: 0, max: 1)
            : 0.95,
      ),
    );
  }
  final Map<String, dynamic>? offset = json.containsKey('photoOffset')
      ? _map(json['photoOffset'], '$path.photoOffset')
      : null;
  if (offset != null) _keys(offset, '$path.photoOffset', <String>{'x', 'y'});
  final double centerX = offset == null
      ? 0.5
      : _number(offset['x'], '$path.photoOffset.x', min: -1000, max: 1000);
  final double centerY = offset == null
      ? 0.48
      : _number(offset['y'], '$path.photoOffset.y', min: -1000, max: 1000);
  final double scale = json.containsKey('photoScale')
      ? _positive(json['photoScale'], '$path.photoScale', max: 100)
      : 0.72;
  final double aspect = json.containsKey('photoAspectRatio')
      ? _positive(
          json['photoAspectRatio'],
          '$path.photoAspectRatio',
          max: 10000,
        )
      : 1.48;
  if (json.containsKey('canvasPan')) {
    final Map<String, dynamic> pan = _map(json['canvasPan'], '$path.canvasPan');
    _keys(pan, '$path.canvasPan', <String>{'x', 'y'});
    _number(pan['x'], '$path.canvasPan.x');
    _number(pan['y'], '$path.canvasPan.y');
  }
  if (json.containsKey('canvasZoom')) {
    _positive(json['canvasZoom'], '$path.canvasZoom', max: 100);
  }
  if (json.containsKey('canvasRotation')) {
    _number(json['canvasRotation'], '$path.canvasRotation');
  }
  final String? photoPath = json['photo'] == null
      ? null
      : _string(json['photo'], '$path.photo', 32768, nonEmpty: true);
  final Uint8List? bytes = photoPath == null ? null : legacyImages[photoPath];
  final List<NoteImage> images = <NoteImage>[];
  // Reproduce the old min(viewportWidth * scale, viewportHeight * scale *
  // aspect) formula, substituting the fixed document size. Offset is a center.
  final double width = math.min(pageWidth * scale, pageHeight * scale * aspect);
  final double height = width / aspect;
  _positive(width, '$path.convertedPhotoWidth');
  _positive(height, '$path.convertedPhotoHeight');
  if (bytes != null) {
    context.object('$path.photo');
    context.addImage(bytes.length, '$path.photo');
    images.add(
      NoteImage(
        bytes: bytes,
        x: centerX * pageWidth - width / 2,
        y: centerY * pageHeight - height / 2,
        width: width,
        height: height,
      ),
    );
  }
  return NotePage(title: title, strokes: strokes, images: images);
}
