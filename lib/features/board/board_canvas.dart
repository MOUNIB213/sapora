/// BoardCanvas: renders the current page (background + elements) with
/// pan/zoom, freehand drawing, erasing, selection (tap / marquee / move /
/// resize / rotate) and zoom controls.
///
/// Elements are positioned in board coordinates inside a fixed-size board
/// surface (2400 x 1600). Strokes and shapes are painted; text, images and
/// custom elements are positioned widgets. The [InteractiveViewer] has an
/// infinite boundary margin, so the surface can be panned freely.
///
/// Pointer input is handled with a raw [Listener] (not gesture
/// recognizers) so drawing, erasing, marquee and move-drags never fight
/// the [InteractiveViewer]'s own gestures:
/// - pen tools: one-finger drawing; pinch zoom stays available, panning
///   is via the hand tool or the zoom controls.
/// - hand tool: one-finger pan + pinch zoom (InteractiveViewer).
/// - select tool: tap to select (shift-tap toggles), drag an element to
///   move it, drag empty space for a marquee selection; pinch zoom works.
///   Resize/rotate handles appear for a single unlocked selection.
/// - eraser: drag to partially erase strokes; object-eraser mode deletes
///   a whole element on tap.
///
/// Deliberate simplifications: resize/rotate handles work on the
/// element's unrotated frame (for rotated elements they track the
/// rotation-aware bounding box); groups can be moved but not resized or
/// rotated as a whole; two-finger pan is disabled while a pen tool is
/// active (pinch zoom still works).
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/board_models.dart';
import '../../core/services/media_service.dart';
import '../../core/theme/app_theme.dart';
import '../drawing/geometry.dart';
import '../drawing/pen_engine.dart';
import '../import/import_render.dart';
import '../media/media_widgets.dart';
import '../tools/custom_widgets.dart';
import '../tools/shape_tools.dart';
import '../tools/tools_state.dart';
import 'board_controller.dart';

/// Logical size of one board page surface, in board coordinates.
const Size kBoardSize = Size(2400, 1600);

/// Stroke hit-test tolerance in screen pixels (divided by zoom).
const double kStrokeHitTolerance = 12;

class BoardCanvas extends StatefulWidget {
  const BoardCanvas({
    super.key,
    required this.controller,
    this.boardDir,
    this.onElementTap,
  });

  final BoardController controller;

  /// Absolute path of the board directory (`boards/<id>`), used to resolve
  /// ImageElement.imagePath. Null = images render as placeholders.
  final String? boardDir;

  final void Function(BoardElement element)? onElementTap;

  @override
  State<BoardCanvas> createState() => _BoardCanvasState();
}

class _BoardCanvasState extends State<BoardCanvas> {
  late final TransformationController _transformationController;
  final _viewerKey = GlobalKey();
  Size? _viewportSize;

  // --- Live drawing state ---
  List<Offset> _livePoints = [];
  List<double> _livePressures = [];
  int? _activePointerId;

  bool _drawing = false;
  bool _erasing = false;

  // --- Selection drag / marquee state ---
  Offset _downBoard = Offset.zero;
  Offset _lastBoard = Offset.zero;
  double _downDistance = 0;
  BoardElement? _downHit;
  bool _draggingSelection = false;
  bool _dragSessionStarted = false;
  bool _marqueeActive = false;
  Rect? _marqueeRect;

  // --- Resize / rotate handle drag state ---
  BoardElement? _handleElement;
  Rect? _resizeStartRect;
  List<Offset>? _resizeStartPoints;
  Offset? _resizeFixedCorner;
  Offset? _resizePointerBoard;
  Offset? _rotateCenter;
  double _rotateStartPointerAngle = 0;
  double _rotateStartRotation = 0;
  List<Offset>? _rotateStartPoints;
  Offset? _rotatePointerBoard;

  @override
  void initState() {
    super.initState();
    _transformationController = TransformationController(
      Matrix4.identity()
        ..scale(widget.controller.scale)
        ..translate(widget.controller.panOffset.dx, widget.controller.panOffset.dy),
    );
    _transformationController.addListener(_onTransformChanged);
  }

  void _onTransformChanged() {
    final matrix = _transformationController.value;
    widget.controller.setViewport(
      scale: matrix.getMaxScaleOnAxis(),
      panOffset: Offset(matrix.getTranslation().x, matrix.getTranslation().y),
    );
  }

  @override
  void dispose() {
    _transformationController.removeListener(_onTransformChanged);
    _transformationController.dispose();
    super.dispose();
  }

  // --- Zoom controls -------------------------------------------------------

  double get _scale => _transformationController.value.getMaxScaleOnAxis();

  void _zoomBy(double factor) {
    final size = _viewportSize;
    if (size == null) return;
    final center = Offset(size.width / 2, size.height / 2);
    final scenePoint = _transformationController.toScene(center);
    final newScale = (_scale * factor).clamp(0.2, 5.0);
    _transformationController.value = Matrix4.identity()
      ..translate(center.dx, center.dy)
      ..scale(newScale)
      ..translate(-scenePoint.dx, -scenePoint.dy);
  }

  void _resetZoom() {
    _transformationController.value = Matrix4.identity();
  }

  void _fitToScreen() {
    final size = _viewportSize;
    if (size == null) return;
    final scale = math
        .min(
          size.width / kBoardSize.width,
          size.height / kBoardSize.height,
        )
        .clamp(0.2, 5.0);
    final tx = (size.width - kBoardSize.width * scale) / 2;
    final ty = (size.height - kBoardSize.height * scale) / 2;
    _transformationController.value = Matrix4.identity()
      ..translate(tx, ty)
      ..scale(scale);
  }

  // --- Pointer handling ----------------------------------------------------

  void _onPointerDown(PointerDownEvent event) {
    // Ignore additional fingers; the first pointer owns the gesture.
    if (_activePointerId != null) return;
    _activePointerId = event.pointer;
    final controller = widget.controller;
    final tool = controller.activeToolId ?? 'select';
    final pen = penTypeFromToolId(tool);
    // Pen snapping (tools phase): snap new stroke points onto the
    // ruler edge when the ruler is visible and snapping is on; the
    // call no-ops otherwise.
    var boardPos = event.localPosition;
    if (pen != null) {
      boardPos = ToolsState.instance.snapPenPoint(boardPos);
    }
    _downBoard = boardPos;
    _lastBoard = boardPos;
    _downDistance = 0;
    _downHit = null;

    if (pen != null) {
      _drawing = true;
      _livePoints = [boardPos];
      _livePressures = [event.pressure];
      setState(() {});
      return;
    }

    if (tool == 'eraser') {
      if (controller.objectEraserMode) {
        final hit = _hitTestTopmost(boardPos);
        if (hit != null) controller.removeElements([hit.id]);
      } else {
        _erasing = true;
        controller.beginEditSession();
        controller.eraseAt(boardPos);
      }
      return;
    }

    if (tool == 'select') {
      final hit = _hitTestTopmost(boardPos);
      _downHit = hit;
      if (hit != null) {
        if (HardwareKeyboard.instance.isShiftPressed) {
          final ids = {...controller.selectedIds};
          if (ids.contains(hit.id)) {
            ids.remove(hit.id);
          } else {
            ids.add(hit.id);
          }
          controller.select(ids.toList());
          return;
        }
        if (!controller.selectedIds.contains(hit.id)) {
          controller.select([hit.id]);
        }
        if (!hit.locked) _draggingSelection = true;
      } else {
        _marqueeActive = true;
        _marqueeRect = Rect.fromPoints(boardPos, boardPos);
        setState(() {});
      }
      return;
    }
    // 'hand' tool (and anything else): InteractiveViewer handles it.
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointerId) return;
    var boardPos = event.localPosition;
    if (_drawing) {
      boardPos = ToolsState.instance.snapPenPoint(boardPos);
    }
    final delta = boardPos - _lastBoard;
    _downDistance += delta.distance;
    _lastBoard = boardPos;

    final controller = widget.controller;

    if (_drawing) {
      if (_livePoints.isEmpty ||
          (_livePoints.last - boardPos).distance > 0.75) {
        _livePoints.add(boardPos);
        _livePressures.add(event.pressure);
        setState(() {});
      }
      return;
    }
    if (_erasing) {
      controller.eraseAt(boardPos);
      return;
    }
    if (_draggingSelection) {
      if (!_dragSessionStarted) {
        controller.beginEditSession();
        _dragSessionStarted = true;
      }
      controller.moveElements(controller.selectedIds.toList(), delta);
      return;
    }
    if (_marqueeActive) {
      _marqueeRect = Rect.fromPoints(_downBoard, boardPos);
      setState(() {});
    }
  }

  void _onPointerEnd(PointerEvent event) {
    if (event.pointer != _activePointerId) return;
    _activePointerId = null;

    if (_drawing) {
      _drawing = false;
      _commitStroke();
      return;
    }
    if (_erasing) {
      _erasing = false;
      return;
    }
    if (_draggingSelection) {
      _draggingSelection = false;
      _dragSessionStarted = false;
      if (_downDistance < 5 && _downHit != null) {
        widget.onElementTap?.call(_downHit!);
      }
      _downHit = null;
      return;
    }
    if (_marqueeActive) {
      _marqueeActive = false;
      final rect = _marqueeRect;
      _marqueeRect = null;
      setState(() {});
      if (rect == null || (rect.width < 4 && rect.height < 4)) {
        // Tap on empty canvas: clear the selection.
        widget.controller.clearSelection();
        return;
      }
      final ids = widget.controller.elements
          .where((e) {
            final bounds = _elementBounds(e);
            return bounds != null && rect.overlaps(bounds);
          })
          .map((e) => e.id)
          .toList();
      widget.controller.select(ids);
      return;
    }
    if (_downHit != null && _downDistance < 5) {
      widget.onElementTap?.call(_downHit!);
    }
    _downHit = null;
  }

  void _commitStroke() {
    final points = List<Offset>.from(_livePoints);
    final pressures = List<double>.from(_livePressures);
    _livePoints = [];
    _livePressures = [];
    if (points.isEmpty) {
      setState(() {});
      return;
    }
    final controller = widget.controller;
    final pen =
        penTypeFromToolId(controller.activeToolId ?? '') ?? PenType.pen;
    final BoardElement element;
    if (pen == PenType.smart) {
      element = finalizeSmartStroke(
        rawPoints: points,
        color: controller.currentColor,
        width: controller.currentWidth,
        opacity: controller.currentOpacity,
      );
    } else {
      element = finalizeStroke(
        pen: pen,
        rawPoints: points,
        rawPressures: pressures,
        color: controller.currentColor,
        width: controller.currentWidth,
        opacity: controller.currentOpacity,
      );
    }
    if (element is StrokeElement) {
      controller.addStroke(element);
    } else {
      controller.addElement(element);
    }
    setState(() {});
  }

  /// Transient stroke painted while the pen is down (preview only).
  StrokeElement? get _previewStroke {
    if (!_drawing || _livePoints.isEmpty) return null;
    final controller = widget.controller;
    final pen =
        penTypeFromToolId(controller.activeToolId ?? '') ?? PenType.pen;
    final bounds = strokeBounds(_livePoints) ?? Rect.zero;
    var width = controller.currentWidth;
    var opacity = controller.currentOpacity;
    if (pen == PenType.highlighter) {
      width *= 3;
      opacity = 0.35;
    } else if (pen == PenType.pencil) {
      width *= 0.7;
      opacity *= 0.8;
    }
    return StrokeElement(
      id: '__preview__',
      x: bounds.left,
      y: bounds.top,
      width: bounds.width,
      height: bounds.height,
      points: List<Offset>.from(_livePoints),
      pen: pen,
      color: controller.currentColor,
      strokeWidth: width,
      opacity: opacity,
    );
  }

  // --- Hit testing ---------------------------------------------------------

  BoardElement? _hitTestTopmost(Offset point) {
    final sorted = [...widget.controller.elements]
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    final tolerance =
        kStrokeHitTolerance / math.max(widget.controller.scale, 0.2);
    for (final element in sorted.reversed) {
      if (_hitTestElement(element, point, tolerance)) return element;
    }
    return null;
  }

  bool _hitTestElement(BoardElement element, Offset point, double tolerance) {
    if (element is StrokeElement) {
      final tol = math.max(
        tolerance,
        element.strokeWidth / 2 + 2,
      );
      return strokeHitTest(element.points, point, tol);
    }
    if (element.width <= 0 || element.height <= 0) return false;
    var p = point;
    if (element.rotation != 0) {
      final center =
          Offset(element.x + element.width / 2, element.y + element.height / 2);
      p = _rotateOffset(point, center, -element.rotation);
    }
    return Rect.fromLTWH(element.x, element.y, element.width, element.height)
        .contains(p);
  }

  /// Rotation-aware bounding box (axis-aligned box of the rotated rect).
  Rect? _elementBounds(BoardElement element) {
    if (element is StrokeElement) {
      if (element.points.isEmpty) return null;
      return strokeBounds(element.points)?.inflate(8);
    }
    if (element.width <= 0 || element.height <= 0) return null;
    final rect =
        Rect.fromLTWH(element.x, element.y, element.width, element.height);
    if (element.rotation == 0) return rect;
    final center = rect.center;
    final corners = <Offset>[
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
    ].map((c) => _rotateOffset(c, center, element.rotation));
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (final c in corners) {
      minX = math.min(minX, c.dx);
      minY = math.min(minY, c.dy);
      maxX = math.max(maxX, c.dx);
      maxY = math.max(maxY, c.dy);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  static Offset _rotateOffset(Offset p, Offset center, double angle) {
    final cosA = math.cos(angle);
    final sinA = math.sin(angle);
    final d = p - center;
    return Offset(
      center.dx + d.dx * cosA - d.dy * sinA,
      center.dy + d.dx * sinA + d.dy * cosA,
    );
  }

  BoardElement? _findElement(String id) {
    for (final element in widget.controller.elements) {
      if (element.id == id) return element;
    }
    return null;
  }

  // --- Resize / rotate handles ----------------------------------------------

  void _onResizeStart(int corner, BoardElement element, Offset pointerBoard) {
    final bounds = _elementBounds(element);
    if (bounds == null) return;
    _handleElement = element;
    _resizeStartRect =
        Rect.fromLTWH(element.x, element.y, element.width, element.height);
    if (element is StrokeElement) {
      _resizeStartRect = bounds;
      _resizeStartPoints = List<Offset>.from(element.points);
    }
    _resizeFixedCorner = switch (corner) {
      0 => bounds.bottomRight, // dragging NW: SE stays fixed
      1 => bounds.bottomLeft, // NE: SW fixed
      2 => bounds.topRight, // SW: NE fixed
      _ => bounds.topLeft, // SE: NW fixed
    };
    _resizePointerBoard = pointerBoard;
    widget.controller.beginEditSession();
  }

  void _onResizeUpdate(DragUpdateDetails details) {
    final element = _handleElement;
    final startRect = _resizeStartRect;
    final fixed = _resizeFixedCorner;
    var pointer = _resizePointerBoard;
    if (element == null || startRect == null || fixed == null || pointer == null) {
      return;
    }
    pointer = pointer + details.delta / math.max(_scale, 0.2);
    _resizePointerBoard = pointer;
    double left, top, right, bottom;
    if (fixed.dx <= pointer.dx) {
      left = fixed.dx;
      right = math.max(pointer.dx, fixed.dx + 8);
    } else {
      right = fixed.dx;
      left = math.min(pointer.dx, fixed.dx - 8);
    }
    if (fixed.dy <= pointer.dy) {
      top = fixed.dy;
      bottom = math.max(pointer.dy, fixed.dy + 8);
    } else {
      bottom = fixed.dy;
      top = math.min(pointer.dy, fixed.dy - 8);
    }
    final newRect = Rect.fromLTRB(left, top, right, bottom);
    if (element is StrokeElement && _resizeStartPoints != null) {
      final sx =
          startRect.width == 0 ? 1.0 : newRect.width / startRect.width;
      final sy =
          startRect.height == 0 ? 1.0 : newRect.height / startRect.height;
      final points = scaleStrokePoints(_resizeStartPoints!, fixed, sx, sy);
      final bounds = strokeBounds(points);
      widget.controller.updateElement(
        element.copyWith(
          points: points,
          x: bounds?.left ?? newRect.left,
          y: bounds?.top ?? newRect.top,
          width: bounds?.width ?? newRect.width,
          height: bounds?.height ?? newRect.height,
        ),
      );
    } else {
      widget.controller.updateElement(
        element.copyWith(
          x: newRect.left,
          y: newRect.top,
          width: newRect.width,
          height: newRect.height,
        ),
      );
    }
  }

  void _onResizeEnd(DragEndDetails details) {
    _handleElement = null;
    _resizeStartRect = null;
    _resizeStartPoints = null;
    _resizeFixedCorner = null;
    _resizePointerBoard = null;
  }

  void _onRotateStart(BoardElement element, Offset pointerBoard) {
    final bounds = _elementBounds(element);
    if (bounds == null) return;
    _handleElement = element;
    _rotateCenter = bounds.center;
    _rotatePointerBoard = pointerBoard;
    _rotateStartPointerAngle = math.atan2(
      pointerBoard.dy - bounds.center.dy,
      pointerBoard.dx - bounds.center.dx,
    );
    _rotateStartRotation = element.rotation;
    if (element is StrokeElement) {
      _rotateStartPoints = List<Offset>.from(element.points);
    }
    widget.controller.beginEditSession();
  }

  void _onRotateUpdate(DragUpdateDetails details) {
    final element = _handleElement;
    final center = _rotateCenter;
    var pointer = _rotatePointerBoard;
    if (element == null || center == null || pointer == null) return;
    pointer = pointer + details.delta / math.max(_scale, 0.2);
    _rotatePointerBoard = pointer;
    final angle = math.atan2(
      pointer.dy - center.dy,
      pointer.dx - center.dx,
    );
    final deltaAngle = angle - _rotateStartPointerAngle;
    if (element is StrokeElement && _rotateStartPoints != null) {
      final points = rotateStrokePoints(_rotateStartPoints!, center, deltaAngle);
      final bounds = strokeBounds(points);
      widget.controller.updateElement(
        element.copyWith(
          points: points,
          x: bounds?.left ?? element.x,
          y: bounds?.top ?? element.y,
          width: bounds?.width ?? 0,
          height: bounds?.height ?? 0,
        ),
      );
    } else {
      widget.controller.updateElement(
        element.copyWith(rotation: _rotateStartRotation + deltaAngle),
      );
    }
  }

  void _onRotateEnd(DragEndDetails details) {
    _handleElement = null;
    _rotateCenter = null;
    _rotateStartPoints = null;
    _rotatePointerBoard = null;
  }

  // --- Build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final page = controller.currentPage;
        final sorted = [...controller.elements]
          ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
        final tool = controller.activeToolId ?? 'select';

        return LayoutBuilder(
          builder: (context, constraints) {
            _viewportSize = constraints.biggest;
            return Stack(
              children: [
                InteractiveViewer(
                  key: _viewerKey,
                  transformationController: _transformationController,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  minScale: 0.2,
                  maxScale: 5,
                  panEnabled: tool == 'hand',
                  scaleEnabled: true,
                  child: RepaintBoundary(
                    child: Container(
                      width: kBoardSize.width,
                      height: kBoardSize.height,
                      decoration: BoxDecoration(
                        color: AppTheme.pageBackground(page.background),
                        boxShadow: const [
                          BoxShadow(
                            color: Colors.black26,
                            blurRadius: 12,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: _onPointerDown,
                        onPointerMove: _onPointerMove,
                        onPointerUp: _onPointerEnd,
                        onPointerCancel: _onPointerEnd,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            // Background pattern (grid / lines / dots / engineering).
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _BackgroundPainter(page.background),
                                ),
                              ),
                            ),
                            // Strokes + shapes, painted together for efficiency.
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _ElementsPainter(
                                    strokes: sorted
                                        .whereType<StrokeElement>()
                                        .toList(),
                                    shapes: sorted
                                        .whereType<ShapeElement>()
                                        .toList(),
                                    selectedIds: controller.selectedIds,
                                    preview: _previewStroke,
                                    marquee: _marqueeRect,
                                  ),
                                ),
                              ),
                            ),
                            // Text / image / custom elements as positioned widgets.
                            for (final element in sorted)
                              if (element is TextElement)
                                _buildTextElement(element, controller)
                              else if (element is ImageElement)
                                _buildImageElement(element, controller)
                              else if (element is CustomElement)
                                _buildCustomElement(element, controller),
                            // Selection outlines for painted elements.
                            for (final element in sorted)
                              if (controller.selectedIds.contains(element.id) &&
                                  (element is StrokeElement ||
                                      element is ShapeElement))
                                _buildSelectionOutline(element),
                            // Tools overlay (shape drag-creation, ruler /
                            // protractor / compass): last child so it sits
                            // on top, in board coordinates.
                            ToolsOverlay(controller: controller),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _buildZoomControls(),
                _buildSelectionHandles(sorted),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildZoomControls() {
    return Positioned(
      right: 12,
      top: 12,
      child: ListenableBuilder(
        listenable: _transformationController,
        builder: (context, _) {
          final percent = (_scale * 100).round();
          return Card(
            elevation: 2,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.remove),
                  tooltip: 'Zoom out',
                  onPressed: () => _zoomBy(1 / 1.25),
                ),
                SizedBox(
                  width: 52,
                  child: Center(
                    child: Text(
                      '$percent%',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'Zoom in',
                  onPressed: () => _zoomBy(1.25),
                ),
                IconButton(
                  icon: const Icon(Icons.restart_alt_outlined),
                  tooltip: 'Reset zoom',
                  onPressed: _resetZoom,
                ),
                IconButton(
                  icon: const Icon(Icons.fit_screen_outlined),
                  tooltip: 'Fit to screen',
                  onPressed: _fitToScreen,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Resize (corners) + rotate (above) handles for a single selection.
  /// Screen-space overlay so handles keep a constant on-screen size.
  Widget _buildSelectionHandles(List<BoardElement> sorted) {
    final controller = widget.controller;
    if (controller.activeToolId != 'select') {
      return const SizedBox.shrink();
    }
    if (controller.selectedIds.length != 1) {
      return const SizedBox.shrink();
    }
    final element = _findElement(controller.selectedIds.first);
    if (element == null || element.locked) {
      return const SizedBox.shrink();
    }
    // Groups move as a whole but are not resized/rotated as a whole.
    if (element is CustomElement && element.type == 'group') {
      return const SizedBox.shrink();
    }
    final bounds = _elementBounds(element);
    if (bounds == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: _transformationController,
      builder: (context, _) {
        final matrix = _transformationController.value;
        final screenRect = MatrixUtils.transformRect(matrix, bounds);
        final scale = math.max(_scale, 0.2);
        Offset screenToBoard(Offset globalPoint) {
          final box = _viewerKey.currentContext?.findRenderObject()
              as RenderBox?;
          if (box == null) return Offset.zero;
          return _transformationController
              .toScene(box.globalToLocal(globalPoint));
        }

        Widget handleDot(Offset screenPos, int corner) => Positioned(
              left: screenPos.dx - 10,
              top: screenPos.dy - 10,
              child: GestureDetector(
                onPanStart: (details) => _onResizeStart(
                  corner,
                  element,
                  screenToBoard(details.globalPosition),
                ),
                onPanUpdate: _onResizeUpdate,
                onPanEnd: _onResizeEnd,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: Colors.blue, width: 2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            );

        final rotateBoardPos = Offset(
          bounds.center.dx,
          bounds.top - 40 / scale,
        );
        final rotateScreenPos = MatrixUtils.transformPoint(
          matrix,
          rotateBoardPos,
        );

        return Stack(
          children: [
            handleDot(screenRect.topLeft, 0),
            handleDot(screenRect.topRight, 1),
            handleDot(screenRect.bottomLeft, 2),
            handleDot(screenRect.bottomRight, 3),
            Positioned(
              left: rotateScreenPos.dx - 11,
              top: rotateScreenPos.dy - 11,
              child: GestureDetector(
                onPanStart: (details) => _onRotateStart(
                  element,
                  screenToBoard(details.globalPosition),
                ),
                onPanUpdate: _onRotateUpdate,
                onPanEnd: _onRotateEnd,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.fromBorderSide(
                      BorderSide(color: Colors.blue, width: 2),
                    ),
                  ),
                  child: const Icon(
                    Icons.rotate_right,
                    size: 14,
                    color: Colors.blue,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTextElement(TextElement element, BoardController controller) {
    final selected = controller.selectedIds.contains(element.id);
    final child = Container(
      decoration: selected
          ? BoxDecoration(
              border: Border.all(color: Colors.blue, width: 1.5),
            )
          : null,
      child: Text(
        element.text,
        style: TextStyle(
          fontSize: element.fontSize,
          color: Color(element.color),
          fontWeight: element.bold ? FontWeight.bold : FontWeight.normal,
          fontStyle:
              element.italic ? FontStyle.italic : FontStyle.normal,
          decoration: element.underline
              ? TextDecoration.underline
              : TextDecoration.none,
          fontFamily: element.fontFamily.isEmpty ? null : element.fontFamily,
        ),
        textAlign: switch (element.align) {
          'center' => TextAlign.center,
          'right' => TextAlign.right,
          _ => TextAlign.left,
        },
      ),
    );
    return Positioned(
      left: element.x,
      top: element.y,
      width: element.width > 0 ? element.width : null,
      child: element.rotation == 0
          ? child
          : Transform.rotate(
              angle: element.rotation,
              alignment: Alignment.center,
              child: child,
            ),
    );
  }

  Widget _buildImageElement(ImageElement element, BoardController controller) {
    final selected = controller.selectedIds.contains(element.id);
    final boardDir = widget.boardDir;
    Widget image;
    if (boardDir != null && element.imagePath.isNotEmpty) {
      final file = File('$boardDir/${element.imagePath}');
      image = file.existsSync()
          ? Image.file(file, fit: BoxFit.fill)
          : _placeholderBox(Icons.broken_image, 'Missing image');
    } else {
      image = _placeholderBox(Icons.image_outlined, 'Image');
    }
    final child = Container(
      decoration: selected
          ? BoxDecoration(
              border: Border.all(color: Colors.blue, width: 1.5),
            )
          : null,
      child: image,
    );
    return Positioned(
      left: element.x,
      top: element.y,
      width: element.width > 0 ? element.width : 200,
      height: element.height > 0 ? element.height : 200,
      child: element.rotation == 0
          ? child
          : Transform.rotate(
              angle: element.rotation,
              alignment: Alignment.center,
              child: child,
            ),
    );
  }

  Widget _buildCustomElement(CustomElement element, BoardController controller) {
    final selected = controller.selectedIds.contains(element.id);
    // 1. Tools feature (tables, graphs, equations, mind maps, ...).
    // Returns a plain widget; position it like the placeholder below.
    final toolsWidget = buildToolsCustomWidget(
      context,
      element,
      widget.boardDir ?? '',
    );
    if (toolsWidget != null) {
      return _positionedCustom(element, toolsWidget, selected);
    }
    // 2. Import feature (SVG / document pages). Already Positioned.
    final imported = buildImportElementWidget(
      context,
      element,
      widget.boardDir,
    );
    if (imported != null) return imported;
    // 3. Media feature (audio / video / video link). buildMediaWidget
    // never returns null, so only call it for media element types.
    final boardDir = widget.boardDir;
    if (boardDir != null && MediaTypes.all.contains(element.type)) {
      return _positionedCustom(
        element,
        buildMediaWidget(element, Directory(boardDir)),
        selected,
      );
    }
    return _positionedCustom(element, _customPlaceholder(element, selected), selected);
  }

  /// Wraps a feature-built custom-element widget in the standard
  /// Positioned + rotation frame used by the placeholder.
  Widget _positionedCustom(
    CustomElement element,
    Widget child,
    bool selected,
  ) {
    final framed = Container(
      decoration: selected
          ? BoxDecoration(
              border: Border.all(color: Colors.blue, width: 1.5),
            )
          : null,
      child: child,
    );
    return Positioned(
      left: element.x,
      top: element.y,
      width: element.width > 0 ? element.width : 200,
      height: element.height > 0 ? element.height : 120,
      child: element.rotation == 0
          ? framed
          : Transform.rotate(
              angle: element.rotation,
              alignment: Alignment.center,
              child: framed,
            ),
    );
  }

  Widget _customPlaceholder(CustomElement element, bool selected) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.blueGrey.shade50,
        border: Border.all(
          color: selected ? Colors.blue : Colors.blueGrey,
          width: selected ? 1.5 : 1,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      child: Text(
        element.type,
        style: TextStyle(color: Colors.blueGrey.shade700),
      ),
    );
  }

  Widget _buildSelectionOutline(BoardElement element) {
    final bounds = _elementBounds(element);
    if (bounds == null) return const SizedBox.shrink();
    return Positioned(
      left: bounds.left,
      top: bounds.top,
      width: bounds.width,
      height: bounds.height,
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: Colors.blue, width: 1.5),
          ),
        ),
      ),
    );
  }

  Widget _placeholderBox(IconData icon, String label) => Container(
        color: Colors.grey.shade200,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.grey),
            Text(label, style: const TextStyle(color: Colors.grey)),
          ],
        ),
      );
}

/// Paints the page background pattern.
class _BackgroundPainter extends CustomPainter {
  _BackgroundPainter(this.background);

  final BackgroundType background;

  @override
  void paint(Canvas canvas, Size size) {
    switch (background) {
      case BackgroundType.white:
      case BackgroundType.black:
        break;
      case BackgroundType.grid:
        _drawGrid(canvas, size, 40, const Color(0xFFE0E0E0));
        break;
      case BackgroundType.lines:
        _drawLines(canvas, size, 40, const Color(0xFFE0E0E0));
        break;
      case BackgroundType.dots:
        _drawDots(canvas, size, 32, const Color(0xFFBDBDBD));
        break;
      case BackgroundType.engineering:
        _drawGrid(canvas, size, 20, const Color(0xFFD8D2C0));
        _drawGrid(canvas, size, 100, const Color(0xFFB9B09A));
        break;
    }
  }

  void _drawGrid(Canvas canvas, Size size, double step, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  void _drawLines(Canvas canvas, Size size, double step, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  void _drawDots(Canvas canvas, Size size, double step, Color color) {
    final paint = Paint()..color = color;
    for (var x = step / 2; x < size.width; x += step) {
      for (var y = step / 2; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 1.5, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BackgroundPainter old) =>
      old.background != background;
}

/// Paints strokes and shapes. Repaints only when the element lists change.
class _ElementsPainter extends CustomPainter {
  _ElementsPainter({
    required this.strokes,
    required this.shapes,
    required this.selectedIds,
    this.preview,
    this.marquee,
  });

  final List<StrokeElement> strokes;
  final List<ShapeElement> shapes;
  final Set<String> selectedIds;

  /// In-progress stroke (live preview while the pen is down).
  final StrokeElement? preview;

  /// Marquee selection rectangle, in board coordinates.
  final Rect? marquee;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }
    for (final shape in shapes) {
      _paintShape(canvas, shape);
    }
    final previewStroke = preview;
    if (previewStroke != null) {
      _paintStroke(canvas, previewStroke);
    }
    final marqueeRect = marquee;
    if (marqueeRect != null) {
      canvas.drawRect(
        marqueeRect,
        Paint()
          ..color = Colors.blue.withValues(alpha: 0.08)
          ..style = PaintingStyle.fill,
      );
      canvas.drawRect(
        marqueeRect,
        Paint()
          ..color = Colors.blue.withValues(alpha: 0.6)
          ..strokeWidth = 1
          ..style = PaintingStyle.stroke,
      );
    }
  }

  Path _strokePath(List<Offset> points) {
    final path = Path()
      ..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    return path;
  }

  void _paintStroke(Canvas canvas, StrokeElement stroke) {
    if (stroke.points.isEmpty) return;
    final bounds = strokeBounds(stroke.points);
    canvas.save();
    if (stroke.rotation != 0 && bounds != null) {
      final center = bounds.center;
      canvas.translate(center.dx, center.dy);
      canvas.rotate(stroke.rotation);
      canvas.translate(-center.dx, -center.dy);
    }
    if (stroke.points.length == 1) {
      final paint = Paint()
        ..color = stroke.color.withValues(alpha: stroke.opacity)
        ..strokeWidth = stroke.strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawPoints(ui.PointMode.points, stroke.points, paint);
      canvas.restore();
      return;
    }
    final baseColor = stroke.color.withValues(alpha: stroke.opacity);
    // Neon glow: wide low-opacity pass under the core pass.
    if (stroke.pen == PenType.neon) {
      final glow = Paint()
        ..color = stroke.color.withValues(alpha: stroke.opacity * 0.3)
        ..strokeWidth = stroke.strokeWidth * 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      canvas.drawPath(_strokePath(stroke.points), glow);
    }
    // Variable-width pens (calligraphy / ink with pressures): draw the
    // stroke segment by segment with per-segment widths.
    if (stroke.pressures != null &&
        stroke.pressures!.length == stroke.points.length) {
      for (var i = 0; i < stroke.points.length - 1; i++) {
        final paint = Paint()
          ..color = baseColor
          ..strokeWidth =
              stroke.strokeWidth * stroke.pressures![i]
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawLine(stroke.points[i], stroke.points[i + 1], paint);
      }
      canvas.restore();
      return;
    }
    final paint = Paint()
      ..color = baseColor
      ..strokeWidth = stroke.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (stroke.pen == PenType.highlighter) {
      paint.blendMode = BlendMode.srcOver;
    }
    canvas.drawPath(_strokePath(stroke.points), paint);
    canvas.restore();
  }

  void _paintShape(Canvas canvas, ShapeElement shape) {
    final rect = Rect.fromLTWH(shape.x, shape.y, shape.width, shape.height);
    canvas.save();
    if (shape.rotation != 0) {
      final center = rect.center;
      canvas.translate(center.dx, center.dy);
      canvas.rotate(shape.rotation);
      canvas.translate(-center.dx, -center.dy);
    }
    final strokePaint = Paint()
      ..color = Color(shape.strokeColor)
      ..strokeWidth = shape.strokeWidth
      ..style = PaintingStyle.stroke;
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
        _drawArrow(canvas, rect, strokePaint, doubleHeaded: false);
      case 'doubleArrow':
        _drawArrow(canvas, rect, strokePaint, doubleHeaded: true);
      case 'rect':
      case 'square':
        drawBoth(Path()..addRect(rect));
      case 'circle':
        drawBoth(Path()..addOval(rect));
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
        drawBoth(_polygonPath(rect, shape.sides));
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
    canvas.restore();
  }

  void _drawArrow(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    required bool doubleHeaded,
  }) {
    final start = Offset(rect.left, rect.center.dy);
    final end = Offset(rect.right, rect.center.dy);
    canvas.drawLine(start, end, paint);
    _arrowHead(canvas, end, paint, pointingLeft: false);
    if (doubleHeaded) {
      _arrowHead(canvas, start, paint, pointingLeft: true);
    }
  }

  void _arrowHead(
    Canvas canvas,
    Offset tip,
    Paint paint, {
    required bool pointingLeft,
  }) {
    const headLength = 14.0;
    const headWidth = 8.0;
    final dir = pointingLeft ? -1.0 : 1.0;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - dir * headLength, tip.dy - headWidth)
      ..lineTo(tip.dx - dir * headLength, tip.dy + headWidth)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = paint.color
        ..style = PaintingStyle.fill,
    );
  }

  Path _polygonPath(Rect rect, int sides) {
    final n = sides < 3 ? 3 : sides;
    final center = rect.center;
    final radius = math.min(rect.width, rect.height) / 2;
    final path = Path();
    for (var i = 0; i < n; i++) {
      final angle = -math.pi / 2 + (2 * math.pi * i / n);
      final point = Offset(
        center.dx + radius * math.cos(angle),
        center.dy + radius * math.sin(angle),
      );
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    path.close();
    return path;
  }

  @override
  bool shouldRepaint(covariant _ElementsPainter old) =>
      !identical(old.strokes, strokes) ||
      !identical(old.shapes, shapes) ||
      old.selectedIds != selectedIds ||
      old.preview != preview ||
      old.marquee != marquee;
}
