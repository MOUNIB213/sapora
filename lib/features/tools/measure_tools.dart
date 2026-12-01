/// Digital ruler, protractor and compass overlays (board coordinates).
///
/// All three live in the board-size overlay stack (see ToolsOverlay).
/// They are positioned/rotated by dragging, and their state lives in
/// [ToolsState] so the pen pipeline can snap strokes to the ruler edge
/// via `ToolsState.instance.snapPenPoint`.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';
import '../board/board_controller.dart';
import 'tools_logic.dart';
import 'tools_state.dart';

const _uuid = Uuid();

/// Draggable, rotatable ruler strip with centimetre markings.
///
/// Drag the body to move it, drag the round handle at the right end to
/// rotate it. While visible (and snapping is on), pen strokes near its
/// top edge snap onto that edge — see [ToolsState.snapPenPoint].
class RulerOverlay extends StatelessWidget {
  const RulerOverlay({super.key, required this.toBoard});

  /// Converts a global pointer position to board coordinates.
  final Offset Function(Offset global) toBoard;

  @override
  Widget build(BuildContext context) {
    final tools = ToolsState.instance;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        return Positioned(
          left: tools.rulerCenter.dx - tools.rulerLength / 2,
          top: tools.rulerCenter.dy - ToolsState.rulerHalfWidth,
          child: Transform.rotate(
            angle: tools.rulerAngle,
            alignment: Alignment.center,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) {
                tools.setRuler(
                  center: tools.rulerCenter + details.delta,
                );
              },
              child: SizedBox(
                width: tools.rulerLength,
                height: ToolsState.rulerHalfWidth * 2,
                child: Stack(
                  children: [
                    CustomPaint(
                      size: Size(
                        tools.rulerLength,
                        ToolsState.rulerHalfWidth * 2,
                      ),
                      painter: _RulerPainter(tools.rulerLength),
                    ),
                    // Rotation handle at the right end.
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanUpdate: (details) {
                          final boardPoint =
                              toBoard(details.globalPosition);
                          tools.setRuler(
                            angle: angleDegrees(
                                  tools.rulerCenter,
                                  boardPoint,
                                ) *
                                math.pi /
                                180,
                          );
                        },
                        child: Container(
                          width: 36,
                          alignment: Alignment.center,
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(
                                color: Colors.blue,
                                width: 2,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.rotate_right,
                              size: 15,
                              color: Colors.blue,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.length);

  final double length;

  @override
  void paint(Canvas canvas, Size size) {
    final strip = Paint()..color = const Color(0xCCFFF8E1);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(6),
      ),
      strip,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(6),
      ),
      Paint()
        ..color = Colors.amber.shade800
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final tickPaint = Paint()
      ..color = Colors.black87
      ..strokeWidth = 1.2;
    final textPainter = TextPainter(textDirection: TextDirection.ltr);
    for (var cm = 0; cm * kRulerUnitsPerCm <= length; cm++) {
      final x = cm * kRulerUnitsPerCm;
      final long = cm % 5 == 0;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, long ? 18 : 10),
        tickPaint,
      );
      if (cm > 0) {
        textPainter.text = TextSpan(
          text: '$cm',
          style: const TextStyle(fontSize: 13, color: Colors.black87),
        );
        textPainter.layout();
        textPainter.paint(canvas, Offset(x - 4, 22));
      }
    }
    // Mid ticks (millimetres).
    for (var mm = 0; mm * kRulerUnitsPerCm / 10 <= length; mm++) {
      final x = mm * kRulerUnitsPerCm / 10;
      if ((mm % 10) == 0) continue;
      canvas.drawLine(Offset(x, 0), Offset(x, 6), tickPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RulerPainter old) => old.length != length;
}

/// Draggable semicircle protractor with degree markings and a rotatable arm.
class ProtractorOverlay extends StatelessWidget {
  const ProtractorOverlay({super.key, required this.toBoard});

  /// Converts a global pointer position to board coordinates.
  final Offset Function(Offset global) toBoard;

  static const double radius = 220;

  @override
  Widget build(BuildContext context) {
    final tools = ToolsState.instance;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        final center = tools.protractorCenter;
        final armRad = tools.protractorArmAngle * math.pi / 180;
        final armEnd = center +
            Offset(math.cos(armRad), math.sin(armRad)) * radius;
        return Stack(
          children: [
            Positioned(
              left: center.dx - radius,
              top: center.dy - radius,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) {
                  tools.setProtractor(
                    center: tools.protractorCenter + details.delta,
                  );
                },
                child: CustomPaint(
                  size: const Size(radius * 2, radius * 2),
                  painter: _ProtractorPainter(
                    armAngle: tools.protractorArmAngle,
                  ),
                ),
              ),
            ),
            // Arm handle (drag to change the measured angle).
            _DragDot(
              position: armEnd,
              icon: Icons.adjust,
              onDragGlobal: (global) {
                tools.setProtractor(
                  armAngle: angleDegrees(center, toBoard(global)),
                );
              },
            ),
            // Angle readout.
            Positioned(
              left: center.dx - 60,
              top: center.dy - 44,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${tools.protractorArmAngle.toStringAsFixed(0)}°',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ProtractorPainter extends CustomPainter {
  _ProtractorPainter({required this.armAngle});

  final double armAngle;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = ProtractorOverlay.radius;
    final center = Offset(size.width / 2, size.height / 2);
    final fill = Paint()..color = const Color(0xCCE3F2FD);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      math.pi,
      math.pi,
      true,
      fill,
    );
    final outline = Paint()
      ..color = Colors.blue.shade800
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      math.pi,
      math.pi,
      false,
      outline,
    );
    // Inner arc.
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.72),
      math.pi,
      math.pi,
      false,
      outline..strokeWidth = 1,
    );
    final tickPaint = Paint()
      ..color = Colors.black87
      ..strokeWidth = 1.2;
    final textPainter = TextPainter(textDirection: TextDirection.ltr);
    for (var deg = 0; deg <= 180; deg += 10) {
      // 0° at the right, 180° at the left (upper semicircle).
      final rad = math.pi - deg * math.pi / 180;
      final outer = center + Offset(math.cos(rad), -math.sin(rad)) * radius;
      final inner = center +
          Offset(math.cos(rad), -math.sin(rad)) *
              (deg % 30 == 0 ? radius - 26 : radius - 14);
      canvas.drawLine(inner, outer, tickPaint);
      if (deg % 30 == 0) {
        textPainter.text = TextSpan(
          text: '$deg°',
          style: const TextStyle(fontSize: 14, color: Colors.black87),
        );
        textPainter.layout();
        final labelPos = center +
            Offset(math.cos(rad), -math.sin(rad)) * (radius - 52);
        textPainter.paint(
          canvas,
          labelPos - Offset(textPainter.width / 2, textPainter.height / 2),
        );
      }
    }
    // Baseline.
    canvas.drawLine(
      center + const Offset(-radius, 0),
      center + const Offset(radius, 0),
      Paint()
        ..color = Colors.blue.shade800
        ..strokeWidth = 2,
    );
    // Rotatable arm (screen-clockwise angle from the +x axis).
    final armRad = armAngle * math.pi / 180;
    final armEnd =
        center + Offset(math.cos(armRad), math.sin(armRad)) * radius;
    canvas.drawLine(
      center,
      armEnd,
      Paint()
        ..color = Colors.red
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(center, 6, Paint()..color = Colors.red);
  }

  @override
  bool shouldRepaint(covariant _ProtractorPainter old) =>
      old.armAngle != armAngle;
}

/// Compass: draggable centre + radius handle; "Draw circle" inserts a
/// circle [ShapeElement] of the current radius.
class CompassOverlay extends StatelessWidget {
  const CompassOverlay({
    super.key,
    required this.controller,
    required this.toBoard,
  });

  final BoardController controller;

  /// Converts a global pointer position to board coordinates.
  final Offset Function(Offset global) toBoard;

  @override
  Widget build(BuildContext context) {
    final tools = ToolsState.instance;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        final center = tools.compassCenter;
        final radius = tools.compassRadius;
        final handlePos = center + Offset(radius, 0);
        return Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _CompassPreviewPainter(center, radius),
              ),
            ),
            _DragDot(
              position: center,
              icon: Icons.add,
              onDragGlobal: (global) {
                tools.setCompass(center: toBoard(global));
              },
            ),
            _DragDot(
              position: handlePos,
              icon: Icons.open_in_full,
              onDragGlobal: (global) {
                tools.setCompass(
                  radius: (toBoard(global) - center).distance,
                );
              },
            ),
            Positioned(
              left: center.dx - 70,
              top: center.dy + radius + 12,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'r = ${tools.compassRadiusCm.toStringAsFixed(1)} cm',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      controller.addElement(
                        ShapeElement(
                          id: _uuid.v4(),
                          x: center.dx - radius,
                          y: center.dy - radius,
                          width: radius * 2,
                          height: radius * 2,
                          shapeKind: 'circle',
                          strokeColor: tools.shapeStrokeColor,
                          strokeWidth: tools.shapeStrokeWidth,
                        ),
                      );
                    },
                    child: const Text('Draw'),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CompassPreviewPainter extends CustomPainter {
  _CompassPreviewPainter(this.center, this.radius);

  final Offset center;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.blue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    // Radius line.
    canvas.drawLine(
      center,
      center + Offset(radius, 0),
      Paint()
        ..color = Colors.blue.withValues(alpha: 0.5)
        ..strokeWidth = 1.5,
    );
    canvas.drawCircle(center, 5, Paint()..color = Colors.blue);
  }

  @override
  bool shouldRepaint(covariant _CompassPreviewPainter old) =>
      old.center != center || old.radius != radius;
}

/// A draggable dot positioned in board coordinates.
class _DragDot extends StatelessWidget {
  const _DragDot({
    required this.position,
    required this.onDragGlobal,
    this.icon,
  });

  final Offset position;
  final void Function(Offset globalPosition) onDragGlobal;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: position.dx - 16,
      top: position.dy - 16,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (details) => onDragGlobal(details.globalPosition),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: Colors.blue, width: 2),
            shape: BoxShape.circle,
          ),
          child: Icon(icon ?? Icons.drag_indicator, size: 16, color: Colors.blue),
        ),
      ),
    );
  }
}

/// Panel for the measuring tools: toggles + snap switch.
class MeasurePanel extends StatelessWidget {
  const MeasurePanel({super.key, required this.controller});

  final BoardController controller;

  @override
  Widget build(BuildContext context) {
    final tools = ToolsState.instance;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                title: const Text('Ruler'),
                value: tools.rulerVisible,
                onChanged: (_) => tools.toggleRuler(),
                contentPadding: EdgeInsets.zero,
              ),
              SwitchListTile(
                title: const Text('Snap strokes to ruler edge'),
                value: tools.rulerSnapEnabled,
                onChanged: tools.rulerVisible
                    ? (v) => tools.setRulerSnap(v)
                    : null,
                contentPadding: EdgeInsets.zero,
              ),
              SwitchListTile(
                title: const Text('Protractor'),
                value: tools.protractorVisible,
                onChanged: (_) => tools.toggleProtractor(),
                contentPadding: EdgeInsets.zero,
              ),
              SwitchListTile(
                title: const Text('Compass'),
                value: tools.compassVisible,
                onChanged: (_) => tools.toggleCompass(),
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 4),
              const Text(
                'Drag the ruler body to move it and the round handle to '
                'rotate it. Drag the protractor arm to measure an angle. '
                'Drag the compass handles to set the circle, then tap Draw.',
              ),
            ],
          ),
        );
      },
    );
  }
}
