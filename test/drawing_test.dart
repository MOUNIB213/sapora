/// Unit tests for the drawing engine: geometry helpers, pen behaviors
/// and smart-shape detection.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/features/drawing/geometry.dart';
import 'package:smartboard_ai/features/drawing/pen_engine.dart';

List<Offset> _linePoints(Offset from, Offset to, [int steps = 20]) =>
    List<Offset>.generate(
      steps + 1,
      (i) => Offset.lerp(from, to, i / steps)!,
    );

List<Offset> _circlePoints(Offset center, double radius, [int steps = 48]) =>
    List<Offset>.generate(
      steps + 1,
      (i) {
        final angle = 2 * math.pi * i / steps;
        return Offset(
          center.dx + radius * math.cos(angle),
          center.dy + radius * math.sin(angle),
        );
      },
    );

List<Offset> _rectPoints(Rect rect, [int perSide = 12]) {
  final corners = [
    rect.topLeft,
    rect.topRight,
    rect.bottomRight,
    rect.bottomLeft,
    rect.topLeft,
  ];
  final points = <Offset>[];
  for (var i = 0; i < corners.length - 1; i++) {
    points.addAll(_linePoints(corners[i], corners[i + 1], perSide));
  }
  return points;
}

List<Offset> _trianglePoints(Offset a, Offset b, Offset c) => [
      ..._linePoints(a, b),
      ..._linePoints(b, c),
      ..._linePoints(c, a),
    ];

void main() {
  group('pointSegmentDistance', () {
    test('perpendicular distance to a segment', () {
      expect(
        pointSegmentDistance(
          const Offset(5, 3),
          const Offset(0, 0),
          const Offset(10, 0),
        ),
        closeTo(3, 1e-9),
      );
    });

    test('clamps to the segment ends', () {
      expect(
        pointSegmentDistance(
          const Offset(15, 0),
          const Offset(0, 0),
          const Offset(10, 0),
        ),
        closeTo(5, 1e-9),
      );
    });
  });

  group('strokeHitTest', () {
    final stroke = _linePoints(const Offset(0, 0), const Offset(100, 0));

    test('hits near the line', () {
      expect(strokeHitTest(stroke, const Offset(50, 5), 12), isTrue);
      expect(strokeHitTest(stroke, const Offset(50, 11), 12), isTrue);
    });

    test('misses far from the line', () {
      expect(strokeHitTest(stroke, const Offset(50, 13), 12), isFalse);
      expect(strokeHitTest(stroke, const Offset(200, 0), 12), isFalse);
    });

    test('single-point stroke hits within tolerance', () {
      expect(
        strokeHitTest([const Offset(10, 10)], const Offset(15, 10), 12),
        isTrue,
      );
      expect(
        strokeHitTest([const Offset(10, 10)], const Offset(30, 10), 12),
        isFalse,
      );
    });

    test('empty stroke never hits', () {
      expect(strokeHitTest([], const Offset(0, 0), 12), isFalse);
    });
  });

  group('strokeBounds', () {
    test('computes the bounding box', () {
      final bounds = strokeBounds([
        const Offset(10, 20),
        const Offset(30, 5),
        const Offset(25, 40),
      ]);
      expect(bounds, const Rect.fromLTRB(10, 5, 30, 40));
    });

    test('returns null for an empty stroke', () {
      expect(strokeBounds([]), isNull);
    });
  });

  group('eraseStrokeSegments', () {
    final stroke = _linePoints(const Offset(0, 0), const Offset(100, 0), 10);

    test('erasing the middle splits the stroke in two', () {
      final segments =
          eraseStrokeSegments(stroke, const Offset(50, 0), 12);
      expect(segments.length, 2);
      expect(segments.first.last.dx, lessThan(40));
      expect(segments.last.first.dx, greaterThan(60));
    });

    test('erasing an end leaves one segment', () {
      final segments = eraseStrokeSegments(stroke, const Offset(0, 0), 12);
      expect(segments.length, 1);
      expect(segments.first.first.dx, greaterThan(10));
    });

    test('erasing everything returns no segments', () {
      final segments =
          eraseStrokeSegments(stroke, const Offset(50, 0), 200);
      expect(segments, isEmpty);
    });

    test('erasing far away leaves the stroke untouched', () {
      final segments =
          eraseStrokeSegments(stroke, const Offset(500, 500), 12);
      expect(segments.length, 1);
      expect(segments.first.length, stroke.length);
    });
  });

  group('scaleStrokePoints / rotateStrokePoints', () {
    test('scales around an origin', () {
      final scaled = scaleStrokePoints(
        [const Offset(10, 10), const Offset(20, 30)],
        const Offset(10, 10),
        2,
        0.5,
      );
      expect(scaled[0], const Offset(10, 10));
      expect(scaled[1], const Offset(30, 20));
    });

    test('rotates 90 degrees around the center', () {
      final rotated = rotateStrokePoints(
        [const Offset(20, 10)],
        const Offset(10, 10),
        math.pi / 2,
      );
      expect(rotated.first.dx, closeTo(10, 1e-9));
      expect(rotated.first.dy, closeTo(20, 1e-9));
    });
  });

  group('detectShape', () {
    test('detects a line', () {
      final detection =
          detectShape(_linePoints(const Offset(0, 0), const Offset(200, 10)));
      expect(detection.shape, DetectedShape.line);
    });

    test('detects a circle', () {
      final detection =
          detectShape(_circlePoints(const Offset(100, 100), 60));
      expect(detection.shape, DetectedShape.circle);
    });

    test('detects a rectangle', () {
      final detection =
          detectShape(_rectPoints(const Rect.fromLTWH(10, 10, 200, 120)));
      expect(detection.shape, DetectedShape.rectangle);
    });

    test('detects a triangle', () {
      final detection = detectShape(
        _trianglePoints(
          const Offset(100, 10),
          const Offset(190, 150),
          const Offset(10, 150),
        ),
      );
      expect(detection.shape, DetectedShape.triangle);
    });

    test('scribble is not a shape', () {
      final scribble = <Offset>[
        const Offset(0, 0),
        const Offset(40, 90),
        const Offset(20, 30),
        const Offset(90, 10),
        const Offset(60, 80),
        const Offset(10, 50),
        const Offset(80, 60),
      ];
      expect(detectShape(scribble).shape, DetectedShape.none);
    });

    test('short stroke is not a shape', () {
      expect(
        detectShape([const Offset(0, 0), const Offset(5, 5)]).shape,
        DetectedShape.none,
      );
    });
  });

  group('pen behaviors (finalizeStroke)', () {
    final points = _linePoints(const Offset(0, 0), const Offset(100, 0));

    test('pencil is thinner, slightly transparent and jittered', () {
      final stroke = finalizeStroke(
        pen: PenType.pencil,
        rawPoints: points,
        color: const Color(0xFF000000),
        width: 10,
        opacity: 1,
        random: math.Random(42),
      );
      expect(stroke.strokeWidth, closeTo(7, 1e-9));
      expect(stroke.opacity, closeTo(0.8, 1e-9));
      // Jitter moves points off the exact line.
      expect(
        stroke.points.any((p) => p.dy.abs() > 0.01),
        isTrue,
      );
      for (final p in stroke.points) {
        expect(p.dy.abs(), lessThanOrEqualTo(1.5));
      }
    });

    test('highlighter is fixed 0.35 opacity and triple width', () {
      final stroke = finalizeStroke(
        pen: PenType.highlighter,
        rawPoints: points,
        color: const Color(0xFFFFFF00),
        width: 4,
        opacity: 1,
      );
      expect(stroke.opacity, 0.35);
      expect(stroke.strokeWidth, 12);
    });

    test('calligraphy gets per-point pressures that vary with angle', () {
      final diagonal = _linePoints(const Offset(0, 0), const Offset(100, 100));
      final stroke = finalizeStroke(
        pen: PenType.calligraphy,
        rawPoints: diagonal,
        color: const Color(0xFF000000),
        width: 6,
        opacity: 1,
      );
      expect(stroke.pressures, isNotNull);
      expect(stroke.pressures!.length, diagonal.length);
      expect(
        stroke.pressures!.every((p) => p >= 0.35 && p <= 1.0),
        isTrue,
      );
    });

    test('neon keeps full opacity and normal width', () {
      final stroke = finalizeStroke(
        pen: PenType.neon,
        rawPoints: points,
        color: const Color(0xFF00E5FF),
        width: 4,
        opacity: 0.9,
      );
      expect(stroke.opacity, 0.9);
      expect(stroke.strokeWidth, 4);
      expect(stroke.pen, PenType.neon);
    });

    test('stroke bounds come from the points', () {
      final stroke = finalizeStroke(
        pen: PenType.pen,
        rawPoints: points,
        color: const Color(0xFF000000),
        width: 3,
        opacity: 1,
      );
      expect(stroke.x, 0);
      expect(stroke.y, 0);
      expect(stroke.width, 100);
      expect(stroke.height, 0);
    });
  });

  group('smart pen (finalizeSmartStroke)', () {
    test('circle stroke becomes a circle ShapeElement', () {
      final element = finalizeSmartStroke(
        rawPoints: _circlePoints(const Offset(100, 100), 60),
        color: const Color(0xFF000000),
        width: 3,
        opacity: 1,
      );
      expect(element, isA<ShapeElement>());
      expect((element as ShapeElement).shapeKind, 'circle');
    });

    test('line stroke becomes a line ShapeElement', () {
      final element = finalizeSmartStroke(
        rawPoints: _linePoints(const Offset(0, 0), const Offset(200, 5)),
        color: const Color(0xFF000000),
        width: 3,
        opacity: 1,
      );
      expect(element, isA<ShapeElement>());
      expect((element as ShapeElement).shapeKind, 'line');
    });

    test('scribble stays a smart stroke', () {
      final element = finalizeSmartStroke(
        rawPoints: [
          const Offset(0, 0),
          const Offset(40, 90),
          const Offset(20, 30),
          const Offset(90, 10),
          const Offset(60, 80),
        ],
        color: const Color(0xFF000000),
        width: 3,
        opacity: 1,
      );
      expect(element, isA<StrokeElement>());
      expect((element as StrokeElement).pen, PenType.smart);
    });
  });

  group('penTypeFromToolId', () {
    test('maps pen tool ids', () {
      expect(penTypeFromToolId('pen'), PenType.pen);
      expect(penTypeFromToolId('smart'), PenType.smart);
      expect(penTypeFromToolId('highlighter'), PenType.highlighter);
    });

    test('returns null for non-pen tools', () {
      expect(penTypeFromToolId('select'), isNull);
      expect(penTypeFromToolId('eraser'), isNull);
      expect(penTypeFromToolId('hand'), isNull);
    });
  });
}
