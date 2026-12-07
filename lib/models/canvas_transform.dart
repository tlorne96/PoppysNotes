import 'dart:math' as math;
import 'dart:ui';

/// An immutable camera mapping scene coordinates to logical screen pixels.
///
/// The mapping is `screen = scene * scale + offset`. All calculations retain
/// double precision; no integer rounding or float32 matrix storage is used.
/// Camera panning is deliberately unbounded. Safe bounds for drawing, importing,
/// or storing scene content are a separate concern for the caller.
///
/// Invalid arguments throw [ArgumentError] rather than modifying the camera.
final class CanvasTransform {
  CanvasTransform({required double scale, required Offset offset})
    : scale = _validatedScale(scale),
      offset = _validatedOffset(offset, 'offset');

  // Overview zoom must fit the full supported coordinate range on a tablet,
  // not strand distant notes outside a conventional 1%-zoom floor.
  static const double minScale = 0.00001;
  static const double maxScale = 64;

  final double scale;
  final Offset offset;

  Offset screenToScene(Offset screen) {
    return (_validatedOffset(screen, 'screen') - offset) / scale;
  }

  Offset sceneToScreen(Offset scene) {
    return _validatedOffset(scene, 'scene') * scale + offset;
  }

  /// The scene rectangle currently visible in a finite, nonnegative viewport.
  /// Zero-sized viewports produce a correspondingly degenerate rectangle.
  Rect visibleRect(Size viewport) {
    _validateViewport(viewport);
    return Rect.fromPoints(
      screenToScene(Offset.zero),
      screenToScene(Offset(viewport.width, viewport.height)),
    );
  }

  /// Changes zoom while keeping the scene point under [focal] stationary.
  ///
  /// [newScale] must be finite and positive; it is clamped before computing the
  /// new offset so the focal invariant also holds at both zoom limits.
  CanvasTransform zoomAt(double newScale, Offset focal) {
    final nextScale = _validatedScale(newScale);
    _validatedOffset(focal, 'focal');
    final sceneFocal = screenToScene(focal);
    return CanvasTransform(
      scale: nextScale,
      offset: focal - sceneFocal * nextScale,
    );
  }

  /// Translates the camera by a finite delta in logical screen pixels.
  CanvasTransform panBy(Offset delta) {
    return CanvasTransform(
      scale: scale,
      offset: offset + _validatedOffset(delta, 'delta'),
    );
  }

  /// Centers [bounds], fitting them inside [viewport] with screen-pixel padding.
  ///
  /// Bounds must be finite with nonnegative dimensions; lines are fitted along
  /// their nonzero axis, and a point (including [Rect.zero]) is centered at 1x.
  /// The viewport must be finite and nonnegative, and padding finite and
  /// nonnegative. If padding consumes the space along a nonzero bounds axis,
  /// [minScale] is used. The final scale is clamped, so containment or padding
  /// cannot be guaranteed when the minimum zoom or available space prevents it.
  static CanvasTransform fit(
    Rect bounds,
    Size viewport, {
    double padding = 40,
  }) {
    _validateViewport(viewport);
    if (!padding.isFinite || padding < 0) {
      throw ArgumentError.value(padding, 'padding', 'Must be finite and >= 0');
    }
    if (!bounds.left.isFinite ||
        !bounds.top.isFinite ||
        !bounds.right.isFinite ||
        !bounds.bottom.isFinite ||
        !bounds.width.isFinite ||
        !bounds.height.isFinite ||
        bounds.width < 0 ||
        bounds.height < 0) {
      throw ArgumentError.value(
        bounds,
        'bounds',
        'Must be finite with nonnegative dimensions',
      );
    }

    final availableWidth = math.max(0.0, viewport.width - padding * 2);
    final availableHeight = math.max(0.0, viewport.height - padding * 2);
    final widthScale = bounds.width == 0
        ? double.infinity
        : availableWidth / bounds.width;
    final heightScale = bounds.height == 0
        ? double.infinity
        : availableHeight / bounds.height;
    final isPoint = bounds.width == 0 && bounds.height == 0;
    final fitScale = isPoint ? 1.0 : math.min(widthScale, heightScale);
    final scale = fitScale.clamp(minScale, maxScale).toDouble();
    final center = Offset(
      bounds.left + bounds.width / 2,
      bounds.top + bounds.height / 2,
    );
    return CanvasTransform(
      scale: scale,
      offset: Offset(viewport.width / 2, viewport.height / 2) - center * scale,
    );
  }

  static double _validatedScale(double value) {
    if (!value.isFinite || value <= 0) {
      throw ArgumentError.value(value, 'scale', 'Must be finite and > 0');
    }
    return value.clamp(minScale, maxScale).toDouble();
  }

  static Offset _validatedOffset(Offset value, String name) {
    if (!value.dx.isFinite || !value.dy.isFinite) {
      throw ArgumentError.value(value, name, 'Must have finite coordinates');
    }
    return value;
  }

  static void _validateViewport(Size viewport) {
    if (!viewport.width.isFinite ||
        !viewport.height.isFinite ||
        viewport.width < 0 ||
        viewport.height < 0) {
      throw ArgumentError.value(
        viewport,
        'viewport',
        'Must have finite, nonnegative dimensions',
      );
    }
  }
}
