import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/models/canvas_transform.dart';

void expectOffsetClose(
  Offset actual,
  Offset expected, {
  double epsilon = 1e-8,
}) {
  expect(actual.dx, closeTo(expected.dx, epsilon));
  expect(actual.dy, closeTo(expected.dy, epsilon));
}

void main() {
  group('CanvasTransform mapping', () {
    test('maps fractional scene and screen coordinates in both directions', () {
      final camera = CanvasTransform(
        scale: 2.5,
        offset: const Offset(12.25, -7.5),
      );
      const scene = Offset(-4.5, 8.25);
      const screen = Offset(1, 13.125);

      expect(camera.sceneToScreen(scene), screen);
      expect(camera.screenToScene(screen), scene);
      expect(camera.screenToScene(camera.sceneToScreen(scene)), scene);
    });

    test('preserves subpixel precision at +/-500000 and maximum zoom', () {
      final camera = CanvasTransform(
        scale: CanvasTransform.maxScale,
        offset: const Offset(-31999876.75, 32000042.125),
      );
      const scene = Offset(500000.125, -499999.875);
      final screen = camera.sceneToScreen(scene);

      expect(screen, const Offset(131.25, 50.125));
      expectOffsetClose(camera.screenToScene(screen), scene, epsilon: 1e-10);
      const fineDelta = Offset(0.0001, -0.0001);
      expectOffsetClose(
        camera.sceneToScreen(scene + fineDelta) - screen,
        fineDelta * camera.scale,
        epsilon: 1e-8,
      );
    });

    test('visibleRect accounts for translation, scale, and empty viewport', () {
      final camera = CanvasTransform(scale: 2, offset: const Offset(100, -40));

      expect(
        camera.visibleRect(const Size(800, 600)),
        const Rect.fromLTRB(-50, 20, 350, 320),
      );
      expect(
        camera.visibleRect(Size.zero),
        const Rect.fromLTRB(-50, 20, -50, 20),
      );
    });

    test(
      'pan is in screen pixels, unbounded, and leaves the original intact',
      () {
        final camera = CanvasTransform(scale: 4, offset: const Offset(10, 20));
        final panned = camera.panBy(const Offset(-2000000.25, 3000000.5));

        expect(panned.scale, camera.scale);
        expect(panned.offset, const Offset(-1999990.25, 3000020.5));
        expect(camera.offset, const Offset(10, 20));
        expect(panned, isNot(same(camera)));
      },
    );
  });

  group('scale and focal anchoring', () {
    test('constructor clamps all finite positive scales to its range', () {
      for (final scale in [
        double.minPositive,
        0.000001,
        CanvasTransform.minScale,
      ]) {
        expect(
          CanvasTransform(scale: scale, offset: Offset.zero).scale,
          CanvasTransform.minScale,
        );
      }
      for (final scale in [64.0, 100.0, double.maxFinite]) {
        expect(
          CanvasTransform(scale: scale, offset: Offset.zero).scale,
          CanvasTransform.maxScale,
        );
      }
    });

    test('zoom keeps focal scene point fixed, including both clamps', () {
      final camera = CanvasTransform(
        scale: 3.25,
        offset: const Offset(-1624700.125, 1624800.25),
      );
      const focal = Offset(317.125, 239.625);
      final sceneFocal = camera.screenToScene(focal);

      for (final requested in [0.00001, 0.5, 3.25, 12.75, 1000.0]) {
        final zoomed = camera.zoomAt(requested, focal);
        expect(
          zoomed.scale,
          requested.clamp(CanvasTransform.minScale, CanvasTransform.maxScale),
        );
        expectOffsetClose(zoomed.screenToScene(focal), sceneFocal);
        expectOffsetClose(
          zoomed.sceneToScreen(sceneFocal),
          focal,
          epsilon: 1e-7,
        );
      }
      expect(camera.scale, 3.25);
      expect(camera.offset, const Offset(-1624700.125, 1624800.25));
    });

    test('zoom also anchors a focal point outside the viewport', () {
      final camera = CanvasTransform(scale: 1, offset: Offset.zero);
      const focal = Offset(-1000.25, 8000.5);
      final zoomed = camera.zoomAt(64, focal);

      expectOffsetClose(zoomed.sceneToScreen(focal), focal);
    });
  });

  group('fit', () {
    test('fits far-away bounds with default screen-pixel padding', () {
      const bounds = Rect.fromLTWH(499600, -500000, 400, 200);
      const viewport = Size(880, 680);
      final camera = CanvasTransform.fit(bounds, viewport);

      expect(camera.scale, 2);
      expectOffsetClose(
        camera.sceneToScreen(bounds.center),
        const Offset(440, 340),
      );
      expectOffsetClose(
        camera.sceneToScreen(bounds.topLeft),
        const Offset(40, 140),
      );
      expectOffsetClose(
        camera.sceneToScreen(bounds.bottomRight),
        const Offset(840, 540),
      );
      final visible = camera.visibleRect(viewport);
      expect(visible.left, lessThanOrEqualTo(bounds.left));
      expect(visible.top, lessThanOrEqualTo(bounds.top));
      expect(visible.right, greaterThanOrEqualTo(bounds.right));
      expect(visible.bottom, greaterThanOrEqualTo(bounds.bottom));
    });

    test('uses the limiting axis and custom padding', () {
      const bounds = Rect.fromLTWH(-200, 900, 100, 400);
      final camera = CanvasTransform.fit(
        bounds,
        const Size(1000, 500),
        padding: 50,
      );

      expect(camera.scale, 1);
      expectOffsetClose(
        camera.sceneToScreen(bounds.topLeft),
        const Offset(450, 50),
      );
      expectOffsetClose(
        camera.sceneToScreen(bounds.bottomRight),
        const Offset(550, 450),
      );
    });

    test('clamps large and tiny bounds, keeping their centers fixed', () {
      for (final entry in [
        (const Rect.fromLTWH(-500000, -500000, 1000000, 1000000), 0.00052),
        (const Rect.fromLTWH(500000, -500000, 0.25, 0.5), 64.0),
      ]) {
        final camera = CanvasTransform.fit(entry.$1, const Size(800, 600));
        expect(camera.scale, entry.$2);
        expectOffsetClose(
          camera.sceneToScreen(entry.$1.center),
          const Offset(400, 300),
        );
      }
    });

    test('centers points and Rect.zero at a sensible 1x scale', () {
      for (final bounds in [
        Rect.zero,
        const Rect.fromLTWH(500000.125, -500000.25, 0, 0),
      ]) {
        final camera = CanvasTransform.fit(bounds, const Size(800, 600));
        expect(camera.scale, 1);
        expectOffsetClose(
          camera.sceneToScreen(bounds.topLeft),
          const Offset(400, 300),
        );
      }
    });

    test('fits vertical and horizontal lines along their nonzero axes', () {
      for (final bounds in [
        const Rect.fromLTWH(-500000, 500000, 0, 100),
        const Rect.fromLTWH(-500000, 500000, 100, 0),
      ]) {
        final camera = CanvasTransform.fit(bounds, const Size(400, 400));
        expect(camera.scale, 3.2);
        expectOffsetClose(
          camera.sceneToScreen(bounds.center),
          const Offset(200, 200),
        );
      }
    });

    test('zero viewport and excessive padding stay finite and centered', () {
      const bounds = Rect.fromLTWH(499900, -500000, 100, 200);
      for (final viewport in [Size.zero, const Size(40, 20)]) {
        final camera = CanvasTransform.fit(bounds, viewport);
        expect(camera.scale, CanvasTransform.minScale);
        expectOffsetClose(
          camera.sceneToScreen(bounds.center),
          Offset(viewport.width / 2, viewport.height / 2),
        );
      }
      final pointCamera = CanvasTransform.fit(Rect.zero, Size.zero);
      expect(pointCamera.scale, 1);
      expect(pointCamera.offset, Offset.zero);
    });
  });

  group('invalid input', () {
    test('constructor rejects nonpositive and nonfinite scales', () {
      for (final scale in [
        0.0,
        -1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          () => CanvasTransform(scale: scale, offset: Offset.zero),
          throwsArgumentError,
        );
      }
    });

    test('constructor rejects nonfinite offsets on either axis', () {
      for (final offset in [
        const Offset(double.nan, 0),
        const Offset(0, double.nan),
        const Offset(double.infinity, 0),
        const Offset(0, double.negativeInfinity),
      ]) {
        expect(
          () => CanvasTransform(scale: 1, offset: offset),
          throwsArgumentError,
        );
      }
    });

    test('invalid zoom or pan throws without changing the original', () {
      final camera = CanvasTransform(scale: 2, offset: const Offset(10, 20));
      for (final scale in [0.0, -1.0, double.nan, double.infinity]) {
        expect(() => camera.zoomAt(scale, Offset.zero), throwsArgumentError);
      }
      expect(
        () => camera.zoomAt(3, const Offset(double.nan, 0)),
        throwsArgumentError,
      );
      expect(
        () => camera.panBy(const Offset(0, double.infinity)),
        throwsArgumentError,
      );
      expect(camera.scale, 2);
      expect(camera.offset, const Offset(10, 20));
    });

    test('mapping rejects nonfinite coordinates', () {
      final camera = CanvasTransform(scale: 1, offset: Offset.zero);
      expect(
        () => camera.screenToScene(const Offset(double.nan, 0)),
        throwsArgumentError,
      );
      expect(
        () => camera.sceneToScreen(const Offset(0, double.infinity)),
        throwsArgumentError,
      );
    });

    test('fit and visibleRect reject invalid viewport sizes', () {
      final camera = CanvasTransform(scale: 1, offset: Offset.zero);
      for (final viewport in [
        const Size(-1, 100),
        const Size(100, -1),
        const Size(double.infinity, 100),
        const Size(100, double.nan),
      ]) {
        expect(() => camera.visibleRect(viewport), throwsArgumentError);
        expect(
          () => CanvasTransform.fit(Rect.zero, viewport),
          throwsArgumentError,
        );
      }
    });

    test('fit rejects invalid padding and nonfinite or inverted bounds', () {
      const viewport = Size(800, 600);
      for (final padding in [-1.0, double.nan, double.infinity]) {
        expect(
          () => CanvasTransform.fit(Rect.zero, viewport, padding: padding),
          throwsArgumentError,
        );
      }
      for (final bounds in [
        const Rect.fromLTRB(double.nan, 0, 1, 1),
        const Rect.fromLTRB(0, 0, double.infinity, 1),
        const Rect.fromLTRB(2, 0, 1, 1),
        const Rect.fromLTRB(0, 2, 1, 1),
      ]) {
        expect(
          () => CanvasTransform.fit(bounds, viewport),
          throwsArgumentError,
        );
      }
    });
  });
}
