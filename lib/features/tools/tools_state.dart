/// Shared mutable state for the geometry / math tools overlays.
///
/// The board screen does not own this state, so the tools feature keeps
/// one shared instance ([ToolsState.instance]) that the overlay widgets,
/// the tool panels and the pen-snapping helper all read. It is a plain
/// [ChangeNotifier]; the coordinator only has to place [ToolsOverlay]
/// (see shape_tools.dart) into the canvas stack.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'tools_logic.dart';

/// All shape kinds the shape tool can draw.
const List<String> kShapeKinds = [
  'line',
  'arrow',
  'doubleArrow',
  'rect',
  'square',
  'circle',
  'ellipse',
  'triangle',
  'polygon',
  'curve',
  'arc',
];

/// Human-readable (English) label per shape kind; panels localize via
/// AppStrings where a key exists.
const Map<String, String> kShapeKindLabels = {
  'line': 'Line',
  'arrow': 'Arrow',
  'doubleArrow': 'Double arrow',
  'rect': 'Rectangle',
  'square': 'Square',
  'circle': 'Circle',
  'ellipse': 'Ellipse',
  'triangle': 'Triangle',
  'polygon': 'Polygon',
  'curve': 'Curve',
  'arc': 'Arc',
};

class ToolsState extends ChangeNotifier {
  ToolsState._();

  /// Shared instance used by every tools widget.
  static final ToolsState instance = ToolsState._();

  // --- Shape tool settings -------------------------------------------------

  String shapeKind = 'rect';
  int shapeFillColor = 0x00000000;
  int shapeStrokeColor = 0xFF000000;
  double shapeStrokeWidth = 2;
  int polygonSides = 5;
  bool shapeFilled = false;

  void setShapeKind(String kind) {
    shapeKind = kind;
    notifyListeners();
  }

  void setShapeStyle({
    int? fillColor,
    int? strokeColor,
    double? strokeWidth,
    int? sides,
    bool? filled,
  }) {
    if (fillColor != null) shapeFillColor = fillColor;
    if (strokeColor != null) shapeStrokeColor = strokeColor;
    if (strokeWidth != null) shapeStrokeWidth = strokeWidth;
    if (sides != null) polygonSides = sides.clamp(3, 8);
    if (filled != null) shapeFilled = filled;
    notifyListeners();
  }

  // --- Live drag preview ---------------------------------------------------

  Offset? dragStart;
  Offset? dragCurrent;

  void setDragPreview(Offset? start, Offset? current) {
    dragStart = start;
    dragCurrent = current;
    notifyListeners();
  }

  // --- Digital ruler -------------------------------------------------------

  bool rulerVisible = false;
  bool rulerSnapEnabled = true;
  Offset rulerCenter = const Offset(1200, 800);
  double rulerAngle = 0;
  double rulerLength = 800;

  /// Half-width of the ruler strip (board units).
  static const double rulerHalfWidth = 26;

  void setRuler({Offset? center, double? angle, bool? visible}) {
    if (center != null) rulerCenter = center;
    if (angle != null) rulerAngle = angle;
    if (visible != null) rulerVisible = visible;
    notifyListeners();
  }

  void toggleRuler() {
    rulerVisible = !rulerVisible;
    notifyListeners();
  }

  void setRulerSnap(bool enabled) {
    rulerSnapEnabled = enabled;
    notifyListeners();
  }

  /// The line of the ruler's top edge — the edge strokes snap to.
  ({Offset a, Offset b}) get rulerTopEdge => rulerEdgeLine(
        center: rulerCenter,
        angleRadians: rulerAngle,
        length: rulerLength,
        edgeOffset: -rulerHalfWidth,
      );

  /// Snaps [point] onto the ruler's top edge when the ruler is visible,
  /// snapping is on and the point is near the edge. Otherwise returns
  /// [point] unchanged.
  ///
  /// The pen pipeline should call this for every new stroke point.
  Offset snapPenPoint(Offset point) {
    if (!rulerVisible || !rulerSnapEnabled) return point;
    final edge = rulerTopEdge;
    return snapPointToLine(point, edge.a, edge.b);
  }

  // --- Protractor ----------------------------------------------------------

  bool protractorVisible = false;
  Offset protractorCenter = const Offset(1200, 800);

  /// Angle of the protractor arm in degrees (0–360, screen-clockwise).
  double protractorArmAngle = 45;

  void setProtractor({Offset? center, double? armAngle, bool? visible}) {
    if (center != null) protractorCenter = center;
    if (armAngle != null) protractorArmAngle = armAngle;
    if (visible != null) protractorVisible = visible;
    notifyListeners();
  }

  void toggleProtractor() {
    protractorVisible = !protractorVisible;
    notifyListeners();
  }

  // --- Compass -------------------------------------------------------------

  bool compassVisible = false;
  Offset compassCenter = const Offset(1200, 700);
  double compassRadius = 160;

  void setCompass({Offset? center, double? radius, bool? visible}) {
    if (center != null) compassCenter = center;
    if (radius != null) compassRadius = radius.clamp(20, 700);
    if (visible != null) compassVisible = visible;
    notifyListeners();
  }

  void toggleCompass() {
    compassVisible = !compassVisible;
    notifyListeners();
  }

  /// Radius in centimetres at the ruler scale (40 board units = 1 cm).
  double get compassRadiusCm => compassRadius / kRulerUnitsPerCm;

  /// Hides every measuring overlay.
  void hideAllMeasureTools() {
    rulerVisible = false;
    protractorVisible = false;
    compassVisible = false;
    notifyListeners();
  }
}

/// Small helper: rotation handle angle for a point around [center].
double rotationHandleAngle(Offset center, Offset point) =>
    math.atan2(point.dy - center.dy, point.dx - center.dx);
