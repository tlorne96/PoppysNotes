import 'dart:math' as math;
import 'dart:ui';

import 'notebook.dart';

final _boundsCache = Expando<_CachedBounds>();

/// Bounds are cached for finished strokes, not rescanned on every camera frame.
/// Appending to an active stroke invalidates its entry without retaining pages.
Rect inkBounds(InkStroke stroke) {
  final points = stroke.points;
  final cached = _boundsCache[stroke];
  if (cached != null &&
      cached.count == points.length &&
      cached.width == stroke.width &&
      identical(cached.last, points.isEmpty ? null : points.last)) {
    return cached.bounds;
  }
  var left = double.infinity;
  var top = double.infinity;
  var right = double.negativeInfinity;
  var bottom = double.negativeInfinity;
  for (final point in points) {
    left = math.min(left, point.x);
    top = math.min(top, point.y);
    right = math.max(right, point.x);
    bottom = math.max(bottom, point.y);
  }
  final bounds = points.isEmpty
      ? Rect.zero
      : Rect.fromLTRB(left, top, right, bottom).inflate(stroke.width / 2);
  _boundsCache[stroke] = _CachedBounds(
    points.length,
    points.isEmpty ? null : points.last,
    stroke.width,
    bounds,
  );
  return bounds;
}

class _CachedBounds {
  _CachedBounds(this.count, this.last, this.width, this.bounds);
  final int count;
  final InkPoint? last;
  final double width;
  final Rect bounds;
}

/// Exact segment test: no sampling cap that could skip a tiny eraser at 6400%.
bool inkIntersectsCircle(List<InkPoint> points, Offset center, double radius) {
  final radiusSquared = radius * radius;
  for (var i = 0; i < points.length; i++) {
    final b = Offset(points[i].x, points[i].y);
    if ((b - center).distanceSquared <= radiusSquared) return true;
    if (i == 0) continue;
    final a = Offset(points[i - 1].x, points[i - 1].y);
    final delta = b - a;
    final lengthSquared = delta.distanceSquared;
    if (lengthSquared == 0) continue;
    final t =
        (((center.dx - a.dx) * delta.dx + (center.dy - a.dy) * delta.dy) /
                lengthSquared)
            .clamp(0.0, 1.0);
    if ((a + delta * t - center).distanceSquared <= radiusSquared) return true;
  }
  return false;
}

/// Returns disconnected surviving fragments, with pressure interpolated at cuts.
/// Uses local differences, so tiny cuts stay precise far from the page origin.
List<List<InkPoint>> eraseInkCircle(
  List<InkPoint> points,
  Offset center,
  double radius,
) {
  if (points.isEmpty) return [];
  if (points.length == 1) {
    return inkIntersectsCircle(points, center, radius) ? [] : [List.of(points)];
  }
  final result = <List<InkPoint>>[];
  var current = <InkPoint>[];
  void append(InkPoint point) {
    if (current.isEmpty ||
        current.last.x != point.x ||
        current.last.y != point.y) {
      current.add(point);
    }
  }

  void finish() {
    if (current.isNotEmpty) result.add(current);
    current = [];
  }

  InkPoint at(InkPoint a, InkPoint b, double t) => InkPoint(
    x: a.x + (b.x - a.x) * t,
    y: a.y + (b.y - a.y) * t,
    pressure: a.pressure + (b.pressure - a.pressure) * t,
  );

  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1];
    final b = points[i];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final x = a.x - center.dx;
    final y = a.y - center.dy;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared == 0) {
      if (x * x + y * y <= radius * radius) {
        finish();
      } else {
        append(a);
        append(b);
      }
      continue;
    }
    // Find closest point on the infinite line before solving the two roots.
    // This avoids subtracting two very large, nearly equal discriminants.
    final middle = -(x * dx + y * dy) / lengthSquared;
    final nearestX = x + middle * dx;
    final nearestY = y + middle * dy;
    final remaining =
        radius * radius - (nearestX * nearestX + nearestY * nearestY);
    if (remaining <= 0) {
      append(a);
      append(b);
      continue;
    }
    final half = math.sqrt(remaining / lengthSquared);
    final enter = math.max(0.0, middle - half);
    final exit = math.min(1.0, middle + half);
    if (enter >= exit || exit <= 0 || enter >= 1) {
      append(a);
      append(b);
      continue;
    }
    if (enter > 0) {
      append(a);
      append(at(a, b, enter));
    }
    finish();
    if (exit < 1) {
      append(at(a, b, exit));
      append(b);
    }
  }
  finish();
  return result;
}
