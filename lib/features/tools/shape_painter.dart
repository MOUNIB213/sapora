/// Public CustomPainters for shapes and strokes.
///
/// BoardCanvas has its own private painters; these are the reusable
/// equivalents for the tools overlays (live shape preview, ruler/compass
/// previews) and for the presentation renderer, which cannot reach the
/// private painters.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/models/board_models.dart';
import 'tools_logic.dart';

/// Paints a single [ShapeElement] onto [canvas].
///
/// Unlike the board canvas painter, arrows are drawn from the shape's
/// actual start point (x, y) to its end point (x + width, y + height), so
/// arrowheads always point along the drag direction.
void paintShape(Canvas canvas, ShapeElement shape) {
  final rect = Rect.fromLTWH(shape.x, shape.y, shape.width, shape.height);
  final strokePaint = Paint()
    ..color = Color(shape.strokeColor)
    ..strokeWidth = shape.strokeWidth
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final fillPaint = Paint()
    ..color = Color(shape.fillColor)
    ..style = PaintingStyle.fill;

  void drawBoth(Path path) {
    if (shape.filled) canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, strokePaint);
  }

  switch (shape.shapeKind) {
    case 'line':
      canvas.drawLine(
        Offset(shape.x, shape.y),
        Offset(shape.x + shape.width, shape.y + shape.height),
        strokePaint,
      );
    case 'arrow':
      _drawArrow(
        canvas,
        Offset(shape.x, shape.y),
        Offset(shape.x + shape.width, shape.y + shape.height),
        strokePaint,
        doubleHeaded: false,
      );
    case 'doubleArrow':
      _drawArrow(
        canvas,
        Offset(shape.x, shape.y),
        Offset(shape.x + shape.width, shape.y + shape.height),
        strokePaint,
        doubleHeaded: true,
      );
    case 'rect':
    case 'square':
      drawBoth(Path()..addRect(rect));
    case 'circle':
    case 'ellipse':
      drawBoth(Path()..addOval(rect));
    case 'triangle':
      drawBoth(
        Path()
          ..moveTo(rect.center.dx, rect.top)
          ..lineTo(rect.right, rect.bottom)
          ..lineTo(rect.left, rect.bottom)
          ..close(),
      );
    case 'polygon':
      final vertices = polygonVertices(rect, shape.sides);
      final path = Path()..moveTo(vertices.first.dx, vertices.first.dy);
      for (var i = 1; i < vertices.length; i++) {
        path.lineTo(vertices[i].dx, vertices[i].dy);
      }
      path.close();
      drawBoth(path);
    case 'arc':
      drawBoth(Path()..addArc(rect, 0, math.pi));
    case 'curve':
      final path = Path()
        ..moveTo(rect.left, rect.bottom)
        ..quadraticBezierTo(
          rect.center.dx,
          rect.top - rect.height,
          rect.right,
          rect.bottom,
        );
      canvas.drawPath(path, strokePaint);
    default:
      drawBoth(Path()..addRect(rect));
  }
}

void _drawArrow(
  Canvas canvas,
  Offset start,
  Offset end,
  Paint paint, {
  required bool doubleHeaded,
}) {
  canvas.drawLine(start, end, paint);
  _arrowHead(canvas, end, end - start, paint);
  if (doubleHeaded) _arrowHead(canvas, start, start - end, paint);
}

void _arrowHead(Canvas canvas, Offset tip, Offset direction, Paint paint) {
  if (direction.distance == 0) return;
  const headLength = 16.0;
  const headWidth = 9.0;
  final dir = direction / direction.distance;
  final normal = Offset(-dir.dy, dir.dx);
  final base = tip - dir * headLength;
  final path = Path()
    ..moveTo(tip.dx, tip.dy)
    ..lineTo(base.dx + normal.dx * headWidth, base.dy + normal.dy * headWidth)
    ..lineTo(base.dx - normal.dx * headWidth, base.dy - normal.dy * headWidth)
    ..close();
  canvas.drawPath(
    path,
    Paint()
      ..color = paint.color
      ..style = PaintingStyle.fill,
  );
}

/// Paints a single [StrokeElement] onto [canvas].
void paintStroke(Canvas canvas, StrokeElement stroke) {
  if (stroke.points.isEmpty) return;
  final paint = Paint()
    ..color = stroke.color.withValues(alpha: stroke.opacity)
    ..strokeWidth = stroke.strokeWidth
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;
  if (stroke.points.length == 1) {
    canvas.drawPoints(ui.PointMode.points, stroke.points, paint);
    return;
  }
  final path = Path()..moveTo(stroke.points.first.dx, stroke.points.first.dy);
  for (var i = 1; i < stroke.points.length; i++) {
    path.lineTo(stroke.points[i].dx, stroke.points[i].dy);
  }
  canvas.drawPath(path, paint);
}

/// Paints a list of [ShapeElement]s (used for live previews).
class ShapePreviewPainter extends CustomPainter {
  ShapePreviewPainter(this.shape);

  final ShapeElement? shape;

  @override
  void paint(Canvas canvas, Size size) {
    final s = shape;
    if (s != null) paintShape(canvas, s);
  }

  @override
  bool shouldRepaint(covariant ShapePreviewPainter old) =>
      old.shape != shape;
}

/// Paints strokes + shapes together (presentation page renderer).
class ElementsPainter extends CustomPainter {
  ElementsPainter({required this.strokes, required this.shapes});

  final List<StrokeElement> strokes;
  final List<ShapeElement> shapes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      paintStroke(canvas, stroke);
    }
    for (final shape in shapes) {
      paintShape(canvas, shape);
    }
  }

  @override
  bool shouldRepaint(covariant ElementsPainter old) =>
      !identical(old.strokes, strokes) || !identical(old.shapes, shapes);
}
