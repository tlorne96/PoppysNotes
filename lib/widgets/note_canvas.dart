import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
// Retain the SDK facade for compatibility with the original Flutter project.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/notebook.dart';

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

  @override
  State<NoteCanvas> createState() => NoteCanvasState();
}

class NoteCanvasState extends State<NoteCanvas> {
  Size _viewport = Size.zero;
  double _scale = 0.6;
  Offset _offset = const Offset(12, 12);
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

  Offset _scene(Offset local) => (local - _offset) / _scale;

  Offset _inside(Offset point) => Offset(
    point.dx.clamp(0, pageWidth).toDouble(),
    point.dy.clamp(0, pageHeight).toDouble(),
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
    }
  }

  void resetView() {
    setState(() {
      _scale = math.min(0.85, math.max(0.25, (_viewport.width - 24) / 720));
      _offset = const Offset(12, 12);
    });
  }

  void zoomBy(double factor) {
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    final anchor = _scene(center);
    setState(() {
      _scale = (_scale * factor).clamp(0.15, 3).toDouble();
      _offset = center - anchor * _scale;
    });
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
      final width = math
          .min(700.0, pageWidth - point.dx)
          .clamp(80.0, 700.0)
          .toDouble();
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
    if (!_canInk(event) || _inkPointer != null) return;
    FocusScope.of(context).unfocus();
    _typingId = null;
    final point = _scene(event.localPosition);
    if (point.dx < 0 ||
        point.dy < 0 ||
        point.dx > pageWidth ||
        point.dy > pageHeight) {
      return;
    }
    _inkPointer = event.pointer;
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
      widget.onBeforeEdit();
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
    final stroke = _activeStroke;
    if (stroke == null) return;
    final last = stroke.points.last;
    if ((Offset(last.x, last.y) - point).distance < 0.8) return;
    setState(
      () => stroke.points.add(
        InkPoint(x: point.dx, y: point.dy, pressure: _pressure(event)),
      ),
    );
  }

  void finishStroke() {
    _inkPointer = null;
    _activeStroke = null;
    _eraserHistoryRecorded = false;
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
      final samples = <InkPoint>[];
      for (var i = 0; i < stroke.points.length; i++) {
        final point = stroke.points[i];
        if (i > 0) {
          final previous = stroke.points[i - 1];
          final distance =
              (Offset(point.x, point.y) - Offset(previous.x, previous.y))
                  .distance;
          final steps = (distance / math.max(4, radius / 2)).ceil().clamp(
            1,
            200,
          );
          for (var step = 1; step < steps; step++) {
            final t = step / steps;
            samples.add(
              InkPoint(
                x: previous.x + (point.x - previous.x) * t,
                y: previous.y + (point.y - previous.y) * t,
                pressure:
                    previous.pressure +
                    (point.pressure - previous.pressure) * t,
              ),
            );
          }
        }
        samples.add(point);
      }
      final hit = samples.any(
        (point) => (Offset(point.x, point.y) - center).distance <= radius,
      );
      if (!hit) {
        replacements.add(stroke);
        continue;
      }
      changed = true;
      if (!widget.partialEraser) continue;
      var segment = <InkPoint>[];
      void keepSegment() {
        if (segment.isNotEmpty) {
          replacements.add(
            InkStroke(
              points: segment,
              color: stroke.color,
              width: stroke.width,
              opacity: stroke.opacity,
              penType: stroke.penType,
            ),
          );
        }
        segment = [];
      }

      for (final point in samples) {
        if ((Offset(point.x, point.y) - center).distance <= radius) {
          keepSegment();
        } else {
          segment.add(point);
        }
      }
      keepSegment();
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
    return Offset(
      point.dx.clamp(0, math.max(0, pageWidth - width)).toDouble(),
      point.dy.clamp(0, math.max(0, pageHeight - height)).toDouble(),
    );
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

  Widget _text(NoteText note) {
    final moving = widget.tool == CanvasTool.select;
    return Positioned(
      left: note.x,
      top: note.y,
      width: note.width,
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
              autofocus: _selected == note.id && widget.tool == CanvasTool.text,
              dark: widget.darkMode,
              onChanged: (value) => _textChanged(note, value),
              onFocus: () => setState(() => _selected = note.id),
            ),
          ],
        ),
      ),
    );
  }

  Widget _image(NoteImage note) {
    final moving = widget.tool == CanvasTool.select;
    return Positioned(
      left: note.x,
      top: note.y,
      width: note.width,
      height: note.height,
      child: GestureDetector(
        onTap: () => setState(() => _selected = note.id),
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
                  onPanStart: (details) {
                    widget.onBeforeEdit();
                    _dragStartGlobal = details.globalPosition;
                    _resizeStart = Size(note.width, note.height);
                  },
                  onPanUpdate: (details) {
                    final delta =
                        (details.globalPosition - _dragStartGlobal!) / _scale;
                    final ratio = _resizeStart!.width / _resizeStart!.height;
                    setState(() {
                      note.width = (_resizeStart!.width + delta.dx)
                          .clamp(80.0, math.max(80, pageWidth - note.x))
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
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.biggest;
        if (_viewPageId != widget.page.id) {
          _viewPageId = widget.page.id;
          _scale = math.min(0.85, math.max(0.25, (_viewport.width - 24) / 720));
          _offset = const Offset(12, 12);
        }
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: (event) {
            if (event.pointer == _inkPointer) finishStroke();
          },
          onPointerCancel: (event) {
            if (event.pointer == _inkPointer) finishStroke();
          },
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              GestureBinding.instance.pointerSignalResolver.register(event, (
                event,
              ) {
                setState(
                  () => _offset -= (event as PointerScrollEvent).scrollDelta,
                );
              });
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            supportedDevices: {
              PointerDeviceKind.touch,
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
              setState(() {
                _scale = (_gestureScale * details.scale)
                    .clamp(0.15, 3)
                    .toDouble();
                _offset = details.localFocalPoint - _gestureAnchor * _scale;
              });
            },
            onScaleEnd: (_) {
              _touchGestureActive = false;
              _touchGestureBlocked = false;
            },
            child: ClipRect(
              child: ColoredBox(
                color: widget.darkMode
                    ? const Color(0xff0d0d0d)
                    : const Color(0xffdedbd7),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      width: pageWidth,
                      height: pageHeight,
                      child: Transform(
                        alignment: Alignment.topLeft,
                        transform: Matrix4.identity()
                          ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
                          ..scaleByDouble(_scale, _scale, 1, 1),
                        child: RepaintBoundary(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapUp: widget.tool == CanvasTool.text
                                    ? (details) =>
                                          addText(details.localPosition)
                                    : null,
                                child: CustomPaint(
                                  painter: PagePaperPainter(
                                    background: widget.page.background,
                                    dark: widget.darkMode,
                                  ),
                                ),
                              ),
                              for (final image in widget.page.images)
                                _image(image),
                              for (final text in widget.page.texts) _text(text),
                              IgnorePointer(
                                child: CustomPaint(
                                  painter: InkPainter(
                                    strokes: widget.page.strokes,
                                  ),
                                ),
                              ),
                              if (widget.page.texts.isEmpty &&
                                  widget.page.images.isEmpty &&
                                  widget.page.strokes.isEmpty)
                                const Positioned(
                                  left: 80,
                                  top: 90,
                                  child: IgnorePointer(
                                    child: Text(
                                      'Write with your pen, or choose Text to type.\nUse fingers to pan and pinch to zoom.',
                                      style: TextStyle(
                                        color: Color(0xff8b8493),
                                        fontSize: 26,
                                        height: 1.7,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface
                                .withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Text(
                              '${(_scale * 100).round()}% • ${widget.tool.label}',
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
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

class PagePaperPainter extends CustomPainter {
  const PagePaperPainter({required this.background, required this.dark});
  final String background;
  final bool dark;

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
    for (double y = 0; y < size.height; y += 44) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    if (background == 'grid') {
      for (double x = 0; x < size.width; x += 44) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      }
    }
  }

  @override
  bool shouldRepaint(covariant PagePaperPainter oldDelegate) =>
      oldDelegate.background != background || oldDelegate.dark != dark;
}

class InkPainter extends CustomPainter {
  const InkPainter({required this.strokes});
  final List<InkStroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final paint = Paint()
        ..color = Color(stroke.color).withValues(alpha: stroke.opacity)
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (stroke.points.length == 1) {
        final point = stroke.points.first;
        canvas.drawCircle(
          Offset(point.x, point.y),
          stroke.width / 2,
          paint..style = PaintingStyle.fill,
        );
      } else if (stroke.penType == 'ballpoint') {
        for (var i = 1; i < stroke.points.length; i++) {
          final a = stroke.points[i - 1];
          final b = stroke.points[i];
          paint.strokeWidth =
              stroke.width * (0.5 + (a.pressure + b.pressure) * 0.25);
          canvas.drawLine(Offset(a.x, a.y), Offset(b.x, b.y), paint);
        }
      } else {
        final path = Path()
          ..moveTo(stroke.points.first.x, stroke.points.first.y);
        for (final point in stroke.points.skip(1)) {
          path.lineTo(point.x, point.y);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant InkPainter oldDelegate) => true;
}
