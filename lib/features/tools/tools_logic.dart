/// Pure (widget-free) logic for the geometry / math tools.
///
/// Everything in this file is unit-testable without Flutter bindings:
/// shape geometry from drag points, ruler snapping, protractor angles,
/// expression evaluation, function-graph point generation, table editing
/// and mind-map node editing.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:math_expressions/math_expressions.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';

const _uuid = Uuid();

/// Board units per centimetre on the digital ruler.
const double kRulerUnitsPerCm = 40;

/// Builds a [ShapeElement] from a drag gesture.
///
/// [start] is where the drag began, [end] where it ended. Closed shapes
/// (rect/square/circle/ellipse/triangle/polygon/curve/arc) are normalized
/// to a positive-size bounding box; open shapes (line/arrow/doubleArrow)
/// keep signed width/height so direction is preserved.
ShapeElement shapeFromDrag({
  required String shapeKind,
  required Offset start,
  required Offset end,
  int strokeColor = 0xFF000000,
  int fillColor = 0x00000000,
  double strokeWidth = 2,
  int sides = 5,
  bool filled = false,
  String? id,
}) {
  double x, y, width, height;
  switch (shapeKind) {
    case 'line':
    case 'arrow':
    case 'doubleArrow':
      x = start.dx;
      y = start.dy;
      width = end.dx - start.dx;
      height = end.dy - start.dy;
    case 'square':
      final size = math.max(
        (end.dx - start.dx).abs(),
        (end.dy - start.dy).abs(),
      );
      x = start.dx + (end.dx < start.dx ? -size : 0);
      y = start.dy + (end.dy < start.dy ? -size : 0);
      width = size;
      height = size;
    default:
      final rect = rectFromDrag(start, end);
      x = rect.left;
      y = rect.top;
      width = rect.width;
      height = rect.height;
  }
  return ShapeElement(
    id: id ?? _uuid.v4(),
    x: x,
    y: y,
    width: width,
    height: height,
    shapeKind: shapeKind,
    fillColor: fillColor,
    strokeColor: strokeColor,
    strokeWidth: strokeWidth,
    sides: sides,
    filled: filled,
  );
}

/// Axis-aligned bounding rect of a drag, always with positive size.
Rect rectFromDrag(Offset start, Offset end) => Rect.fromPoints(start, end);

/// Vertices of a regular polygon with [sides] sides inscribed in [rect].
List<Offset> polygonVertices(Rect rect, int sides) {
  final n = sides < 3 ? 3 : sides;
  final center = rect.center;
  final radius = math.min(rect.width, rect.height) / 2;
  return List<Offset>.generate(n, (i) {
    final angle = -math.pi / 2 + (2 * math.pi * i / n);
    return Offset(
      center.dx + radius * math.cos(angle),
      center.dy + radius * math.sin(angle),
    );
  });
}

/// Projects [point] orthogonally onto the (infinite) line through [a]–[b].
Offset projectPointOnLine(Offset point, Offset a, Offset b) {
  final ab = b - a;
  final lenSq = ab.distanceSquared;
  if (lenSq == 0) return a;
  final t = ((point - a).dx * ab.dx + (point - a).dy * ab.dy) / lenSq;
  return a + ab * t;
}

/// Distance from [point] to the line segment [a]–[b].
double distanceToSegment(Offset point, Offset a, Offset b) {
  final ab = b - a;
  final lenSq = ab.distanceSquared;
  if (lenSq == 0) return (point - a).distance;
  var t = ((point - a).dx * ab.dx + (point - a).dy * ab.dy) / lenSq;
  t = t.clamp(0.0, 1.0);
  return (point - (a + ab * t)).distance;
}

/// Snaps [point] onto the line through [a]–[b] when it is within
/// [threshold] of the segment; otherwise returns [point] unchanged.
Offset snapPointToLine(
  Offset point,
  Offset a,
  Offset b, {
  double threshold = 24,
}) {
  if (distanceToSegment(point, a, b) <= threshold) {
    return projectPointOnLine(point, a, b);
  }
  return point;
}

/// Endpoints of a ruler edge line.
///
/// The ruler is a strip of [length] centred on [center], rotated by
/// [angleRadians]. [edgeOffset] shifts the line perpendicular to the ruler
/// (negative = top edge, positive = bottom edge).
({Offset a, Offset b}) rulerEdgeLine({
  required Offset center,
  required double angleRadians,
  required double length,
  double edgeOffset = 0,
}) {
  final dir = Offset(math.cos(angleRadians), math.sin(angleRadians));
  final normal = Offset(-dir.dy, dir.dx);
  final c = center + normal * edgeOffset;
  final half = dir * (length / 2);
  return (a: c - half, b: c + half);
}

/// Angle in degrees (0–360) of the ray from [center] to [point],
/// measured clockwise on screen (y grows downwards).
double angleDegrees(Offset center, Offset point) {
  final degrees = math.atan2(point.dy - center.dy, point.dx - center.dx) *
      180 /
      math.pi;
  return (degrees + 360) % 360;
}

// --- Expressions -----------------------------------------------------------

/// Evaluates a numeric expression with math_expressions.
///
/// [variables] binds names (e.g. {'x': 3}). Returns null when the
/// expression cannot be parsed or evaluated to a finite number.
/// The 'π' symbol is accepted as pi; 'sqrt(' is supported.
double? evaluateExpression(
  String expression, {
  Map<String, double> variables = const {},
}) {
  final cleaned = expression
      .trim()
      .replaceAll('π', '3.141592653589793')
      .replaceAll('×', '*')
      .replaceAll('÷', '/');
  if (cleaned.isEmpty) return null;
  try {
    final parser = GrammarParser();
    final exp = parser.parse(cleaned);
    final context = ContextModel();
    for (final entry in variables.entries) {
      context.bindVariableName(entry.key, Number(entry.value));
    }
    final value = RealEvaluator(context).evaluate(exp);
    final result = value.toDouble();
    return result.isFinite ? result : null;
  } catch (_) {
    return null;
  }
}

/// Generates graph points for `y = f(x)` in math coordinates.
///
/// Returns the points that evaluated to finite numbers. [step] must be > 0.
List<Offset> graphPoints(
  String expression,
  double xMin,
  double xMax,
  double step,
) {
  if (step <= 0 || xMax <= xMin) return const [];
  final points = <Offset>[];
  try {
    final exp = GrammarParser().parse(
      expression
          .trim()
          .replaceAll('π', '3.141592653589793')
          .replaceAll('×', '*')
          .replaceAll('÷', '/'),
    );
    var x = xMin;
    while (x <= xMax + 1e-9) {
      final context = ContextModel()
        ..bindVariableName('x', Number(x));
      try {
        final y = RealEvaluator(context).evaluate(exp).toDouble();
        if (y.isFinite) points.add(Offset(x, y));
      } catch (_) {
        // Skip points where f(x) is undefined (e.g. 1/0, sqrt of negative).
      }
      x += step;
    }
  } catch (_) {
    return const [];
  }
  return points;
}

/// Serializes graph points for storage in a CustomElement's data map.
List<List<double>> graphPointsToJson(List<Offset> points) =>
    points.map((p) => [p.dx, p.dy]).toList();

List<Offset> graphPointsFromJson(List<dynamic>? json) {
  if (json == null) return const [];
  final points = <Offset>[];
  for (final raw in json) {
    if (raw is List && raw.length >= 2) {
      final x = (raw[0] as num?)?.toDouble();
      final y = (raw[1] as num?)?.toDouble();
      if (x != null && y != null) points.add(Offset(x, y));
    }
  }
  return points;
}

// --- Tables ----------------------------------------------------------------

/// Returns a copy of [cells] with an empty row appended.
List<List<String>> addTableRow(List<List<String>> cells) {
  final cols = cells.isEmpty ? 1 : cells.first.length;
  return [
    ...cells.map((row) => List<String>.from(row)),
    List<String>.filled(cols, ''),
  ];
}

/// Returns a copy of [cells] with row [index] removed (keeps >= 1 row).
List<List<String>> removeTableRow(List<List<String>> cells, int index) {
  if (cells.length <= 1 || index < 0 || index >= cells.length) {
    return cells.map((row) => List<String>.from(row)).toList();
  }
  final copy = cells.map((row) => List<String>.from(row)).toList();
  copy.removeAt(index);
  return copy;
}

/// Returns a copy of [cells] with an empty column appended.
List<List<String>> addTableColumn(List<List<String>> cells) =>
    cells.map((row) => [...row, '']).toList();

/// Returns a copy of [cells] with column [index] removed (keeps >= 1 col).
List<List<String>> removeTableColumn(List<List<String>> cells, int index) {
  if (cells.isEmpty) return const [];
  if (cells.first.length <= 1 || index < 0 || index >= cells.first.length) {
    return cells.map((row) => List<String>.from(row)).toList();
  }
  return cells.map((row) {
    final copy = List<String>.from(row)..removeAt(index);
    return copy;
  }).toList();
}

// --- Mind maps -------------------------------------------------------------

/// One mind-map node, stored as a plain map in the element's data.
Map<String, dynamic> mindMapNode({
  required String id,
  required String text,
  required double x,
  required double y,
  String? parentId,
}) => {
      'id': id,
      'text': text,
      'x': x,
      'y': y,
      if (parentId != null) 'parentId': parentId,
    };

/// Adds a child node under [parentId] (or a root node when null).
///
/// The child is placed to the right of its parent, stacked below any
/// existing siblings. Returns the new node list (input is not mutated).
List<Map<String, dynamic>> addMindMapNode(
  List<Map<String, dynamic>> nodes,
  String? parentId,
  String text,
) {
  final copy = nodes
      .map((n) => Map<String, dynamic>.from(n))
      .toList();
  double x = 0, y = 0;
  if (parentId != null) {
    final parent = copy.firstWhere(
      (n) => n['id'] == parentId,
      orElse: () => <String, dynamic>{},
    );
    if (parent.isEmpty) return copy;
    final siblings =
        copy.where((n) => n['parentId'] == parentId).length;
    x = (parent['x'] as num? ?? 0).toDouble() + 260;
    y = (parent['y'] as num? ?? 0).toDouble() + siblings * 110;
  }
  copy.add(mindMapNode(
    id: _uuid.v4(),
    text: text,
    x: x,
    y: y,
    parentId: parentId,
  ));
  return copy;
}

/// Updates the text of node [id]. Returns the new node list.
List<Map<String, dynamic>> updateMindMapNodeText(
  List<Map<String, dynamic>> nodes,
  String id,
  String text,
) =>
    nodes.map((n) {
      if (n['id'] != id) return Map<String, dynamic>.from(n);
      final copy = Map<String, dynamic>.from(n)..['text'] = text;
      return copy;
    }).toList();

/// Moves node [id] to ([x], [y]). Returns the new node list.
List<Map<String, dynamic>> moveMindMapNode(
  List<Map<String, dynamic>> nodes,
  String id,
  double x,
  double y,
) =>
    nodes.map((n) {
      if (n['id'] != id) return Map<String, dynamic>.from(n);
      final copy = Map<String, dynamic>.from(n)
        ..['x'] = x
        ..['y'] = y;
      return copy;
    }).toList();

/// Removes node [id] and all of its descendants. Returns the new list.
List<Map<String, dynamic>> removeMindMapNode(
  List<Map<String, dynamic>> nodes,
  String id,
) {
  final doomed = <String>{id};
  var changed = true;
  while (changed) {
    changed = false;
    for (final n in nodes) {
      final parentId = n['parentId'] as String?;
      if (parentId != null &&
          doomed.contains(parentId) &&
          !doomed.contains(n['id'])) {
        doomed.add(n['id'] as String);
        changed = true;
      }
    }
  }
  return nodes
      .where((n) => !doomed.contains(n['id']))
      .map((n) => Map<String, dynamic>.from(n))
      .toList();
}

/// Parses the raw `nodes` list from a mind-map element's data.
List<Map<String, dynamic>> mindMapNodesFromData(dynamic raw) {
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((m) => Map<String, dynamic>.from(m))
      .toList();
}
