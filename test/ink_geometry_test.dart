import 'package:flutter_test/flutter_test.dart';
import 'package:notebook_pro/models/notebook.dart';
import 'package:notebook_pro/models/ink_geometry.dart';

void main() {
  test('tiny eraser hits the middle of a very long unsampled segment', () {
    final points = [
      const InkPoint(x: -500000, y: 250000),
      const InkPoint(x: 500000, y: 250000),
    ];
    expect(
      inkIntersectsCircle(points, const Offset(123.456, 250000), 0.01),
      isTrue,
    );
    expect(
      inkIntersectsCircle(points, const Offset(123.456, 250001), 0.01),
      isFalse,
    );
    final fragments = eraseInkCircle(
      points,
      const Offset(123.456, 250000),
      0.01,
    );
    expect(fragments, hasLength(2));
    expect(fragments[0].last.x, closeTo(123.446, 1e-7));
    expect(fragments[1].first.x, closeTo(123.466, 1e-7));
  });
  test(
    'partial eraser interpolates pressure and never bridges the erased gap',
    () {
      final fragments = eraseInkCircle(
        [
          const InkPoint(x: 0, y: 0, pressure: 0.2),
          const InkPoint(x: 10, y: 0, pressure: 1),
        ],
        const Offset(5, 0),
        1,
      );
      expect(fragments, hasLength(2));
      expect(fragments.first.last.x, closeTo(4, 1e-10));
      expect(fragments.first.last.pressure, closeTo(0.52, 1e-10));
      expect(fragments.last.first.x, closeTo(6, 1e-10));
      expect(fragments.last.first.pressure, closeTo(0.68, 1e-10));
    },
  );
  test('micro writing far from the origin is cut accurately', () {
    final fragments = eraseInkCircle(
      [
        const InkPoint(x: -500000.05, y: -500000),
        const InkPoint(x: -499999.95, y: -500000),
      ],
      const Offset(-500000, -500000),
      0.005,
    );
    expect(fragments, hasLength(2));
    expect(fragments.first.last.x, closeTo(-500000.005, 1e-8));
    expect(fragments.last.first.x, closeTo(-499999.995, 1e-8));
  });
  test('empty, duplicate-point and dot strokes erase safely', () {
    expect(eraseInkCircle([], Offset.zero, 1), isEmpty);
    final dot = [const InkPoint(x: 0, y: 0)];
    expect(eraseInkCircle(dot, Offset.zero, 1), isEmpty);
    expect(eraseInkCircle(dot, const Offset(10, 0), 1), hasLength(1));
    expect(eraseInkCircle([...dot, ...dot], Offset.zero, 1), isEmpty);
  });
  test('stroke entering, exiting and reentering circle produces separate fragments', () {
    final fragments = eraseInkCircle(
      [
        const InkPoint(x: -10, y: 0),
        const InkPoint(x: 0, y: 0),
        const InkPoint(x: 10, y: 0),
        const InkPoint(x: 0, y: 0),
        const InkPoint(x: -10, y: 0),
      ],
      Offset.zero,
      2,
    );
    expect(fragments, hasLength(3));
    for (final fragment in fragments) {
      for (final point in fragment) {
        expect(point.x.abs(), greaterThanOrEqualTo(2 - 1e-9));
      }
    }
  });
  test(
    'tangent line remains connected rather than deleting a zero-length gap',
    () {
      final points = [const InkPoint(x: -2, y: 1), const InkPoint(x: 2, y: 1)];
      expect(eraseInkCircle(points, Offset.zero, 1), hasLength(1));
    },
  );
  test('cached ink bounds refresh when active strokes append a sample', () {
    final stroke = InkStroke(width: 0.1, points: [const InkPoint(x: 1, y: 2)]);
    expect(inkBounds(stroke).right, closeTo(1.05, 1e-10));
    stroke.points.add(const InkPoint(x: 100000, y: -200000));
    expect(inkBounds(stroke).right, closeTo(100000.05, 1e-8));
    expect(inkBounds(stroke).top, closeTo(-200000.05, 1e-8));
  });
}
