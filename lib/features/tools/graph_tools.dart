/// Function graphing + coordinate axes.
///
/// Inserts [CustomElement]s of type `'graph'`
/// (`data = {expression, xMin, xMax, step, points: [[x, y], ...]}`) and
/// `'axes'` (`data = {xMin, xMax, yMin, yMax}`). Graphs are evaluated
/// with math_expressions and drawn by [GraphPainter].
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';
import '../board/board_controller.dart';
import 'tools_logic.dart';

const _uuid = Uuid();

/// Shows the graph dialog and inserts a 'graph' element on confirm.
Future<void> showGraphDialog(
  BuildContext context,
  BoardController controller, {
  CustomElement? existing,
}) async {
  final expressionController = TextEditingController(
    text: (existing?.data['expression'] as String?) ?? 'x^2',
  );
  final xMinController = TextEditingController(
    text: ((existing?.data['xMin'] as num?) ?? -10).toString(),
  );
  final xMaxController = TextEditingController(
    text: ((existing?.data['xMax'] as num?) ?? 10).toString(),
  );
  final stepController = TextEditingController(
    text: ((existing?.data['step'] as num?) ?? 0.1).toString(),
  );
  String? error;
  var points = <Offset>[];

  void recompute(void Function(void Function()) setState) {
    final xMin = double.tryParse(xMinController.text);
    final xMax = double.tryParse(xMaxController.text);
    final step = double.tryParse(stepController.text);
    setState(() {
      if (xMin == null || xMax == null || step == null || step <= 0) {
        error = 'Enter a valid range and step.';
        points = [];
      } else if (xMax <= xMin) {
        error = 'xMax must be greater than xMin.';
        points = [];
      } else {
        final computed = graphPoints(
          expressionController.text,
          xMin,
          xMax,
          step,
        );
        if (computed.isEmpty) {
          error = 'Could not evaluate f(x). Check the expression.';
          points = [];
        } else {
          error = null;
          points = computed;
        }
      }
    });
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        return AlertDialog(
          title: const Text('Function graph'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: expressionController,
                    decoration: const InputDecoration(
                      labelText: 'f(x)  (e.g. x^2, sin(x), 1/x)',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => recompute(setState),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: xMinController,
                          decoration: const InputDecoration(
                            labelText: 'xMin',
                            border: OutlineInputBorder(),
                          ),
                          keyboardType: TextInputType.number,
                          onChanged: (_) => recompute(setState),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: xMaxController,
                          decoration: const InputDecoration(
                            labelText: 'xMax',
                            border: OutlineInputBorder(),
                          ),
                          keyboardType: TextInputType.number,
                          onChanged: (_) => recompute(setState),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: stepController,
                          decoration: const InputDecoration(
                            labelText: 'Step',
                            border: OutlineInputBorder(),
                          ),
                          keyboardType: TextInputType.number,
                          onChanged: (_) => recompute(setState),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    height: 220,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: CustomPaint(
                      painter: GraphPainter(
                        points: points,
                        xMin: double.tryParse(xMinController.text) ?? -10,
                        xMax: double.tryParse(xMaxController.text) ?? 10,
                      ),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!, style: const TextStyle(color: Colors.red)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: points.isEmpty
                  ? null
                  : () {
                      final data = <String, dynamic>{
                        'expression': expressionController.text.trim(),
                        'xMin': double.parse(xMinController.text),
                        'xMax': double.parse(xMaxController.text),
                        'step': double.parse(stepController.text),
                        'points': graphPointsToJson(points),
                      };
                      if (existing != null) {
                        controller.updateElementWithHistory(
                          existing.copyWith(data: data),
                        );
                      } else {
                        controller.addElement(
                          CustomElement(
                            id: _uuid.v4(),
                            type: 'graph',
                            x: 400,
                            y: 300,
                            width: 640,
                            height: 480,
                            data: data,
                          ),
                        );
                      }
                      Navigator.of(context).pop();
                    },
              child: const Text('Insert graph'),
            ),
          ],
        );
      },
    ),
  );
  expressionController.dispose();
  xMinController.dispose();
  xMaxController.dispose();
  stepController.dispose();
}

/// Inserts a coordinate-axes element at the centre of the board.
void insertAxesElement(BoardController controller) {
  controller.addElement(
    CustomElement(
      id: _uuid.v4(),
      type: 'axes',
      x: 500,
      y: 300,
      width: 640,
      height: 480,
      data: const {'xMin': -10.0, 'xMax': 10.0, 'yMin': -10.0, 'yMax': 10.0},
    ),
  );
}

/// Paints axes + grid + the function curve for a 'graph' element.
///
/// [points] are in math coordinates; the painter maps them into the
/// widget size, auto-scaling y to fit the visible points.
class GraphPainter extends CustomPainter {
  GraphPainter({
    required this.points,
    required this.xMin,
    required this.xMax,
    this.curveColor = Colors.blue,
  });

  final List<Offset> points;
  final double xMin;
  final double xMax;
  final Color curveColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final yValues = points.map((p) => p.dy);
    var yMin = yValues.isEmpty ? -10.0 : yValues.reduce(math.min);
    var yMax = yValues.isEmpty ? 10.0 : yValues.reduce(math.max);
    if ((yMax - yMin).abs() < 1e-6) {
      yMin -= 1;
      yMax += 1;
    }
    // Pad the y range a little so the curve never touches the edge.
    final pad = (yMax - yMin) * 0.1;
    yMin -= pad;
    yMax += pad;

    Offset toScreen(Offset mathPoint) {
      final sx = (mathPoint.dx - xMin) / (xMax - xMin) * size.width;
      final sy = size.height -
          (mathPoint.dy - yMin) / (yMax - yMin) * size.height;
      return Offset(sx, sy);
    }

    final gridPaint = Paint()
      ..color = Colors.grey.shade300
      ..strokeWidth = 1;
    for (var i = 1; i < 10; i++) {
      final x = size.width * i / 10;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      final y = size.height * i / 10;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final axisPaint = Paint()
      ..color = Colors.black87
      ..strokeWidth = 2;
    if (xMin <= 0 && xMax >= 0) {
      final x0 = toScreen(const Offset(0, 0)).dx;
      canvas.drawLine(Offset(x0, 0), Offset(x0, size.height), axisPaint);
    }
    if (yMin <= 0 && yMax >= 0) {
      final y0 = toScreen(const Offset(0, 0)).dy;
      canvas.drawLine(Offset(0, y0), Offset(size.width, y0), axisPaint);
    }

    if (points.length < 2) return;
    final path = Path()..moveTo(toScreen(points.first).dx, toScreen(points.first).dy);
    for (var i = 1; i < points.length; i++) {
      final p = toScreen(points[i]);
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = curveColor
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant GraphPainter old) =>
      old.points != points || old.xMin != xMin || old.xMax != xMax;
}

/// Paints a plain coordinate-axes element (x/y axes + grid + labels).
class AxesPainter extends CustomPainter {
  AxesPainter({this.xMin = -10, this.xMax = 10, this.yMin = -10, this.yMax = 10});

  final double xMin;
  final double xMax;
  final double yMin;
  final double yMax;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final gridPaint = Paint()
      ..color = Colors.grey.shade300
      ..strokeWidth = 1;
    for (var i = 0; i <= 20; i++) {
      final x = size.width * i / 20;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      final y = size.height * i / 20;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final axisPaint = Paint()
      ..color = Colors.black87
      ..strokeWidth = 2.5;
    Offset toScreen(double x, double y) => Offset(
          (x - xMin) / (xMax - xMin) * size.width,
          size.height - (y - yMin) / (yMax - yMin) * size.height,
        );
    final origin = toScreen(0, 0);
    canvas.drawLine(Offset(0, origin.dy), Offset(size.width, origin.dy), axisPaint);
    canvas.drawLine(Offset(origin.dx, 0), Offset(origin.dx, size.height), axisPaint);
    final textPainter = TextPainter(textDirection: TextDirection.ltr);
    void label(String text, Offset pos) {
      textPainter.text = TextSpan(
        text: text,
        style: const TextStyle(fontSize: 15, color: Colors.black87),
      );
      textPainter.layout();
      textPainter.paint(canvas, pos);
    }

    label('x', Offset(size.width - 18, origin.dy - 22));
    label('y', Offset(origin.dx + 8, 4));
    label('0', origin + const Offset(6, 4));
    for (var v = -10; v <= 10; v += 5) {
      if (v == 0) continue;
      final px = toScreen(v.toDouble(), 0);
      label('$v', px + const Offset(-4, 4));
      final py = toScreen(0, v.toDouble());
      label('$v', py + const Offset(6, -8));
    }
  }

  @override
  bool shouldRepaint(covariant AxesPainter old) =>
      old.xMin != xMin ||
      old.xMax != xMax ||
      old.yMin != yMin ||
      old.yMax != yMax;
}

/// Renders a 'graph' [CustomElement] on the board.
Widget buildGraphWidget(CustomElement element) {
  final points = graphPointsFromJson(
    element.data['points'] as List<dynamic>?,
  );
  final xMin = (element.data['xMin'] as num?)?.toDouble() ?? -10;
  final xMax = (element.data['xMax'] as num?)?.toDouble() ?? 10;
  final expression = (element.data['expression'] as String?) ?? '';
  return Container(
    color: Colors.white,
    padding: const EdgeInsets.all(8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'y = $expression',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        Expanded(
          child: CustomPaint(
            painter: GraphPainter(points: points, xMin: xMin, xMax: xMax),
          ),
        ),
      ],
    ),
  );
}

/// Renders an 'axes' [CustomElement] on the board.
Widget buildAxesWidget(CustomElement element) {
  final data = element.data;
  return Container(
    color: Colors.white,
    child: CustomPaint(
      painter: AxesPainter(
        xMin: (data['xMin'] as num?)?.toDouble() ?? -10,
        xMax: (data['xMax'] as num?)?.toDouble() ?? 10,
        yMin: (data['yMin'] as num?)?.toDouble() ?? -10,
        yMax: (data['yMax'] as num?)?.toDouble() ?? 10,
      ),
    ),
  );
}
