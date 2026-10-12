import 'dart:io';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static const String _darkModeKey = 'notebook_pro.dark_mode';
  bool _darkMode = false;

  @override
  void initState() {
    super.initState();
    _restoreTheme();
  }

  Future<void> _restoreTheme() async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    if (mounted) setState(() => _darkMode = preferences.getBool(_darkModeKey) ?? false);
  }

  Future<void> _toggleDarkMode() async {
    setState(() => _darkMode = !_darkMode);
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_darkModeKey, _darkMode);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Notebook Pro',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xffee7657),
          brightness: _darkMode ? Brightness.dark : Brightness.light,
        ),
        scaffoldBackgroundColor: _darkMode ? const Color(0xff171717) : const Color(0xfff5f1ea),
        useMaterial3: true,
      ),
      home: NotebookWorkspace(
        darkMode: _darkMode,
        onToggleDarkMode: _toggleDarkMode,
      ),
    );
  }
}

class NotebookWorkspace extends StatefulWidget {
  const NotebookWorkspace({super.key, required this.darkMode, required this.onToggleDarkMode});

  final bool darkMode;
  final VoidCallback onToggleDarkMode;

  @override
  State<NotebookWorkspace> createState() => _NotebookWorkspaceState();
}

enum PenType { ballpoint, marker, highlighter }

enum EraserMode { off, partial, stroke }

class InkStroke {
  InkStroke({
    required this.points,
    required this.type,
    required this.color,
    required this.width,
    required this.opacity,
  });

  final List<Offset> points;
  final PenType type;
  final Color color;
  final double width;
  final double opacity;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'points': points.map((Offset point) => <String, double>{'x': point.dx, 'y': point.dy}).toList(),
        'type': type.index,
        'color': color.toARGB32(),
        'width': width,
        'opacity': opacity,
      };

  static InkStroke fromJson(Map<String, dynamic> json) {
    final List<dynamic> rawPoints = (json['points'] as List<dynamic>? ?? <dynamic>[]);
    return InkStroke(
      points: rawPoints.map((dynamic point) {
        final Map<String, dynamic> value = point as Map<String, dynamic>;
        return Offset((value['x'] as num).toDouble(), (value['y'] as num).toDouble());
      }).toList(),
      type: PenType.values[(json['type'] as num?)?.toInt() ?? 0],
      color: Color((json['color'] as num?)?.toInt() ?? 0xff263f52),
      width: (json['width'] as num?)?.toDouble() ?? 2.4,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 0.95,
    );
  }
}

class NotebookPage {
  NotebookPage({this.name = 'Page 1'});

  String name;
  File? photo;
  List<InkStroke> inkStrokes = <InkStroke>[];
  Offset photoOffset = const Offset(0.5, 0.48);
  double photoScale = 0.72;
  double photoAspectRatio = 1.48;
  Offset canvasPan = Offset.zero;
  double canvasZoom = 1;
  double canvasRotation = 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'photo': photo?.path,
        'photoOffset': <String, double>{'x': photoOffset.dx, 'y': photoOffset.dy},
        'photoScale': photoScale,
        'photoAspectRatio': photoAspectRatio,
        'canvasPan': <String, double>{'x': canvasPan.dx, 'y': canvasPan.dy},
        'canvasZoom': canvasZoom,
        'canvasRotation': canvasRotation,
        'strokes': inkStrokes.map((InkStroke stroke) => stroke.toJson()).toList(),
      };

  static NotebookPage fromJson(Map<String, dynamic> json) {
    final NotebookPage page = NotebookPage(name: json['name'] as String? ?? 'Page 1');
    final Map<String, dynamic>? photoOffset = json['photoOffset'] as Map<String, dynamic>?;
    final Map<String, dynamic>? canvasPan = json['canvasPan'] as Map<String, dynamic>?;
    final String? photoPath = json['photo'] as String?;
    page
      ..photo = photoPath == null ? null : File(photoPath)
      ..photoOffset = Offset(
        (photoOffset?['x'] as num?)?.toDouble() ?? 0.5,
        (photoOffset?['y'] as num?)?.toDouble() ?? 0.48,
      )
      ..photoScale = (json['photoScale'] as num?)?.toDouble() ?? 0.72
      ..photoAspectRatio = (json['photoAspectRatio'] as num?)?.toDouble() ?? 1.48
      ..canvasPan = Offset(
        (canvasPan?['x'] as num?)?.toDouble() ?? 0,
        (canvasPan?['y'] as num?)?.toDouble() ?? 0,
      )
      ..canvasZoom = (json['canvasZoom'] as num?)?.toDouble() ?? 1
      ..canvasRotation = (json['canvasRotation'] as num?)?.toDouble() ?? 0
      ..inkStrokes = ((json['strokes'] as List<dynamic>?) ?? <dynamic>[])
          .map((dynamic stroke) => InkStroke.fromJson(stroke as Map<String, dynamic>))
          .toList();
    return page;
  }
}

class RenameDialog extends StatefulWidget {
  const RenameDialog({super.key, required this.title, required this.initialValue});

  final String title;
  final String initialValue;

  @override
  State<RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<RenameDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (String value) => Navigator.pop(context, value.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, _controller.text.trim()), child: const Text('Save')),
      ],
    );
  }
}

class _NotebookWorkspaceState extends State<NotebookWorkspace> {
  final ImagePicker _picker = ImagePicker();
  static const String _storageKey = 'notebook_pro.workspace.v3';
  final List<InkStroke> _inkStrokes = <InkStroke>[];
  final List<String> _notebooks = <String>['Field Notes', 'Site Survey', 'Ideas'];
  final Map<String, List<NotebookPage>> _pagesByNotebook = <String, List<NotebookPage>>{
    'Field Notes': <NotebookPage>[NotebookPage()],
    'Site Survey': <NotebookPage>[NotebookPage()],
    'Ideas': <NotebookPage>[NotebookPage()],
  };

  File? _photo;
  Uint8List? _photoBytes;
  Offset _photoOffset = const Offset(0.5, 0.48);
  double _photoScale = 0.72;
  double _photoAspectRatio = 1.48;
  Offset _canvasPan = Offset.zero;
  double _canvasZoom = 1;
  double _canvasRotation = 0;
  bool _notebookOpen = true;
  double _gestureStartZoom = 1;
  double _gestureStartRotation = 0;
  Offset _gestureStartPan = Offset.zero;
  Offset _gestureLastFocal = Offset.zero;
  String _currentNotebook = 'Field Notes';
  int _currentPageIndex = 0;
  bool _isPickingImage = false;
  PenType _penType = PenType.ballpoint;
  EraserMode _eraserMode = EraserMode.off;
  Color _inkColor = const Color(0xff263f52);
  SharedPreferences? _preferences;
  late Future<void> _restoreFuture;

  @override
  void initState() {
    super.initState();
    _restoreFuture = _restoreWorkspace();
  }

  @override
  void dispose() {
    super.dispose();
  }

  NotebookPage get _activePage => _pagesByNotebook[_currentNotebook]![_currentPageIndex];

  void _saveActivePage() {
    final NotebookPage page = _activePage;
    page
      ..photo = _photo
      ..inkStrokes = _inkStrokes
      ..photoOffset = _photoOffset
      ..photoScale = _photoScale
      ..photoAspectRatio = _photoAspectRatio
      ..canvasPan = _canvasPan
      ..canvasZoom = _canvasZoom
      ..canvasRotation = _canvasRotation;
  }

  Future<void> _restoreWorkspace() async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final String? rawWorkspace = preferences.getString(_storageKey);
    if (!mounted) return;
    _preferences = preferences;
    if (rawWorkspace == null) return;

    try {
      final Map<String, dynamic> workspace = jsonDecode(rawWorkspace) as Map<String, dynamic>;
      final List<dynamic> storedNotebooks = workspace['notebooks'] as List<dynamic>? ?? <dynamic>[];
      final Map<String, dynamic> storedPages = workspace['pages'] as Map<String, dynamic>? ?? <String, dynamic>{};
      final List<String> names = storedNotebooks.whereType<String>().toList();
      if (names.isEmpty) return;
      final Map<String, List<NotebookPage>> restoredPages = <String, List<NotebookPage>>{};
      for (final String name in names) {
        final List<dynamic> pages = storedPages[name] as List<dynamic>? ?? <dynamic>[];
        restoredPages[name] = pages
            .whereType<Map<String, dynamic>>()
            .map(NotebookPage.fromJson)
            .toList();
        if (restoredPages[name]!.isEmpty) restoredPages[name]!.add(NotebookPage());
      }
      final String currentNotebook = names.contains(workspace['currentNotebook'])
          ? workspace['currentNotebook'] as String
          : names.first;
      final int currentPage = (workspace['currentPage'] as num?)?.toInt() ?? 0;
      setState(() {
        _notebooks
          ..clear()
          ..addAll(names);
        _pagesByNotebook
          ..clear()
          ..addAll(restoredPages);
      });
      _loadPage(currentNotebook, currentPage.clamp(0, restoredPages[currentNotebook]!.length - 1).toInt());
    } catch (_) {
      // Ignore invalid old data and retain the starter workspace.
    }
  }

  Future<void> _persistWorkspace() async {
    final SharedPreferences? preferences = _preferences;
    if (preferences == null) return;
    _saveActivePage();
    final Map<String, dynamic> workspace = <String, dynamic>{
      'notebooks': _notebooks,
      'currentNotebook': _currentNotebook,
      'currentPage': _currentPageIndex,
      'pages': <String, dynamic>{
        for (final String name in _notebooks)
          name: _pagesByNotebook[name]!.map((NotebookPage page) => page.toJson()).toList(),
      },
    };
    await preferences.setString(_storageKey, jsonEncode(workspace));
  }

  void _loadPage(String notebook, int pageIndex) {
    final NotebookPage page = _pagesByNotebook[notebook]![pageIndex];
    setState(() {
      _currentNotebook = notebook;
      _currentPageIndex = pageIndex;
      _photo = page.photo;
      _photoBytes = null;
      _inkStrokes
        ..clear()
        ..addAll(page.inkStrokes);
      _photoOffset = page.photoOffset;
      _photoScale = page.photoScale;
      _photoAspectRatio = page.photoAspectRatio;
      _canvasPan = page.canvasPan;
      _canvasZoom = page.canvasZoom;
      _canvasRotation = page.canvasRotation;
      _notebookOpen = true;
    });
  }

  void _addPage() {
    _saveActivePage();
    setState(() {
      final List<NotebookPage> pages = _pagesByNotebook[_currentNotebook]!;
      pages.add(NotebookPage(name: 'Page ${pages.length + 1}'));
      _currentPageIndex++;
    });
    _loadPage(_currentNotebook, _currentPageIndex);
    _persistWorkspace();
  }

  Future<void> _pickImage(ImageSource source) async {
    await _restoreFuture;
    if (_isPickingImage) return;
    setState(() => _isPickingImage = true);

    String? imagePath;
    Uint8List? imageBytes;
    if (!kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows)) {
      if (source == ImageSource.camera) {
        if (mounted) {
          setState(() => _isPickingImage = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Camera capture is available on mobile devices.')));
        }
        return;
      }
      final PlatformFile? result = await FilePicker.pickFile(
        type: FileType.image,
      );
      if (result != null && result.path != null) {
        imagePath = result.path;
        imageBytes = await result.readAsBytes();
      }
    } else {
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        imageQuality: 92,
      );
      if (pickedFile != null) {
        imagePath = pickedFile.path;
        imageBytes = await pickedFile.readAsBytes();
      }
    }

    if (!mounted) return;
    setState(() {
      _isPickingImage = false;
      if (imagePath != null && imageBytes != null) {
        _photo = File(imagePath);
        _photoBytes = imageBytes;
        _photoOffset = const Offset(0.5, 0.48);
        _photoScale = 0.72;
      }
    });
    if (imageBytes != null) {
      try {
        final ui.Codec codec = await ui.instantiateImageCodec(imageBytes);
        final ui.FrameInfo frame = await codec.getNextFrame();
        final double aspectRatio = frame.image.width / frame.image.height;
        frame.image.dispose();
        codec.dispose();
        if (mounted) setState(() => _photoAspectRatio = aspectRatio);
      } catch (_) {
        // Keep the default ratio when image metadata cannot be read.
      }
    }
    _persistWorkspace();
  }

  void _showImportMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from photos'),
              onTap: () {
                Navigator.pop(context);
                _pickImage(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(context);
                _pickImage(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showEraserMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Eraser', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                children: [
                  _eraserChoice(EraserMode.off, 'Pen'),
                  _eraserChoice(EraserMode.partial, 'Partial'),
                  _eraserChoice(EraserMode.stroke, 'Stroke'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _eraserChoice(EraserMode mode, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _eraserMode == mode,
      onSelected: (_) {
        setState(() => _eraserMode = mode);
        Navigator.pop(context);
      },
    );
  }

  void _startStroke(Offset point, Size size, double pressure) {
    final Size workspaceSize = _workspaceSize(size);
    setState(() {
      _inkStrokes.add(InkStroke(
        points: <Offset>[_normalize(_canvasPointFromScreen(point, size), workspaceSize)],
        type: _penType,
        color: _inkColor,
        width: _strokeWidth(pressure),
        opacity: _strokeOpacity,
      ));
    });
    _persistWorkspace();
  }

  void _extendStroke(Offset point, Size size) {
    if (_inkStrokes.isEmpty) return;
    final Size workspaceSize = _workspaceSize(size);
    setState(() => _inkStrokes.last.points.add(_normalize(_canvasPointFromScreen(point, size), workspaceSize)));
    _persistWorkspace();
  }

  void _eraseAt(Offset point, Size size) {
    final Size workspaceSize = _workspaceSize(size);
    final Offset scenePoint = _normalize(_canvasPointFromScreen(point, size), workspaceSize);
    final double radius = 22 / math.min(size.width, size.height);
    bool changed = false;

    setState(() {
      for (int strokeIndex = _inkStrokes.length - 1; strokeIndex >= 0; strokeIndex--) {
        final InkStroke stroke = _inkStrokes[strokeIndex];
        final bool hit = stroke.points.any((Offset inkPoint) => (inkPoint - scenePoint).distance <= radius);
        if (!hit) continue;
        changed = true;
        if (_eraserMode == EraserMode.stroke) {
          _inkStrokes.removeAt(strokeIndex);
        } else {
          stroke.points.removeWhere((Offset inkPoint) => (inkPoint - scenePoint).distance <= radius);
          if (stroke.points.length < 2) _inkStrokes.removeAt(strokeIndex);
        }
      }
    });
    if (changed) _persistWorkspace();
  }

  double _strokeWidth(double pressure) {
    final double base = switch (_penType) {
      PenType.ballpoint => 2.4,
      PenType.marker => 6,
      PenType.highlighter => 16,
    };
    return base * (0.7 + pressure.clamp(0, 1) * 0.6);
  }

  double get _strokeOpacity => switch (_penType) {
        PenType.ballpoint => 0.95,
        PenType.marker => 0.82,
        PenType.highlighter => 0.28,
      };

  void _resetView() {
    setState(() {
      _canvasPan = Offset.zero;
      _canvasZoom = 1;
      _canvasRotation = 0;
    });
    _persistWorkspace();
  }

  void _openNotebook(String name, {bool closeMenu = true}) {
    _saveActivePage();
    _loadPage(name, 0);
    if (closeMenu) Navigator.pop(context);
  }

  void _createNotebook() {
    final String name = 'Notebook ${_notebooks.length + 1}';
    setState(() {
      _notebooks.add(name);
      _pagesByNotebook[name] = <NotebookPage>[NotebookPage()];
      _currentNotebook = name;
      _currentPageIndex = 0;
      _notebookOpen = true;
    });
    _loadPage(name, 0);
    _persistWorkspace();
  }

  Future<String?> _askForName(String title, String initialValue) async {
    final String? result = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => RenameDialog(title: title, initialValue: initialValue),
    );
    return result == null || result.isEmpty ? null : result;
  }

  Future<void> _renameNotebook(String oldName) async {
    Navigator.pop(context);
    await Future<void>.delayed(Duration.zero);
    final String? newName = await _askForName('Rename notebook', oldName);
    if (!mounted || newName == null || newName == oldName || _pagesByNotebook.containsKey(newName)) return;
    _saveActivePage();
    setState(() {
      final int index = _notebooks.indexOf(oldName);
      _notebooks[index] = newName;
      _pagesByNotebook[newName] = _pagesByNotebook.remove(oldName)!;
      if (_currentNotebook == oldName) _currentNotebook = newName;
    });
    _persistWorkspace();
  }

  Future<void> _renamePage() async {
    Navigator.pop(context);
    await Future<void>.delayed(Duration.zero);
    final String? newName = await _askForName('Rename page', _activePage.name);
    if (!mounted || newName == null || newName == _activePage.name) return;
    setState(() => _activePage.name = newName);
    _persistWorkspace();
  }

  void _showPageMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (BuildContext context) => SafeArea(
        child: Wrap(
          children: [
            const ListTile(title: Text('Pages', style: TextStyle(fontWeight: FontWeight.w700))),
            for (int index = 0; index < _pagesByNotebook[_currentNotebook]!.length; index++)
              ListTile(
                leading: Icon(index == _currentPageIndex ? Icons.description : Icons.description_outlined),
                title: Text(_pagesByNotebook[_currentNotebook]![index].name),
                trailing: index == _currentPageIndex
                    ? IconButton(onPressed: _renamePage, icon: const Icon(Icons.edit_outlined), tooltip: 'Rename page')
                    : null,
                onTap: () {
                  Navigator.pop(context);
                  _saveActivePage();
                  _loadPage(_currentNotebook, index);
                },
              ),
            ListTile(
              leading: const Icon(Icons.note_add_outlined),
              title: const Text('Add page'),
              onTap: () {
                Navigator.pop(context);
                _addPage();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showNotebookMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: Wrap(
          children: [
            const ListTile(title: Text('Your notebooks', style: TextStyle(fontWeight: FontWeight.w700))),
            for (final String notebook in _notebooks)
              ListTile(
                leading: Icon(notebook == _currentNotebook ? Icons.book : Icons.book_outlined),
                title: Text(notebook),
                trailing: IconButton(
                  onPressed: () => _renameNotebook(notebook),
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'Rename notebook',
                ),
                onTap: () => _openNotebook(notebook),
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('New notebook'),
              onTap: () {
                _createNotebook();
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('Close notebook'),
              onTap: () {
                setState(() => _notebookOpen = false);
                _persistWorkspace();
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  Offset _normalize(Offset point, Size size) =>
      Offset(point.dx / size.width, point.dy / size.height);

  Offset _canvasPointFromScreen(Offset point, Size size) {
    final Size workspaceSize = _workspaceSize(size);
    final Offset viewportCenter = Offset(size.width / 2, size.height / 2);
    final Offset workspaceCenter = Offset(workspaceSize.width / 2, workspaceSize.height / 2);
    final Offset translated = point - viewportCenter - _canvasPan;
    final double cosine = math.cos(-_canvasRotation);
    final double sine = math.sin(-_canvasRotation);
    final Offset unrotated = Offset(
      translated.dx * cosine - translated.dy * sine,
      translated.dx * sine + translated.dy * cosine,
    );
    return workspaceCenter + unrotated / _canvasZoom;
  }

  void _beginCanvasGesture(ScaleStartDetails details) {
    _gestureStartZoom = _canvasZoom;
    _gestureStartRotation = _canvasRotation;
    _gestureStartPan = _canvasPan;
    _gestureLastFocal = details.focalPoint;
  }

  void _updateCanvasGesture(ScaleUpdateDetails details) {
    final Offset focalDelta = details.focalPoint - _gestureLastFocal;
    _gestureLastFocal = details.focalPoint;
    setState(() {
      _canvasPan = _gestureStartPan + focalDelta;
      _canvasZoom = (_gestureStartZoom * details.scale).clamp(0.35, 3.5);
      _canvasRotation = _gestureStartRotation + details.rotation;
    });
  }

  bool _isStylus(PointerEvent event) =>
      event.kind == PointerDeviceKind.stylus || event.kind == PointerDeviceKind.invertedStylus;

  Size _workspaceSize(Size viewportSize) => Size(
        viewportSize.width,
        viewportSize.height,
      );

  @override
  Widget build(BuildContext context) {
    if (!_notebookOpen) return _buildClosedNotebookView();
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(),
            Expanded(child: _buildCanvas()),
            _buildToolBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildClosedNotebookView() {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.menu_book_outlined, size: 48),
                  const SizedBox(height: 16),
                  const Text('Poppy\'s Notes', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  const Text('Open a notebook', textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  for (final String notebook in _notebooks)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: OutlinedButton.icon(
                        onPressed: () => _openNotebook(notebook, closeMenu: false),
                        icon: const Icon(Icons.book_outlined),
                        label: Text(notebook),
                      ),
                    ),
                  const SizedBox(height: 6),
                  FilledButton.icon(
                    onPressed: _createNotebook,
                    icon: const Icon(Icons.add),
                    label: const Text('New notebook'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      child: Row(
        children: [
          const Icon(Icons.menu_book_outlined, size: 25),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              onTap: _showNotebookMenu,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('NOTEBOOK', style: TextStyle(fontSize: 11, letterSpacing: 1.5, fontWeight: FontWeight.w700)),
                    Row(
                      children: [
                        Flexible(child: Text(_notebookOpen ? _currentNotebook : 'No notebook open', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
                        const Icon(Icons.expand_more, size: 19),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(onPressed: () {}, icon: const Icon(Icons.undo_rounded), tooltip: 'Undo'),
          IconButton(onPressed: () {}, icon: const Icon(Icons.redo_rounded), tooltip: 'Redo'),
          IconButton(onPressed: _resetView, icon: const Icon(Icons.center_focus_strong), tooltip: 'Reset view'),
          IconButton(
            onPressed: widget.onToggleDarkMode,
            icon: Icon(widget.darkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            tooltip: widget.darkMode ? 'Use light mode' : 'Use dark mode',
          ),
          IconButton(onPressed: _showImportMenu, icon: const Icon(Icons.add_photo_alternate_outlined), tooltip: 'Add media'),
        ],
      ),
    );
  }

  Widget _buildCanvas() {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = Size(constraints.maxWidth, constraints.maxHeight);
        final Size workspaceSize = _workspaceSize(size);
        final double photoWidth = math.min(
          size.width * _photoScale,
          size.height * _photoScale * _photoAspectRatio,
        );
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (PointerDownEvent event) {
            if (_isStylus(event)) {
              if (_eraserMode == EraserMode.off) {
                _startStroke(event.localPosition, size, event.pressure);
              } else {
                _eraseAt(event.localPosition, size);
              }
            }
          },
          onPointerMove: (PointerMoveEvent event) {
            if (_isStylus(event)) {
              if (_eraserMode == EraserMode.off) {
                _extendStroke(event.localPosition, size);
              } else {
                _eraseAt(event.localPosition, size);
              }
            }
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: widget.darkMode ? const Color(0xff171717) : const Color(0xfff5f1ea)),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  supportedDevices: const <PointerDeviceKind>{PointerDeviceKind.touch},
                  onScaleStart: _beginCanvasGesture,
                  onScaleUpdate: _updateCanvasGesture,
                  child: Center(
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..translateByDouble(_canvasPan.dx, _canvasPan.dy, 0, 1)
                        ..scaleByDouble(_canvasZoom, _canvasZoom, 1, 1)
                        ..rotateZ(_canvasRotation),
                      child: SizedBox(
                        width: workspaceSize.width,
                        height: workspaceSize.height,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (_photo != null)
                              Positioned(
                                left: _photoOffset.dx * workspaceSize.width - photoWidth / 2,
                                top: _photoOffset.dy * workspaceSize.height - photoWidth / _photoAspectRatio / 2,
                                width: photoWidth,
                                height: photoWidth / _photoAspectRatio,
                                child: _photoBytes == null
                                    ? Image.file(_photo!, fit: BoxFit.contain)
                                    : Image.memory(_photoBytes!, fit: BoxFit.contain, gaplessPlayback: true),
                              ),
                            CustomPaint(painter: InkPainter(strokes: _inkStrokes, zoom: _canvasZoom)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (_photo == null && _notebookOpen)
                  const IgnorePointer(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_photo_alternate_outlined, size: 42, color: Color(0xff9b9288)),
                          SizedBox(height: 12),
                          Text('Add a photo to start a page', style: TextStyle(color: Color(0xff716960), fontSize: 16)),
                          SizedBox(height: 5),
                          Text('Your stylus ink will stay on top', style: TextStyle(color: Color(0xff9b9288))),
                        ],
                      ),
                    ),
                  ),
                if (!_notebookOpen)
                  const Center(child: Text('Notebook closed', style: TextStyle(fontSize: 17, color: Color(0xff716960)))),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildToolBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
      child: Row(
        children: [
          IconButton(
            onPressed: _showPenMenu,
            icon: Icon(_penIcon, color: _inkColor),
            tooltip: 'Pen settings',
          ),
          IconButton(
            onPressed: _showEraserMenu,
            icon: Icon(Icons.auto_fix_normal_outlined, color: _eraserMode == EraserMode.off ? null : const Color(0xffee7657)),
            tooltip: 'Eraser',
          ),
          InkWell(
            onTap: _showPageMenu,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Text(_activePage.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
          IconButton(onPressed: _addPage, icon: const Icon(Icons.note_add_outlined), tooltip: 'Add page'),
          const Spacer(),
          if (_isPickingImage)
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
          else
            FilledButton.icon(
              onPressed: _showImportMenu,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Media'),
            ),
        ],
      ),
    );
  }

  IconData get _penIcon => switch (_penType) {
        PenType.ballpoint => Icons.edit,
        PenType.marker => Icons.brush,
        PenType.highlighter => Icons.highlight,
      };

  void _showPenMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 24 + MediaQuery.viewPaddingOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Pen settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                children: [
                  for (final PenType type in PenType.values)
                    ChoiceChip(
                      label: Text(_penLabel(type)),
                      avatar: Icon(_penIconFor(type), size: 17),
                      selected: _penType == type,
                      onSelected: (_) {
                        setState(() {
                          _penType = type;
                          _eraserMode = EraserMode.off;
                        });
                        setSheetState(() {});
                      },
                    ),
                ],
              ),
              const SizedBox(height: 18),
              const Text('Ink color', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 13,
                children: [
                  for (final Color color in _inkColors)
                    InkWell(
                      onTap: () {
                        setState(() => _inkColor = color);
                        setSheetState(() {});
                      },
                      borderRadius: BorderRadius.circular(20),
                      child: CircleAvatar(
                        radius: 18,
                        backgroundColor: color,
                        child: _inkColor == color ? const Icon(Icons.check, color: Colors.white, size: 18) : null,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const List<Color> _inkColors = <Color>[
    Color(0xff263f52),
    Color(0xff202020),
    Color(0xffb64242),
    Color(0xff2e6b56),
    Color(0xff82602e),
  ];

  String _penLabel(PenType type) => switch (type) {
        PenType.ballpoint => 'Ballpoint',
        PenType.marker => 'Marker',
        PenType.highlighter => 'Highlighter',
      };

  IconData _penIconFor(PenType type) => switch (type) {
        PenType.ballpoint => Icons.edit,
        PenType.marker => Icons.brush,
        PenType.highlighter => Icons.highlight,
      };

}

class InkPainter extends CustomPainter {
  const InkPainter({required this.strokes, required this.zoom});

  final List<InkStroke> strokes;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    for (final InkStroke stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final Paint inkPaint = Paint()
        ..color = stroke.color.withValues(alpha: stroke.opacity)
        ..strokeWidth = stroke.width / zoom
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final Path path = Path()..moveTo(stroke.points.first.dx * size.width, stroke.points.first.dy * size.height);
      for (final Offset point in stroke.points.skip(1)) {
        path.lineTo(point.dx * size.width, point.dy * size.height);
      }
      canvas.drawPath(path, inkPaint);
    }
  }

  @override
  bool shouldRepaint(covariant InkPainter oldDelegate) => true;
}
