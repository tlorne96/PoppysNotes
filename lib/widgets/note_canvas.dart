import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
// Retain the SDK facade for compatibility with the original Flutter project.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/notebook.dart';
import '../models/canvas_transform.dart';
import '../models/ink_geometry.dart';
import 'ink_render_cache.dart';
import 'note_image_editor.dart';

enum CanvasTool {
  text('Text', Icons.text_fields),
  draw('Draw', Icons.edit_outlined),
  select('Move', Icons.open_with),
  eraser('Erase', Icons.auto_fix_normal_outlined);

  const CanvasTool(this.label, this.icon);
  final String label;
  final IconData icon;
}

class NoteCanvas extends StatefulWidget {
  const NoteCanvas({
    super.key,
    required this.page,
    required this.tool,
    required this.penType,
    required this.inkColor,
    required this.penWidth,
    required this.fontSize,
    required this.bold,
    required this.partialEraser,
    required this.darkMode,
    required this.onBeforeEdit,
    required this.onChanged,
    this.onBeforeInk,
    this.onInkActivityChanged,
    this.onToolRequested,
  });
  final NotePage page;
  final CanvasTool tool;
  final String penType;
  final int inkColor;
  final double penWidth;
  final double fontSize;
  final bool bold;
  final bool partialEraser;
  final bool darkMode;
  final VoidCallback onBeforeEdit;
  final VoidCallback onChanged;
  final VoidCallback? onBeforeInk;
  final ValueChanged<bool>? onInkActivityChanged;
  final ValueChanged<CanvasTool>? onToolRequested;

  @override
  State<NoteCanvas> createState() => NoteCanvasState();
}

class NoteCanvasState extends State<NoteCanvas> {
  Size _viewport = Size.zero;
  CanvasTransform _view = CanvasTransform(
    scale: 0.6,
    offset: const Offset(12, 12),
  );
  final _pageViews = <String, CanvasTransform>{};
  final _viewControls = GlobalKey();
  final _inkRepaint = ValueNotifier<int>(0);
  final _inkCache = InkRenderCache();
  List<List<InkDrawing>> _inkBatches = [];
  List<InkStroke> _batchedStrokes = [];
  bool get isInking => _inkPointer != null;
  int canvasBuildCount = 0;
  int completedInkPaintCount = 0;
  int liveInkPaintCount = 0;
  int get compiledInkSegments => _inkCache.compiledSegmentCount;
  double get _scale => _view.scale;
  double get zoomScale => _scale;
  Rect get visibleSceneRect => _view.visibleRect(_viewport);
  Offset screenToPage(Offset local) => _view.screenToScene(local);
  Offset pageToScreen(Offset scene) => _view.sceneToScreen(scene);
  String? _viewPageId;
  String? _selected;
  int? _inkPointer;
  InkStroke? _activeStroke;
  bool _erasing = false;
  bool _edited = false;
  bool _eraserHistoryRecorded = false;
  double _gestureScale = 1;
  Offset _gestureAnchor = Offset.zero;
  bool _touchGestureActive = false;
  bool _touchGestureBlocked = false;
  String? _typingId;
  DateTime? _lastTyping;
  Offset? _dragStartGlobal;
  Offset? _dragStartPosition;
  Size? _resizeStart;
  bool _imageMenuOpen = false;
  bool _imageEditing = false;
  String? _movingImageId;

  Offset _scene(Offset local) => _view.screenToScene(local);

  Offset _inside(Offset point) => Offset(
    point.dx.clamp(-9999999.0, 9999999.0).toDouble(),
    point.dy.clamp(-9999999.0, 9999999.0).toDouble(),
  );

  @override
  void didUpdateWidget(covariant NoteCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.page, widget.page)) {
      _inkPointer = null;
      _activeStroke = null;
      _edited = false;
      _typingId = null;
      _selected = null;
      _inkCache.clear();
      _inkBatches = [];
      _batchedStrokes = [];
      _movingImageId = null;
    }
    if (oldWidget.tool != widget.tool) _movingImageId = null;
  }

  @override
  void dispose() {
    _inkRepaint.dispose();
    _inkCache.dispose();
    super.dispose();
  }

  void _syncCompletedInk() {
    final completed = widget.page.strokes
        .where((stroke) => !identical(stroke, _activeStroke))
        .toList();
    var same = completed.length == _batchedStrokes.length;
    if (same) {
      for (var i = 0; i < completed.length; i++) {
        if (!identical(completed[i], _batchedStrokes[i])) {
          same = false;
          break;
        }
      }
    }
    if (same) return;
    final next = <List<InkDrawing>>[];
    const batchSize = 32;
    for (var start = 0; start < completed.length; start += batchSize) {
      final end = math.min(completed.length, start + batchSize);
      final batch = start ~/ batchSize;
      var reuse =
          batch < _inkBatches.length &&
          end <= _batchedStrokes.length &&
          _inkBatches[batch].length == end - start;
      for (var i = start; reuse && i < end; i++) {
        reuse = identical(completed[i], _batchedStrokes[i]);
      }
      next.add(
        reuse
            ? _inkBatches[batch]
            : List.unmodifiable([
                for (var i = start; i < end; i++) _inkCache.sync(completed[i]),
              ]),
      );
    }
    _inkBatches = next;
    _batchedStrokes = completed;
    _inkCache.retain(widget.page.strokes);
  }

  CanvasTransform _homeView() => CanvasTransform(
    scale: math.min(0.85, math.max(0.25, (_viewport.width - 24) / 720)),
    offset: const Offset(12, 12),
  );

  void resetView() {
    finishStroke();
    setState(() => _view = _homeView());
  }

  void zoomBy(double factor) {
    if (!factor.isFinite || factor <= 0) return;
    zoomTo(
      (_scale * factor).clamp(
        CanvasTransform.minScale,
        CanvasTransform.maxScale,
      ),
    );
  }

  void zoomTo(double scale, {Offset? focalPoint}) {
    if (!scale.isFinite || scale <= 0) return;
    finishStroke();
    setState(
      () => _view = _view.zoomAt(
        scale,
        focalPoint ?? _viewport.center(Offset.zero),
      ),
    );
  }

  void panBy(Offset screenDelta) {
    finishStroke();
    setState(() => _view = _view.panBy(screenDelta));
  }

  Rect _textBounds(NoteText text) {
    final charactersPerLine = math.max(1, (text.width - 20) / text.fontSize);
    final lines = text.text
        .split('\n')
        .fold<int>(
          0,
          (total, line) =>
              total + math.max(1, (line.length / charactersPerLine).ceil()),
        );
    return Rect.fromLTWH(
      text.x,
      text.y,
      text.width,
      (lines + 1) * text.fontSize * 1.45 + 70,
    );
  }

  Rect? _contentBounds() {
    Rect? bounds;
    void include(Rect rect) =>
        bounds = bounds == null ? rect : bounds!.expandToInclude(rect);
    for (final stroke in widget.page.strokes) {
      if (stroke.points.isNotEmpty) include(inkBounds(stroke));
    }
    for (final text in widget.page.texts) {
      include(_textBounds(text));
    }
    for (final image in widget.page.images) {
      include(Rect.fromLTWH(image.x, image.y, image.width, image.height));
    }
    return bounds;
  }

  void fitContent() {
    finishStroke();
    final bounds = _contentBounds();
    setState(
      () => _view = bounds == null
          ? _homeView()
          : CanvasTransform.fit(bounds, _viewport),
    );
  }

  bool _overControls(Offset global) {
    final box = _viewControls.currentContext?.findRenderObject() as RenderBox?;
    return box != null &&
        (Offset.zero & box.size).contains(box.globalToLocal(global));
  }

  void addText([Offset? position]) {
    finishStroke();
    widget.onBeforeEdit();
    final point = _inside(position ?? _scene(const Offset(40, 65)));
    final text = NoteText(
      x: point.dx,
      y: point.dy,
      width: 600,
      fontSize: widget.fontSize,
      bold: widget.bold,
    );
    setState(() {
      widget.page.texts.add(text);
      _selected = text.id;
      _typingId = null;
    });
    widget.onChanged();
  }

  Future<void> addImage(Uint8List bytes) async {
    // Decode and resize before keeping a self-contained image in the document.
    // The long edge is bounded, so a camera photo does not dominate every save.
    final targetPage = widget.page;
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final factor = math.min(
        1.0,
        1800 / math.max(descriptor.width, descriptor.height),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * factor).round()),
        targetHeight: math.max(1, (descriptor.height * factor).round()),
      );
      image = (await codec.getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw const FormatException('Image cannot be decoded.');
      final ratio = image.width / image.height;
      if (!mounted) return;
      if (!identical(widget.page, targetPage)) {
        throw StateError('The destination page changed. Please try again.');
      }
      finishStroke();
      widget.onBeforeEdit();
      final point = _inside(_scene(const Offset(40, 120)));
      final width = math.min(700.0, 100000.0 * ratio);
      final note = NoteImage(
        bytes: png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        x: point.dx,
        y: point.dy,
        width: width,
        height: width / ratio,
      );
      setState(() {
        widget.page.images.add(note);
        _selected = note.id;
      });
      widget.onChanged();
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  bool _canInk(PointerDownEvent event) {
    final stylus =
        event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
    final mouse =
        event.kind == PointerDeviceKind.mouse &&
        event.buttons == kPrimaryMouseButton;
    return (stylus || mouse) &&
        (widget.tool == CanvasTool.draw || widget.tool == CanvasTool.eraser);
  }

  void _down(PointerDownEvent event) {
    if (!_canInk(event) ||
        _inkPointer != null ||
        _overControls(event.position)) {
      return;
    }
    FocusScope.of(context).unfocus();
    _typingId = null;
    final point = _scene(event.localPosition);
    if (!point.dx.isFinite ||
        !point.dy.isFinite ||
        point.dx.abs() > 9999999 ||
        point.dy.abs() > 9999999) {
      return;
    }
    _inkPointer = event.pointer;
    widget.onInkActivityChanged?.call(true);
    if (_touchGestureActive) _touchGestureBlocked = true;
    _erasing =
        widget.tool == CanvasTool.eraser ||
        event.kind == PointerDeviceKind.invertedStylus ||
        (event.kind == PointerDeviceKind.stylus &&
            (event.buttons & (kPrimaryStylusButton | kSecondaryStylusButton)) !=
                0);
    _eraserHistoryRecorded = false;
    if (_erasing) {
      _erase(point);
    } else {
      (widget.onBeforeInk ?? widget.onBeforeEdit)();
      _activeStroke = InkStroke(
        color: widget.inkColor,
        width: widget.penWidth,
        opacity: widget.penType == 'highlighter'
            ? 0.28
            : widget.penType == 'marker'
            ? 0.82
            : 1,
        penType: widget.penType,
        points: [
          InkPoint(x: point.dx, y: point.dy, pressure: _pressure(event)),
        ],
      );
      setState(() {
        widget.page.strokes.add(_activeStroke!);
        _edited = true;
      });
    }
  }

  double _pressure(PointerEvent event) {
    if (event.kind == PointerDeviceKind.mouse ||
        event.pressureMax <= event.pressureMin) {
      return 1;
    }
    return ((event.pressure - event.pressureMin) /
            (event.pressureMax - event.pressureMin))
        .clamp(0.15, 1)
        .toDouble();
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _inkPointer) return;
    final point = _inside(_scene(event.localPosition));
    if (_erasing) {
      _erase(point);
      return;
    }
    _appendInk(point, _pressure(event));
  }

  void _appendInk(Offset point, double pressure, {bool endpoint = false}) {
    final stroke = _activeStroke;
    if (stroke == null) return;
    final last = stroke.points.last;
    final distance = (Offset(last.x, last.y) - point).distance;
    // Filter screen jitter, not document detail. At 6400% a 0.01-unit mark
    // must not disappear because of the old 0.8-document-unit threshold.
    if (distance < (endpoint ? 1e-10 : 0.25 / _scale) &&
        (endpoint || (pressure - last.pressure).abs() < 0.03)) {
      return;
    }
    stroke.points.add(InkPoint(x: point.dx, y: point.dy, pressure: pressure));
    // Notify only the live ink paint layer; no widget rebuild, image layout,
    // background repaint, or old-letter geometry work for a pen sample.
    _inkRepaint.value++;
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _inkPointer) return;
    if (!_erasing && _activeStroke != null) {
      _appendInk(
        _inside(_scene(event.localPosition)),
        _activeStroke!.points.last.pressure,
        endpoint: true,
      );
    }
    finishStroke();
  }

  void finishStroke() {
    final wasInking = isInking;
    final hadLiveStroke = _activeStroke != null;
    _activeStroke?.freezePoints();
    _inkPointer = null;
    _activeStroke = null;
    _eraserHistoryRecorded = false;
    if (hadLiveStroke && mounted) setState(() {});
    if (wasInking) widget.onInkActivityChanged?.call(false);
    if (_edited) {
      _edited = false;
      widget.onChanged();
    }
  }

  void _erase(Offset center) {
    final radius = 18 / _scale;
    final replacements = <InkStroke>[];
    var changed = false;
    for (final stroke in widget.page.strokes) {
      final effectiveRadius = radius + stroke.width / 2;
      final hit =
          inkBounds(stroke).overlaps(
            Rect.fromCircle(center: center, radius: effectiveRadius),
          ) &&
          inkIntersectsCircle(stroke.points, center, effectiveRadius);
      if (!hit) {
        replacements.add(stroke);
        continue;
      }
      changed = true;
      if (!widget.partialEraser) continue;
      for (final fragment in eraseInkCircle(
        stroke.points,
        center,
        effectiveRadius,
      )) {
        replacements.add(
          InkStroke(
            points: fragment,
            color: stroke.color,
            width: stroke.width,
            opacity: stroke.opacity,
            penType: stroke.penType,
          ),
        );
      }
    }
    if (!changed) return;
    if (!_eraserHistoryRecorded) {
      widget.onBeforeEdit();
      _eraserHistoryRecorded = true;
    }
    setState(() {
      widget.page.strokes = replacements;
      _edited = true;
    });
  }

  void _textChanged(NoteText note, String value) {
    final now = DateTime.now();
    if (_typingId != note.id ||
        _lastTyping == null ||
        now.difference(_lastTyping!) > const Duration(milliseconds: 900)) {
      widget.onBeforeEdit();
      _typingId = note.id;
    }
    _lastTyping = now;
    note.text = value;
    widget.onChanged();
  }

  void _startDrag(DragStartDetails details, double x, double y) {
    widget.onBeforeEdit();
    _typingId = null;
    _dragStartGlobal = details.globalPosition;
    _dragStartPosition = Offset(x, y);
  }

  Offset _dragPosition(
    DragUpdateDetails details, {
    double width = 80,
    double height = 80,
  }) {
    final point =
        _dragStartPosition! +
        (details.globalPosition - _dragStartGlobal!) / _scale;
    return _inside(point);
  }

  void _removeText(NoteText text) {
    widget.onBeforeEdit();
    setState(() => widget.page.texts.remove(text));
    widget.onChanged();
  }

  void _removeImage(NoteImage image) {
    widget.onBeforeEdit();
    setState(() => widget.page.images.remove(image));
    widget.onChanged();
  }

  Future<void> _imageActions(NoteImage note) async {
    if (isInking || _imageMenuOpen || _imageEditing) return;
    final page = widget.page;
    _imageMenuOpen = true;
    setState(() => _selected = note.id);
    String? action;
    try {
      action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(
                  title: Text('Image actions'),
                  subtitle: Text(
                    'Hold with a finger to open this menu. Edits support Undo.',
                  ),
                ),
                for (final item in <(String, String, IconData)>[
                  ('move', 'Move / resize', Icons.open_with),
                  ('flip-h', 'Flip horizontally', Icons.flip),
                  ('flip-v', 'Flip vertically', Icons.flip_camera_android),
                  ('crop', 'Crop image', Icons.crop),
                  ('delete', 'Delete image', Icons.delete_outline),
                ])
                  ListTile(
                    key: ValueKey('image-action-${item.$1}'),
                    leading: Icon(item.$3),
                    title: Text(item.$2),
                    onTap: () => Navigator.pop(context, item.$1),
                  ),
                ListTile(
                  title: const Text('Cancel'),
                  onTap: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      _imageMenuOpen = false;
    }
    if (!mounted ||
        !identical(widget.page, page) ||
        !page.images.contains(note)) {
      return;
    }
    if (action == 'move') {
      setState(() => _movingImageId = note.id);
      widget.onToolRequested?.call(CanvasTool.select);
      return;
    }
    if (action == 'delete') {
      _removeImage(note);
      return;
    }
    if (action != 'flip-h' && action != 'flip-v' && action != 'crop') return;
    _imageEditing = true;
    try {
      Rect? crop;
      if (action == 'crop') {
        crop = await showNoteImageCropDialog(context, note.bytes);
        if (crop == null || crop == const Rect.fromLTWH(0, 0, 1, 1)) return;
      }
      final bytes = crop == null
          ? await flipNoteImage(note.bytes, horizontal: action == 'flip-h')
          : await cropNoteImage(note.bytes, crop);
      if (!mounted ||
          !identical(widget.page, page) ||
          !page.images.contains(note)) {
        return;
      }
      widget.onBeforeEdit();
      final replacement = NoteImage(
        id: note.id,
        bytes: bytes,
        x: note.x + (crop?.left ?? 0) * note.width,
        y: note.y + (crop?.top ?? 0) * note.height,
        width: note.width * (crop?.width ?? 1),
        height: note.height * (crop?.height ?? 1),
      );
      setState(() => page.images[page.images.indexOf(note)] = replacement);
      widget.onChanged();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not edit this image. The original is unchanged. $error',
            ),
          ),
        );
      }
    } finally {
      _imageEditing = false;
    }
  }

  Widget _text(NoteText note, Offset origin) {
    final moving = widget.tool == CanvasTool.select;
    return Positioned(
      key: ValueKey('text-${note.id}'),
      left: note.x - origin.dx,
      top: note.y - origin.dy,
      width: note.width,
      child: IgnorePointer(
        ignoring:
            widget.tool == CanvasTool.draw || widget.tool == CanvasTool.eraser,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(
              color: moving || _selected == note.id
                  ? const Color(0xff7854ac)
                  : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (moving)
                GestureDetector(
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (details) => _startDrag(details, note.x, note.y),
                  onPanUpdate: (details) {
                    final point = _dragPosition(details, width: note.width);
                    setState(() {
                      note.x = point.dx;
                      note.y = point.dy;
                    });
                  },
                  onPanEnd: (_) => widget.onChanged(),
                  child: Container(
                    color: const Color(0xff7854ac).withValues(alpha: 0.15),
                    height: 38,
                    child: Row(
                      children: [
                        const SizedBox(width: 8),
                        const Icon(Icons.drag_indicator, size: 24),
                        const Expanded(child: Text('Text box')),
                        IconButton(
                          onPressed: () => _removeText(note),
                          icon: const Icon(Icons.close, size: 20),
                          tooltip: 'Delete text box',
                        ),
                      ],
                    ),
                  ),
                ),
              NoteTextEditor(
                key: ValueKey(note.id),
                note: note,
                readOnly: widget.tool != CanvasTool.text,
                autofocus:
                    _selected == note.id && widget.tool == CanvasTool.text,
                dark: widget.darkMode,
                onChanged: (value) => _textChanged(note, value),
                onFocus: () => setState(() => _selected = note.id),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _image(NoteImage note, Offset origin) {
    final moving =
        widget.tool == CanvasTool.select || _movingImageId == note.id;
    return Positioned(
      key: ValueKey('image-${note.id}'),
      left: note.x - origin.dx,
      top: note.y - origin.dy,
      width: note.width,
      height: note.height,
      child: GestureDetector(
        dragStartBehavior: DragStartBehavior.down,
        supportedDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          if (moving) PointerDeviceKind.stylus,
          if (moving) PointerDeviceKind.invertedStylus,
        },
        onLongPress: () => _imageActions(note),
        onSecondaryTap: () => _imageActions(note),
        onTap: moving ? () => setState(() => _selected = note.id) : null,
        onPanStart: moving
            ? (details) => _startDrag(details, note.x, note.y)
            : null,
        onPanUpdate: moving
            ? (details) {
                final point = _dragPosition(
                  details,
                  width: note.width,
                  height: note.height,
                );
                setState(() {
                  note.x = point.dx;
                  note.y = point.dy;
                });
              }
            : null,
        onPanEnd: moving ? (_) => widget.onChanged() : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              note.bytes,
              fit: BoxFit.fill,
              errorBuilder: (_, _, _) => const ColoredBox(
                color: Color(0xffeeeeee),
                child: Center(child: Text('Image unavailable')),
              ),
            ),
            if (moving)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xff7854ac), width: 3),
                ),
              ),
            if (moving)
              Positioned(
                right: 0,
                top: 0,
                child: Material(
                  color: Colors.white,
                  child: IconButton(
                    onPressed: () => _removeImage(note),
                    icon: const Icon(Icons.close, color: Colors.black),
                    tooltip: 'Delete image',
                  ),
                ),
              ),
            if (moving)
              Positioned(
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (details) {
                    widget.onBeforeEdit();
                    _dragStartGlobal = details.globalPosition;
                    _resizeStart = Size(note.width, note.height);
                  },
                  onPanUpdate: (details) {
                    final delta =
                        (details.globalPosition - _dragStartGlobal!) / _scale;
                    final ratio = _resizeStart!.width / _resizeStart!.height;
                    final maximumWidth = math.min(100000.0, 100000.0 * ratio);
                    setState(() {
                      note.width = (_resizeStart!.width + delta.dx)
                          .clamp(math.min(8.0, maximumWidth), maximumWidth)
                          .toDouble();
                      note.height = note.width / ratio;
                    });
                  },
                  onPanEnd: (_) => widget.onChanged(),
                  child: const ColoredBox(
                    color: Color(0xff7854ac),
                    child: Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(
                        Icons.open_in_full,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    canvasBuildCount++;
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.biggest;
        if (_viewPageId != widget.page.id) {
          if (_viewPageId != null) _pageViews[_viewPageId!] = _view;
          _viewPageId = widget.page.id;
          final bounds = _contentBounds();
          final farAway =
              bounds != null &&
              (bounds.left < 0 ||
                  bounds.top < 0 ||
                  bounds.right > pageWidth ||
                  bounds.bottom > pageHeight);
          _view =
              _pageViews[widget.page.id] ??
              (farAway ? CanvasTransform.fit(bounds, _viewport) : _homeView());
        }
        for (final stroke in widget.page.strokes) {
          if (!identical(stroke, _activeStroke)) stroke.freezePoints();
        }
        _syncCompletedInk();
        final visible = visibleSceneRect;
        final origin = visible.topLeft;
        final objectsVisible = visible.inflate(100 / _scale);
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: (event) {
            if (event.pointer == _inkPointer) finishStroke();
          },
          onPointerSignal: (event) {
            if (event is! PointerScrollEvent || _inkPointer != null) return;
            GestureBinding.instance.pointerSignalResolver.register(event, (
              signal,
            ) {
              final scroll = signal as PointerScrollEvent;
              setState(() {
                if (HardwareKeyboard.instance.isControlPressed ||
                    HardwareKeyboard.instance.isMetaPressed) {
                  _view = _view.zoomAt(
                    _scale *
                        math.exp(
                          (-scroll.scrollDelta.dy / 300).clamp(-10.0, 10.0),
                        ),
                    scroll.localPosition,
                  );
                } else {
                  final delta = HardwareKeyboard.instance.isShiftPressed
                      ? Offset(scroll.scrollDelta.dy, scroll.scrollDelta.dx)
                      : scroll.scrollDelta;
                  _view = _view.panBy(-delta);
                }
              });
            });
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            supportedDevices: {
              PointerDeviceKind.touch,
              PointerDeviceKind.trackpad,
              if (widget.tool == CanvasTool.select) PointerDeviceKind.mouse,
            },
            onScaleStart: (details) {
              _touchGestureActive = true;
              _touchGestureBlocked = _inkPointer != null;
              _gestureScale = _scale;
              _gestureAnchor = _scene(details.localFocalPoint);
            },
            onScaleUpdate: (details) {
              if (_inkPointer != null || _touchGestureBlocked) return;
              final scale = (_gestureScale * details.scale)
                  .clamp(CanvasTransform.minScale, CanvasTransform.maxScale)
                  .toDouble();
              setState(
                () => _view = CanvasTransform(
                  scale: scale,
                  offset: details.localFocalPoint - _gestureAnchor * scale,
                ),
              );
            },
            onScaleEnd: (_) {
              _touchGestureActive = false;
              _touchGestureBlocked = false;
            },
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: widget.tool == CanvasTool.text
                        ? (details) => addText(_scene(details.localPosition))
                        : null,
                    child: CustomPaint(
                      painter: PagePaperPainter(
                        background: widget.page.background,
                        dark: widget.darkMode,
                        view: _view,
                      ),
                    ),
                  ),
                  // Only a viewport-sized region of the world is laid out. Rebasing
                  // each object near the camera also avoids float precision loss.
                  Positioned(
                    left: 0,
                    top: 0,
                    width: _viewport.width / _scale,
                    height: _viewport.height / _scale,
                    child: Transform.scale(
                      scale: _scale,
                      alignment: Alignment.topLeft,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (final image in widget.page.images)
                            if (objectsVisible.overlaps(
                              Rect.fromLTWH(
                                image.x,
                                image.y,
                                image.width,
                                image.height,
                              ),
                            ))
                              _image(image, origin),
                          for (final text in widget.page.texts)
                            if (objectsVisible.overlaps(_textBounds(text)) ||
                                (_selected == text.id &&
                                    widget.tool == CanvasTool.text))
                              _text(text, origin),
                        ],
                      ),
                    ),
                  ),
                  for (var batch = 0; batch < _inkBatches.length; batch++)
                    IgnorePointer(
                      child: RepaintBoundary(
                        key: ValueKey('ink-${widget.page.id}-$batch'),
                        child: CustomPaint(
                          painter: _CompletedInkPainter(
                            drawings: _inkBatches[batch],
                            view: _view,
                            onPaint: () => completedInkPaintCount++,
                          ),
                        ),
                      ),
                    ),
                  IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _LiveInkPainter(
                          repaint: _inkRepaint,
                          cache: _inkCache,
                          stroke: () => _activeStroke,
                          view: _view,
                          onPaint: () => liveInkPaintCount++,
                        ),
                      ),
                    ),
                  ),
                  if (widget.page.texts.isEmpty &&
                      widget.page.images.isEmpty &&
                      widget.page.strokes.isEmpty)
                    const Positioned(
                      left: 24,
                      top: 28,
                      right: 24,
                      child: IgnorePointer(
                        child: Text(
                          'Write anywhere with your pen.\nUse fingers to pan and pinch to zoom.\nChoose a fine nib and zoom in for tiny writing.',
                          style: TextStyle(
                            color: Color(0xff8b8493),
                            fontSize: 16,
                            height: 1.7,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: Material(
                      key: _viewControls,
                      color: Theme.of(context).colorScheme.surface
                          .withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(10),
                      child: PopupMenuButton<double>(
                        tooltip: 'Zoom and canvas navigation',
                        onSelected: (value) {
                          if (value == -1) {
                            fitContent();
                          } else if (value == -2) {
                            resetView();
                          } else {
                            zoomTo(value);
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: -1,
                            child: Text('Fit all notes'),
                          ),
                          const PopupMenuItem(
                            value: -2,
                            child: Text('Return to origin'),
                          ),
                          const PopupMenuDivider(),
                          for (final scale in [
                            0.00001,
                            0.0001,
                            0.001,
                            0.01,
                            0.1,
                            0.25,
                            0.5,
                            1.0,
                            2.0,
                            4.0,
                            8.0,
                            16.0,
                            32.0,
                            64.0,
                          ])
                            PopupMenuItem(
                              value: scale,
                              child: Text(_zoomLabel(scale)),
                            ),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${_zoomLabel(_scale)} • ${widget.tool.label}',
                              ),
                              const SizedBox(width: 4),
                              const Icon(Icons.expand_more, size: 16),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

String _zoomLabel(double scale) {
  final percent = scale * 100;
  return '${percent < 1 ? percent.toStringAsPrecision(2) : percent.round()}%';
}

class NoteTextEditor extends StatefulWidget {
  const NoteTextEditor({
    super.key,
    required this.note,
    required this.readOnly,
    required this.autofocus,
    required this.dark,
    required this.onChanged,
    required this.onFocus,
  });
  final NoteText note;
  final bool readOnly;
  final bool autofocus;
  final bool dark;
  final ValueChanged<String> onChanged;
  final VoidCallback onFocus;

  @override
  State<NoteTextEditor> createState() => _NoteTextEditorState();
}

class _NoteTextEditorState extends State<NoteTextEditor> {
  late final _controller = TextEditingController(text: widget.note.text);

  @override
  void didUpdateWidget(covariant NoteTextEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.note.text) {
      _controller.value = TextEditingValue(
        text: widget.note.text,
        selection: TextSelection.collapsed(offset: widget.note.text.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    autofocus: widget.autofocus,
    readOnly: widget.readOnly,
    maxLines: null,
    onTap: widget.onFocus,
    onChanged: widget.onChanged,
    style: TextStyle(
      fontSize: widget.note.fontSize,
      fontWeight: widget.note.bold ? FontWeight.bold : FontWeight.normal,
      color: widget.dark ? const Color(0xffeeeeee) : const Color(0xff202020),
      height: 1.45,
    ),
    decoration: const InputDecoration(
      hintText: 'Type a note…',
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      contentPadding: EdgeInsets.all(10),
    ),
  );
}

/// Viewport-only adaptive guides: zooming out never paints millions of lines.
class PagePaperPainter extends CustomPainter {
  const PagePaperPainter({
    required this.background,
    required this.dark,
    required this.view,
  });
  final String background;
  final bool dark;
  final CanvasTransform view;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = dark ? const Color(0xff232128) : const Color(0xfffffdf8),
    );
    if (background == 'plain') return;
    final line = Paint()
      ..color = dark ? const Color(0xff3e3a46) : const Color(0xffddd9e5)
      ..strokeWidth = 1;
    var spacing = 44.0;
    while (spacing * view.scale < 24) {
      spacing *= 2;
    }
    while (spacing * view.scale > 120) {
      spacing /= 2;
    }
    final visible = view.visibleRect(size);
    for (
      var y = (visible.top / spacing).ceil() * spacing;
      y <= visible.bottom;
      y += spacing
    ) {
      final screen = (y - visible.top) * view.scale;
      canvas.drawLine(Offset(0, screen), Offset(size.width, screen), line);
    }
    if (background == 'grid') {
      for (
        var x = (visible.left / spacing).ceil() * spacing;
        x <= visible.right;
        x += spacing
      ) {
        final screen = (x - visible.left) * view.scale;
        canvas.drawLine(Offset(screen, 0), Offset(screen, size.height), line);
      }
    }
  }

  @override
  bool shouldRepaint(covariant PagePaperPainter oldDelegate) =>
      oldDelegate.background != background ||
      oldDelegate.dark != dark ||
      oldDelegate.view != view;
}

/// Completed letter batches have independent retained layers. Appending a
/// sample to the live stroke does not invalidate or repaint these batches.
class _CompletedInkPainter extends CustomPainter {
  const _CompletedInkPainter({
    required this.drawings,
    required this.view,
    required this.onPaint,
  });
  final List<InkDrawing> drawings;
  final CanvasTransform view;
  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
    for (final drawing in drawings) {
      drawing.paint(canvas, view, size);
    }
  }

  @override
  bool shouldRepaint(covariant _CompletedInkPainter oldDelegate) =>
      !identical(drawings, oldDelegate.drawings) ||
      view.scale != oldDelegate.view.scale ||
      view.offset != oldDelegate.view.offset;
}

/// The notifier bypasses build/layout. Incremental geometry caching visits only
/// appended points and a bounded unfinished chunk, not every earlier letter.
class _LiveInkPainter extends CustomPainter {
  _LiveInkPainter({
    required Listenable repaint,
    required this.cache,
    required this.stroke,
    required this.view,
    required this.onPaint,
  }) : super(repaint: repaint);
  final InkRenderCache cache;
  final InkStroke? Function() stroke;
  final CanvasTransform view;
  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
    final active = stroke();
    if (active != null) cache.sync(active).paint(canvas, view, size);
  }

  @override
  bool shouldRepaint(covariant _LiveInkPainter oldDelegate) => true;
}
