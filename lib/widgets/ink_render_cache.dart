import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

import '../models/canvas_transform.dart';
import '../models/notebook.dart';

const int _segmentsPerChunk = 128;

/// Incremental, camera-independent ink geometry, keyed by stroke *identity*.
///
/// Contract: an existing points list may only append immutable [InkPoint]s.
/// Replacing the list, truncating it, changing its first/previous last point,
/// or changing any style field invalidates that stroke's geometry. An arbitrary
/// earlier point replaced in place cannot be detected in O(1): replace the list
/// (even with List.of), replace the stroke, or call [clear] after such edits.
///
/// Each sealed picture contains at most 128 midpoint-quadratic segments. Only
/// the incomplete chunk (at most 127 segments) and one transient endpoint are
/// rerecorded on append. New points and bounds are visited incrementally; camera
/// changes only replay pictures. Chunk-local differences are computed in Dart
/// doubles before entering float-backed Path/Canvas storage, including a second
/// rebase within long strokes.
///
/// Counters are cumulative for this cache's lifetime, including invalidations;
/// clear/dispose do not reset them. [compiledSegmentCount] counts actual segment
/// records, including bounded incomplete-chunk rerecords and a dot as one record.
/// It is not merely the number of unique samples. One-at-a-time appends require
/// at most 130 records and two picture builds per sample, independent of the
/// length of the previously completed body.
///
/// Removed drawings become invalid: their bounds/paint throw StateError. Sync,
/// retain and clear also throw after disposal; dispose itself is idempotent.
/// A drawing remains live across sync/reset of its retained stroke, so callers
/// must sync a mutated stroke before using its bounds or painting it.
class InkRenderCache {
  InkRenderCache();

  final Map<InkStroke, InkDrawing> _drawings =
      HashMap<InkStroke, InkDrawing>.identity();
  bool _disposed = false;
  int _compiledSegmentCount = 0;
  int _pictureBuildCount = 0;

  int get compiledSegmentCount => _compiledSegmentCount;
  int get pictureBuildCount => _pictureBuildCount;

  InkDrawing sync(InkStroke stroke) {
    _checkAlive();
    final style = _InkStyle.fromStroke(stroke);
    final points = stroke.points;
    final count = points.length;
    final existing = _drawings[stroke];
    final reset =
        existing == null ||
        existing._style != style ||
        !identical(existing._points, points) ||
        count < existing._count ||
        (existing._count > 0 &&
            (!identical(existing._firstPoint, points[0]) ||
                !identical(existing._lastPoint, points[existing._count - 1])));
    final start = reset ? 0 : existing._count;
    // Validate before changing resources. A rejected append leaves the last
    // successfully synced drawing usable, rather than half-compiling it.
    for (var i = start; i < count; i++) {
      final point = points[i];
      if (!point.x.isFinite ||
          !point.y.isFinite ||
          !point.pressure.isFinite ||
          point.pressure < 0 ||
          point.pressure > 1) {
        throw ArgumentError.value(
          point,
          'stroke.points[$i]',
          'Coordinates must be finite and pressure must be in [0, 1]',
        );
      }
    }
    final drawing = existing ?? InkDrawing._(this);
    if (reset) drawing._reset(style, points);
    if (count > start) {
      for (var i = start; i < count; i++) {
        drawing._append(points[i]);
      }
      drawing._count = count;
      drawing._firstPoint = points[0];
      drawing._lastPoint = points[count - 1];
      drawing._rebuildPreview();
    }
    _drawings[stroke] = drawing;
    return drawing;
  }

  /// Evict absent stroke objects without syncing or compiling retained strokes.
  void retain(Iterable<InkStroke> strokes) {
    _checkAlive();
    final keep = HashSet<InkStroke>.identity()..addAll(strokes);
    final removed = _drawings.keys
        .where((stroke) => !keep.contains(stroke))
        .toList(growable: false);
    for (final stroke in removed) {
      _drawings.remove(stroke)!._invalidate();
    }
  }

  void clear() {
    _checkAlive();
    _clearDrawings();
  }

  void dispose() {
    if (_disposed) return;
    _clearDrawings();
    _disposed = true;
  }

  void _clearDrawings() {
    for (final drawing in _drawings.values) {
      drawing._invalidate();
    }
    _drawings.clear();
  }

  void _checkAlive() {
    if (_disposed) throw StateError('InkRenderCache has been disposed.');
  }
}

/// A live handle owned by [InkRenderCache]; it owns no camera-specific geometry.
class InkDrawing {
  InkDrawing._(this._owner);

  final InkRenderCache _owner;
  bool _valid = true;
  late _InkStyle _style;
  List<InkPoint>? _points;
  int _count = 0;
  InkPoint? _firstPoint;
  InkPoint? _lastPoint;
  Offset _strokeOrigin = Offset.zero;
  _Sample? _beforeLast;
  _Sample? _last;
  Rect? _bounds;
  final List<_PictureChunk> _sealed = <_PictureChunk>[];
  _ChunkGeometry? _pending;
  _PictureChunk? _preview;

  /// Conservative scene-space bounds, incrementally extended for new points.
  Rect get bounds {
    _checkValid();
    return _bounds ?? Rect.zero;
  }

  /// Paint to a screen-space canvas without compiling or reading stroke points.
  ///
  /// Opacity is applied once to the entire stroke, not separately to overlapping
  /// pressure segments, chunk caps, or its transient tail. The saveLayer is
  /// clipped to the viewport, never to a potentially enormous scene rectangle.
  void paint(Canvas canvas, CanvasTransform view, Size viewport) {
    _checkValid();
    final visible = view.visibleRect(viewport); // Also validates the viewport.
    if (viewport.isEmpty ||
        _bounds == null ||
        _style.opacity == 0 ||
        !visible.overlaps(_bounds!)) {
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & viewport);
    if (_style.opacity < 1) {
      final clipped = _bounds!.intersect(visible);
      final layerBounds = Rect.fromLTRB(
        (clipped.left - visible.left) * view.scale,
        (clipped.top - visible.top) * view.scale,
        (clipped.right - visible.left) * view.scale,
        (clipped.bottom - visible.top) * view.scale,
      ).inflate(1).intersect(Offset.zero & viewport);
      canvas.saveLayer(
        layerBounds,
        Paint()
          ..color = const Color(0xffffffff).withValues(alpha: _style.opacity),
      );
    }
    for (final chunk in _sealed) {
      chunk.paint(canvas, view.scale, visible);
    }
    _preview?.paint(canvas, view.scale, visible);
    if (_style.opacity < 1) canvas.restore();
    canvas.restore();
  }

  void _reset(_InkStyle style, List<InkPoint> points) {
    _releasePictures();
    _style = style;
    _points = points;
    _count = 0;
    _firstPoint = null;
    _lastPoint = null;
    _strokeOrigin = Offset.zero;
    _beforeLast = null;
    _last = null;
    _bounds = null;
    _pending = null;
  }

  void _append(InkPoint point) {
    final pointBounds = Rect.fromCircle(
      center: Offset(point.x, point.y),
      radius: _style.width / 2,
    );
    _bounds = _bounds?.expandToInclude(pointBounds) ?? pointBounds;
    if (_last == null) {
      _strokeOrigin = Offset(point.x, point.y);
      _last = _Sample(Offset.zero, point.pressure);
      return;
    }
    final next = _Sample(
      Offset(point.x - _strokeOrigin.dx, point.y - _strokeOrigin.dy),
      point.pressure,
    );
    final previous = _last!;
    final start = _beforeLast == null
        ? previous.position
        : _midpoint(_beforeLast!.position, previous.position);
    final end = _midpoint(previous.position, next.position);
    final width = _style.ballpoint
        ? _style.width * (0.5 + (previous.pressure + next.pressure) * 0.25)
        : _style.width;
    final pending = _pending ??= _ChunkGeometry(start, _style.ballpoint);
    pending.append(start, previous.position, end, width);
    if (pending.count == _segmentsPerChunk) {
      _sealed.add(_record(pending: pending));
      _pending = null; // Drop paths once the immutable picture owns the body.
    }
    _beforeLast = previous;
    _last = next;
  }

  void _rebuildPreview() {
    final replacement = _record(pending: _pending, endpoint: _last!);
    _preview?.dispose();
    _preview = replacement;
  }

  _PictureChunk _record({_ChunkGeometry? pending, _Sample? endpoint}) {
    final dot = endpoint != null && _beforeLast == null;
    final tailStart = endpoint == null || dot
        ? null
        : _midpoint(_beforeLast!.position, endpoint.position);
    final origin = pending?.origin ?? tailStart ?? endpoint!.position;
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final strokePaint = Paint()
      ..color = _style.opaqueColor
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = _style.width;
    Rect? localBounds;
    var records = 0;
    if (pending != null) {
      pending.record(canvas, strokePaint);
      localBounds = pending.bounds;
      records += pending.count;
    }
    if (endpoint != null) {
      final width =
          _style.width *
          (_style.ballpoint ? 0.5 + endpoint.pressure * 0.5 : 1.0);
      final end = endpoint.position - origin;
      final endpointBounds = Rect.fromCircle(center: end, radius: width / 2);
      if (dot) {
        canvas.drawCircle(end, width / 2, Paint()..color = _style.opaqueColor);
        localBounds = endpointBounds;
      } else {
        final start = tailStart! - origin;
        final path = Path()
          ..moveTo(start.dx, start.dy)
          ..quadraticBezierTo(end.dx, end.dy, end.dx, end.dy);
        canvas.drawPath(path, strokePaint..strokeWidth = width);
        final tailBounds = Rect.fromPoints(start, end).inflate(width / 2);
        localBounds = localBounds?.expandToInclude(tailBounds) ?? tailBounds;
      }
      records++;
    }
    final picture = recorder.endRecording();
    _owner._compiledSegmentCount += records;
    _owner._pictureBuildCount++;
    final sceneOrigin = _strokeOrigin + origin;
    return _PictureChunk(picture, sceneOrigin, localBounds!.shift(sceneOrigin));
  }

  void _releasePictures() {
    for (final chunk in _sealed) {
      chunk.dispose();
    }
    _sealed.clear();
    _preview?.dispose();
    _preview = null;
  }

  void _invalidate() {
    if (!_valid) return;
    _releasePictures();
    _pending = null;
    _points = null;
    _firstPoint = null;
    _lastPoint = null;
    _beforeLast = null;
    _last = null;
    _bounds = null;
    _valid = false;
  }

  void _checkValid() {
    if (!_valid) throw StateError('InkDrawing is no longer retained.');
  }
}

Offset _midpoint(Offset a, Offset b) => a + (b - a) / 2;

class _Sample {
  const _Sample(this.position, this.pressure);
  final Offset position;
  final double pressure;
}

class _InkStyle {
  const _InkStyle(this.color, this.width, this.opacity, this.penType);

  factory _InkStyle.fromStroke(InkStroke stroke) {
    if (!stroke.width.isFinite ||
        stroke.width <= 0 ||
        !stroke.opacity.isFinite ||
        stroke.opacity < 0 ||
        stroke.opacity > 1 ||
        stroke.color < 0 ||
        stroke.color > 0xffffffff ||
        !const <String>{
          'ballpoint',
          'marker',
          'highlighter',
        }.contains(stroke.penType)) {
      throw ArgumentError.value(stroke, 'stroke', 'Invalid ink style');
    }
    return _InkStyle(
      stroke.color,
      stroke.width,
      stroke.opacity,
      stroke.penType,
    );
  }

  final int color;
  final double width;
  final double opacity;
  final String penType;
  bool get ballpoint => penType == 'ballpoint';
  Color get opaqueColor => Color(color).withValues(alpha: 1);

  @override
  bool operator ==(Object other) =>
      other is _InkStyle &&
      color == other.color &&
      width == other.width &&
      opacity == other.opacity &&
      penType == other.penType;

  @override
  int get hashCode => Object.hash(color, width, opacity, penType);
}

/// Mutable only while incomplete; all stored coordinates are chunk-local.
class _ChunkGeometry {
  _ChunkGeometry(this.origin, this.variableWidth);

  final Offset origin;
  final bool variableWidth;
  final Path _continuous = Path();
  final List<_PressureSegment> _pressureSegments = <_PressureSegment>[];
  int count = 0;
  Rect? _bounds;
  Rect get bounds => _bounds!;

  void append(Offset start, Offset control, Offset end, double width) {
    final a = start - origin;
    final c = control - origin;
    final b = end - origin;
    final segmentBounds = Rect.fromLTRB(
      math.min(a.dx, math.min(c.dx, b.dx)),
      math.min(a.dy, math.min(c.dy, b.dy)),
      math.max(a.dx, math.max(c.dx, b.dx)),
      math.max(a.dy, math.max(c.dy, b.dy)),
    ).inflate(width / 2);
    _bounds = _bounds?.expandToInclude(segmentBounds) ?? segmentBounds;
    if (variableWidth) {
      _pressureSegments.add(
        _PressureSegment(
          Path()
            ..moveTo(a.dx, a.dy)
            ..quadraticBezierTo(c.dx, c.dy, b.dx, b.dy),
          width,
        ),
      );
    } else {
      if (count == 0) _continuous.moveTo(a.dx, a.dy);
      _continuous.quadraticBezierTo(c.dx, c.dy, b.dx, b.dy);
    }
    count++;
  }

  void record(Canvas canvas, Paint paint) {
    if (variableWidth) {
      for (final segment in _pressureSegments) {
        canvas.drawPath(segment.path, paint..strokeWidth = segment.width);
      }
    } else {
      canvas.drawPath(_continuous, paint);
    }
  }
}

class _PressureSegment {
  const _PressureSegment(this.path, this.width);
  final Path path;
  final double width;
}

class _PictureChunk {
  _PictureChunk(this.picture, this.origin, this.bounds);
  final Picture picture;
  final Offset origin;
  final Rect bounds;

  void paint(Canvas canvas, double scale, Rect visible) {
    if (!bounds.overlaps(visible)) return;
    canvas.save();
    // Subtract camera coordinates before crossing into Canvas's float storage.
    canvas.translate(
      (origin.dx - visible.left) * scale,
      (origin.dy - visible.top) * scale,
    );
    canvas.scale(scale);
    canvas.drawPicture(picture);
    canvas.restore();
  }

  void dispose() => picture.dispose();
}
