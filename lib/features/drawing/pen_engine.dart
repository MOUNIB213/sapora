/// Pen behaviors: turns raw pointer points into a finished [StrokeElement]
/// (or a [ShapeElement] for the smart pen), applying each pen type's
/// visual rules.
///
/// - pencil: thinner (×0.7), slightly transparent (×0.8) and a small
///   deterministic jitter so the line looks hand-drawn.
/// - calligraphy: per-point "pressure" derived from the stroke angle
///   (broad nib held at 45°: strokes perpendicular to the nib are wide).
/// - highlighter: fixed opacity 0.35 and triple width.
/// - neon: full opacity, normal width; the glow is painted by the canvas
///   (wide low-opacity pass under the core pass).
/// - ink: smooth pen; pointer pressure is kept when available.
/// - smart: shape detection happens in [finalizeSmartStroke]; a confident
///   match becomes a [ShapeElement], otherwise a normal stroke.
library;

import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Rect;

import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';
import 'geometry.dart';

const _uuid = Uuid();

/// Maps a toolbar tool id to its [PenType], or null for non-pen tools
/// ('select', 'eraser', 'hand', ...).
PenType? penTypeFromToolId(String toolId) {
  for (final pen in PenType.values) {
    if (pen.name == toolId) return pen;
  }
  return null;
}

/// True when [toolId] is one of the seven pen tools.
bool isPenToolId(String toolId) => penTypeFromToolId(toolId) != null;

/// Applies the pencil jitter to a copy of [points]: each point moves by
/// up to ±[amount] on each axis. Uses the given [random] so tests can
/// seed it.
List<Offset> applyPencilJitter(
  List<Offset> points,
  math.Random random, {
  double amount = 1.5,
}) =>
    points
        .map(
          (p) => Offset(
            p.dx + (random.nextDouble() * 2 - 1) * amount,
            p.dy + (random.nextDouble() * 2 - 1) * amount,
          ),
        )
        .toList();

/// Per-point width factor for a calligraphy stroke: 1.0 when the stroke
/// direction is perpendicular to the 45° nib, ~0.35 when parallel.
List<double> calligraphyPressures(List<Offset> points) {
  const nibAngle = math.pi / 4;
  final pressures = <double>[];
  for (var i = 0; i < points.length; i++) {
    final prev = points[i == 0 ? 0 : i - 1];
    final next = points[i == points.length - 1 ? i : i + 1];
    final direction = next - prev;
    if (direction.distance < 0.01) {
      pressures.add(0.7);
      continue;
    }
    final angle = math.atan2(direction.dy, direction.dx);
    final factor = (math.sin(angle - nibAngle)).abs();
    pressures.add(0.35 + 0.65 * factor);
  }
  return pressures;
}

/// Builds the finished [StrokeElement] for a completed freehand stroke.
///
/// [rawPoints] are board coordinates in draw order; [rawPressures] are
/// the pointer pressures (0..1) when available, same length as
/// [rawPoints] (used by ink / calligraphy). The element's x/y/width/
/// height are derived from the point bounds.
StrokeElement finalizeStroke({
  required PenType pen,
  required List<Offset> rawPoints,
  List<double>? rawPressures,
  required Color color,
  required double width,
  required double opacity,
  math.Random? random,
}) {
  var points = List<Offset>.from(rawPoints);
  var pressures = rawPressures;
  var effectiveWidth = width;
  var effectiveOpacity = opacity;

  switch (pen) {
    case PenType.pencil:
      effectiveWidth = width * 0.7;
      effectiveOpacity = opacity * 0.8;
      points = applyPencilJitter(points, random ?? math.Random());
    case PenType.calligraphy:
      pressures = calligraphyPressures(points);
    case PenType.highlighter:
      effectiveOpacity = 0.35;
      effectiveWidth = width * 3;
    case PenType.ink:
      // Keep pointer pressures when present; otherwise a plain stroke.
      if (pressures != null && pressures.length != points.length) {
        pressures = null;
      }
    case PenType.neon:
    case PenType.pen:
    case PenType.smart:
      break;
  }

  final bounds = strokeBounds(points) ?? Rect.zero;
  return StrokeElement(
    id: _uuid.v4(),
    x: bounds.left,
    y: bounds.top,
    width: bounds.width,
    height: bounds.height,
    points: points,
    pressures: pressures,
    pen: pen,
    color: color,
    strokeWidth: effectiveWidth,
    opacity: effectiveOpacity,
  );
}

/// Smart-pen finishing: detects a line/circle/rectangle/triangle and
/// returns a [ShapeElement] when confident, otherwise the plain stroke
/// (as [PenType.smart] so it keeps its identity).
BoardElement finalizeSmartStroke({
  required List<Offset> rawPoints,
  required Color color,
  required double width,
  required double opacity,
}) {
  final detection = detectShape(rawPoints);
  if (!detection.isShape) {
    return finalizeStroke(
      pen: PenType.smart,
      rawPoints: rawPoints,
      color: color,
      width: width,
      opacity: opacity,
    );
  }
  final bounds = detection.bounds;
  final shapeKind = switch (detection.shape) {
    DetectedShape.line => 'line',
    DetectedShape.circle => 'circle',
    DetectedShape.rectangle => 'rect',
    DetectedShape.triangle => 'triangle',
    DetectedShape.none => 'rect', // unreachable (guarded above)
  };
  return ShapeElement(
    id: _uuid.v4(),
    x: bounds.left,
    y: bounds.top,
    width: bounds.width,
    height: bounds.height,
    shapeKind: shapeKind,
    strokeColor: color.toARGB32(),
    strokeWidth: width,
    fillColor: 0x00000000,
    filled: false,
  );
}
