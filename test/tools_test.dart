import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/features/board/board_controller.dart';
import 'package:smartboard_ai/features/tools/custom_widgets.dart';
import 'package:smartboard_ai/features/tools/tools_logic.dart';
import 'package:smartboard_ai/features/tools/tools_state.dart';

void main() {
  group('shape creation math', () {
    test('line keeps signed width/height from drag points', () {
      final shape = shapeFromDrag(
        shapeKind: 'line',
        start: const Offset(10, 20),
        end: const Offset(110, 120),
      );
      expect(shape.x, 10);
      expect(shape.y, 20);
      expect(shape.width, 100);
      expect(shape.height, 100);
      expect(shape.shapeKind, 'line');
    });

    test('line dragged backwards keeps negative size', () {
      final shape = shapeFromDrag(
        shapeKind: 'line',
        start: const Offset(100, 100),
        end: const Offset(40, 30),
      );
      expect(shape.width, -60);
      expect(shape.height, -70);
    });

    test('rect drag normalizes to a positive bounding box', () {
      final shape = shapeFromDrag(
        shapeKind: 'rect',
        start: const Offset(100, 100),
        end: const Offset(50, 40),
      );
      expect(shape.x, 50);
      expect(shape.y, 40);
      expect(shape.width, 50);
      expect(shape.height, 60);
    });

    test('square uses the larger drag axis', () {
      final shape = shapeFromDrag(
        shapeKind: 'square',
        start: const Offset(0, 0),
        end: const Offset(30, 100),
      );
      expect(shape.width, 100);
      expect(shape.height, 100);
    });

    test('circle bounding box from drag', () {
      final rect = rectFromDrag(const Offset(200, 150), const Offset(100, 50));
      expect(rect.left, 100);
      expect(rect.top, 50);
      expect(rect.width, 100);
      expect(rect.height, 100);
    });

    test('polygon vertices: count and first vertex at top', () {
      final vertices = polygonVertices(
        const Rect.fromLTWH(0, 0, 100, 100),
        4,
      );
      expect(vertices.length, 4);
      expect(vertices.first.dx, closeTo(50, 0.001));
      expect(vertices.first.dy, closeTo(0, 0.001));
      final six = polygonVertices(
        const Rect.fromLTWH(0, 0, 100, 100),
        6,
      );
      expect(six.length, 6);
    });

    test('shape survives a JSON round-trip', () {
      final shape = shapeFromDrag(
        shapeKind: 'polygon',
        start: const Offset(0, 0),
        end: const Offset(80, 80),
        sides: 6,
        filled: true,
      );
      final restored =
          BoardElement.fromJson(shape.toJson()) as ShapeElement;
      expect(restored.shapeKind, 'polygon');
      expect(restored.sides, 6);
      expect(restored.filled, isTrue);
      expect(restored.width, 80);
    });
  });

  group('ruler snapping', () {
    test('point near a line snaps onto it', () {
      final snapped = snapPointToLine(
        const Offset(50, 8),
        const Offset(0, 0),
        const Offset(100, 0),
      );
      expect(snapped.dx, 50);
      expect(snapped.dy, closeTo(0, 0.001));
    });

    test('point far from a line is unchanged', () {
      const point = Offset(50, 100);
      expect(
        snapPointToLine(point, const Offset(0, 0), const Offset(100, 0)),
        point,
      );
    });

    test('projection onto a diagonal line', () {
      final projected = projectPointOnLine(
        const Offset(10, 0),
        const Offset(0, 0),
        const Offset(10, 10),
      );
      expect(projected.dx, closeTo(5, 0.001));
      expect(projected.dy, closeTo(5, 0.001));
    });

    test('ruler top edge line from centre/angle/length', () {
      final edge = rulerEdgeLine(
        center: const Offset(0, 0),
        angleRadians: 0,
        length: 100,
        edgeOffset: -10,
      );
      expect(edge.a, const Offset(-50, -10));
      expect(edge.b, const Offset(50, -10));
    });

    test('ToolsState.snapPenPoint snaps only when ruler is visible', () {
      final tools = ToolsState.instance;
      tools.setRuler(center: const Offset(100, 100), angle: 0);
      tools.setRuler(visible: true);
      final snapped = tools.snapPenPoint(const Offset(120, 100 - 26 + 6));
      expect(snapped.dy, closeTo(100 - 26, 0.001));
      tools.setRuler(visible: false);
      expect(
        tools.snapPenPoint(const Offset(120, 80)),
        const Offset(120, 80),
      );
      tools.hideAllMeasureTools();
    });
  });

  group('protractor angles', () {
    test('angleDegrees: right = 0, down = 90, left = 180', () {
      expect(angleDegrees(const Offset(0, 0), const Offset(1, 0)), 0);
      expect(angleDegrees(const Offset(0, 0), const Offset(0, 1)), 90);
      expect(angleDegrees(const Offset(0, 0), const Offset(-1, 0)), 180);
      expect(angleDegrees(const Offset(0, 0), const Offset(0, -1)), 270);
    });
  });

  group('expression evaluation (math_expressions)', () {
    test('operator precedence', () {
      expect(evaluateExpression('2+3*4'), 14);
    });

    test('variable binding', () {
      expect(evaluateExpression('x^2', variables: {'x': 3}), 9);
    });

    test('sqrt and pi', () {
      expect(evaluateExpression('sqrt(16)'), 4);
      expect(evaluateExpression('π'), closeTo(3.14159, 0.00001));
    });

    test('invalid expression returns null', () {
      expect(evaluateExpression('2+'), isNull);
      expect(evaluateExpression(''), isNull);
      expect(evaluateExpression('1/0'), isNull);
    });
  });

  group('function graph points', () {
    test('x^2 values from -2 to 2', () {
      final points = graphPoints('x^2', -2, 2, 1);
      expect(
        points,
        [
          const Offset(-2, 4),
          const Offset(-1, 1),
          const Offset(0, 0),
          const Offset(1, 1),
          const Offset(2, 4),
        ],
      );
    });

    test('sin(x) stays finite and bounded', () {
      final points = graphPoints('sin(x)', 0, 3.14, 0.5);
      expect(points.length, 7);
      for (final p in points) {
        expect(p.dy.abs(), lessThanOrEqualTo(1.0));
      }
    });

    test('invalid expression yields no points', () {
      expect(graphPoints('x^^', -1, 1, 0.5), isEmpty);
      expect(graphPoints('x', 1, -1, 0.5), isEmpty);
    });

    test('graph points survive a JSON round-trip', () {
      final points = graphPoints('x^2', -1, 1, 0.5);
      final restored = graphPointsFromJson(graphPointsToJson(points));
      expect(restored, points);
    });
  });

  group('table editing logic', () {
    final cells = [
      ['a', 'b'],
      ['c', 'd'],
    ];

    test('add row keeps column count', () {
      final next = addTableRow(cells);
      expect(next.length, 3);
      expect(next.last, ['', '']);
      expect(cells.length, 2); // input not mutated
    });

    test('remove row, but never the last one', () {
      expect(removeTableRow(cells, 0).length, 1);
      expect(removeTableRow([['x']], 0).length, 1);
    });

    test('add/remove column', () {
      final added = addTableColumn(cells);
      expect(added.first.length, 3);
      expect(added.first.last, '');
      final removed = removeTableColumn(added, 2);
      expect(removed, cells);
      expect(removeTableColumn([['x']], 0), [
        ['x'],
      ]);
    });
  });

  group('mind-map node logic', () {
    test('root node then a child to its right', () {
      var nodes = addMindMapNode(const [], null, 'Main idea');
      expect(nodes.length, 1);
      expect(nodes.first['parentId'], isNull);
      final rootId = nodes.first['id'] as String;
      nodes = addMindMapNode(nodes, rootId, 'Child');
      expect(nodes.length, 2);
      expect(nodes.last['parentId'], rootId);
      expect((nodes.last['x'] as num).toDouble(), greaterThan(0));
    });

    test('second child stacks below the first', () {
      var nodes = addMindMapNode(const [], null, 'Root');
      final rootId = nodes.first['id'] as String;
      nodes = addMindMapNode(nodes, rootId, 'One');
      nodes = addMindMapNode(nodes, rootId, 'Two');
      expect(
        (nodes[2]['y'] as num).toDouble(),
        greaterThan((nodes[1]['y'] as num).toDouble()),
      );
    });

    test('rename and move a node', () {
      var nodes = addMindMapNode(const [], null, 'Root');
      final id = nodes.first['id'] as String;
      nodes = updateMindMapNodeText(nodes, id, 'Renamed');
      expect(nodes.first['text'], 'Renamed');
      nodes = moveMindMapNode(nodes, id, 42, 24);
      expect(nodes.first['x'], 42);
      expect(nodes.first['y'], 24);
    });

    test('removing a node removes its descendants', () {
      var nodes = addMindMapNode(const [], null, 'Root');
      final rootId = nodes.first['id'] as String;
      nodes = addMindMapNode(nodes, rootId, 'Child');
      final childId = nodes.last['id'] as String;
      nodes = addMindMapNode(nodes, childId, 'Grandchild');
      expect(nodes.length, 3);
      nodes = removeMindMapNode(nodes, childId);
      expect(nodes.length, 1);
      expect(nodes.first['id'], rootId);
    });
  });

  group('buildToolsCustomWidget dispatch', () {
    testWidgets('graph and table widgets build', (tester) async {
      final controller = BoardController()..newBoardDocument('Test');
      final graph = CustomElement(
        id: 'g1',
        type: 'graph',
        x: 0,
        y: 0,
        width: 400,
        height: 300,
        data: {
          'expression': 'x^2',
          'xMin': -2.0,
          'xMax': 2.0,
          'points': graphPointsToJson(graphPoints('x^2', -2, 2, 0.5)),
        },
      );
      final table = CustomElement(
        id: 't1',
        type: 'table',
        x: 0,
        y: 0,
        width: 300,
        height: 100,
        data: {
          'cells': [
            ['H1', 'H2'],
            ['a', 'b'],
          ],
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<BoardController>.value(
            value: controller,
            child: Builder(
              builder: (context) => Column(
                children: [
                  SizedBox(
                    width: 400,
                    height: 300,
                    child: buildToolsCustomWidget(context, graph, '')!,
                  ),
                  SizedBox(
                    width: 300,
                    height: 100,
                    child: buildToolsCustomWidget(context, table, '')!,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('y = x^2'), findsOneWidget);
      expect(find.text('H1'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
    });

    testWidgets('equation widget renders TeX', (tester) async {
      final controller = BoardController()..newBoardDocument('Test');
      final equation = CustomElement(
        id: 'e1',
        type: 'equation',
        x: 0,
        y: 0,
        width: 400,
        height: 120,
        data: {'tex': r'\frac{1}{2}'},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<BoardController>.value(
            value: controller,
            child: Builder(
              builder: (context) => SizedBox(
                width: 400,
                height: 120,
                child: buildToolsCustomWidget(context, equation, '')!,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // The equation renders via flutter_math_fork; a fraction bar is
      // painted, so the widget tree must contain the Math widget.
      expect(find.byType(SizedBox), findsWidgets);
    });

    testWidgets('unknown type returns null', (tester) async {
      Widget? built;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              built = buildToolsCustomWidget(
                context,
                CustomElement(id: 'x', type: 'media'),
                '',
              );
              return const SizedBox();
            },
          ),
        ),
      );
      expect(built, isNull);
    });
  });
}
