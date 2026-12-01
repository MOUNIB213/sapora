/// Pure geometry helpers for the drawing engine.
///
/// No Flutter widgets here — only `dart:ui` values and `dart:math` — so
/// this file is unit-testable without pumping widgets.
///
/// Covers: stroke hit-testing, eraser splitting, smart-shape detection,
/// stroke bounds and point transforms (scale / rotate).
library;

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

/// Shortest distance from point [p] to the segment [a]–[b].
double pointSegmentDistance(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
  if (lenSq == 0) return (p - a).distance;
  var t = ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / lenSq;
  t = t.clamp(0.0, 1.0);
  final closest = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
  return (p - closest).distance;
}

/// True when [point] lies within [tolerance] of any segment of the
/// polyline [points] (or of the single point, for a dot stroke).
bool strokeHitTest(List<Offset> points, Offset point, double tolerance) {
  if (points.isEmpty) return false;
  if (points.length == 1) {
    return (points.first - point).distance <= tolerance;
  }
  for (var i = 0; i < points.length - 1; i++) {
    if (pointSegmentDistance(point, points[i], points[i + 1]) <=
        tolerance) {
      return true;
    }
  }
  return false;
}

/// Axis-aligned bounding box of [points], or null when empty.
Rect? strokeBounds(List<Offset> points) {
  if (points.isEmpty) return null;
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;
  for (final p in points) {
    minX = math.min(minX, p.dx);
    minY = math.min(minY, p.dy);
    maxX = math.max(maxX, p.dx);
    maxY = math.max(maxY, p.dy);
  }
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

/// Total polyline length of [points].
double strokeLength(List<Offset> points) {
  var length = 0.0;
  for (var i = 0; i < points.length - 1; i++) {
    length += (points[i + 1] - points[i]).distance;
  }
  return length;
}

/// Eraser splitting: removes every point within [radius] of [center] and
/// returns the remaining runs of points as separate segments. Runs of a
/// single point are kept (they render as dots). An empty list means the
/// whole stroke was erased.
List<List<Offset>> eraseStrokeSegments(
  List<Offset> points,
  Offset center,
  double radius,
) {
  final segments = <List<Offset>>[];
  var current = <Offset>[];
  for (final p in points) {
    if ((p - center).distance <= radius) {
      if (current.isNotEmpty) {
        segments.add(current);
        current = <Offset>[];
      }
    } else {
      current.add(p);
    }
  }
  if (current.isNotEmpty) segments.add(current);
  return segments;
}

/// Scales every point of a stroke around [origin]: `p' = origin +
/// (p - origin) * (sx, sy)`. Used by the resize handles.
List<Offset> scaleStrokePoints(
  List<Offset> points,
  Offset origin,
  double sx,
  double sy,
) =>
    points
        .map(
          (p) => Offset(
            origin.dx + (p.dx - origin.dx) * sx,
            origin.dy + (p.dy - origin.dy) * sy,
          ),
        )
        .toList();

/// Rotates every point of a stroke around [center] by [angle] radians.
List<Offset> rotateStrokePoints(
  List<Offset> points,
  Offset center,
  double angle,
) {
  final cosA = math.cos(angle);
  final sinA = math.sin(angle);
  return points.map((p) {
    final d = p - center;
    return Offset(
      center.dx + d.dx * cosA - d.dy * sinA,
      center.dy + d.dx * sinA + d.dy * cosA,
    );
  }).toList();
}

// ---------------------------------------------------------------------------
// Smart-shape detection
// ---------------------------------------------------------------------------

enum DetectedShape { none, line, circle, rectangle, triangle }

class ShapeDetection {
  const ShapeDetection(this.shape, this.bounds);

  final DetectedShape shape;

  /// Bounding box of the raw stroke (the shape's frame).
  final Rect bounds;

  bool get isShape => shape != DetectedShape.none;
}

/// Detects whether a freehand stroke is approximately a line, circle,
/// rectangle or triangle. Returns [DetectedShape.none] for scribbles.
///
/// Heuristics (all relative to the stroke's bounding-box diagonal, so
/// they are scale-independent):
/// - line: open stroke, small max deviation from the start→end line.
/// - circle: closed stroke, radii from the centroid nearly constant and
///   a roughly square bounding box.
/// - rectangle: closed stroke, most points lie close to the bounding-box
///   edges and all four corners are covered.
/// - triangle: closed stroke, Ramer–Douglas–Peucker simplification
///   yields exactly three vertices.
ShapeDetection detectShape(List<Offset> points) {
  const none = DetectedShape.none;
  if (points.length < 4) {
    return ShapeDetection(none, strokeBounds(points) ?? Rect.zero);
  }
  final bounds = strokeBounds(points)!;
  final diagonal = math.max(
    (bounds.bottomRight - bounds.topLeft).distance,
    1.0,
  );
  final start = points.first;
  final end = points.last;
  final closure = (end - start).distance / diagonal;
  final closed = closure < 0.18;

  // --- Line: open stroke, nearly straight. ---
  if (!closed) {
    final length = (end - start).distance;
    if (length > 24) {
      var maxDeviation = 0.0;
      for (final p in points) {
        maxDeviation =
            math.max(maxDeviation, pointSegmentDistance(p, start, end));
      }
      if (maxDeviation / length < 0.08) {
        return ShapeDetection(DetectedShape.line, bounds);
      }
    }
    return ShapeDetection(none, bounds);
  }

  // --- Circle: radii from centroid nearly constant, square-ish box. ---
  final centroid = points.fold<Offset>(
        Offset.zero,
        (sum, p) => sum + p,
      ) /
      points.length.toDouble();
  final radii =
      points.map((p) => (p - centroid).distance).toList(growable: false);
  final meanRadius =
      radii.fold<double>(0, (sum, r) => sum + r) / radii.length;
  if (meanRadius > 12) {
    final variance = radii.fold<double>(
          0,
          (sum, r) => sum + (r - meanRadius) * (r - meanRadius),
        ) /
        radii.length;
    final stdDev = math.sqrt(variance);
    final aspect = bounds.width / math.max(bounds.height, 1.0);
    if (stdDev / meanRadius < 0.16 && aspect > 0.65 && aspect < 1.55) {
      return ShapeDetection(DetectedShape.circle, bounds);
    }
  }

  // --- Rectangle: points hug the bounding-box edges, corners covered. ---
  if (_isRectangle(points, bounds, diagonal)) {
    return ShapeDetection(DetectedShape.rectangle, bounds);
  }

  // --- Triangle: RDP simplification yields 3 vertices. ---
  final simplified = _ramerDouglasPeucker(points, diagonal * 0.06);
  // Drop the closing duplicate (last ≈ first for a closed stroke).
  final vertices = simplified.length > 1 &&
          (simplified.last - simplified.first).distance < diagonal * 0.1
      ? simplified.sublist(0, simplified.length - 1)
      : simplified;
  if (vertices.length == 3) {
    return ShapeDetection(DetectedShape.triangle, bounds);
  }

  return ShapeDetection(none, bounds);
}

bool _isRectangle(List<Offset> points, Rect bounds, double diagonal) {
  if (bounds.width < 24 || bounds.height < 24) return false;
  final tolerance = diagonal * 0.07;
  var nearEdge = 0;
  var nearTopLeft = false;
  var nearTopRight = false;
  var nearBottomLeft = false;
  var nearBottomRight = false;
  for (final p in points) {
    final dEdge = math.min(
      math.min((p.dx - bounds.left).abs(), (bounds.right - p.dx).abs()),
      math.min((p.dy - bounds.top).abs(), (bounds.bottom - p.dy).abs()),
    );
    if (dEdge <= tolerance) nearEdge++;
    final cornerTol = diagonal * 0.14;
    if ((p - bounds.topLeft).distance <= cornerTol) nearTopLeft = true;
    if ((p - bounds.topRight).distance <= cornerTol) nearTopRight = true;
    if ((p - bounds.bottomLeft).distance <= cornerTol) nearBottomLeft = true;
    if ((p - bounds.bottomRight).distance <= cornerTol) {
      nearBottomRight = true;
    }
  }
  final edgeRatio = nearEdge / points.length;
  return edgeRatio > 0.8 &&
      nearTopLeft &&
      nearTopRight &&
      nearBottomLeft &&
      nearBottomRight;
}

/// Ramer–Douglas–Peucker polyline simplification.
List<Offset> _ramerDouglasPeucker(List<Offset> points, double epsilon) {
  if (points.length < 3) return List<Offset>.from(points);
  var maxDistance = 0.0;
  var index = 0;
  for (var i = 1; i < points.length - 1; i++) {
    final d = pointSegmentDistance(points[i], points.first, points.last);
    if (d > maxDistance) {
      maxDistance = d;
      index = i;
    }
  }
  if (maxDistance > epsilon) {
    final left = _ramerDouglasPeucker(points.sublist(0, index + 1), epsilon);
    final right =
        _ramerDouglasPeucker(points.sublist(index), epsilon);
    return [...left.sublist(0, left.length - 1), ...right];
  }
  return [points.first, points.last];
}
