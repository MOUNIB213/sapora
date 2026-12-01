/// Tests for the board engine (phases 1–2): controller operations
/// (strokes, eraser, selection, group/ungroup, pages, backgrounds,
/// versions, overlays, autosave state) and BoardCanvas widget behavior
/// (drawing, erasing, tap/marquee selection, zoom controls, backgrounds).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/core/services/board_store.dart';
import 'package:smartboard_ai/features/board/board_canvas.dart';
import 'package:smartboard_ai/features/board/board_controller.dart';
import 'package:smartboard_ai/features/drawing/geometry.dart';

/// BoardStore that never touches disk: saves are no-ops, so unit tests
/// stay fast and hermetic.
class _NoopStore extends BoardStore {
  @override
  Future<void> saveBoard(BoardDocument doc) async {}

  @override
  void saveBoardDebounced(BoardDocument doc) {}
}

BoardController _controllerWithBoard() {
  final controller = BoardController(store: _NoopStore());
  controller.newBoardDocument('Test board');
  return controller;
}

StrokeElement _stroke(
  String id,
  List<Offset> points, {
  PenType pen = PenType.pen,
  int zIndex = 0,
}) {
  final bounds = strokeBounds(points) ?? Rect.zero;
  return StrokeElement(
    id: id,
    x: bounds.left,
    y: bounds.top,
    width: bounds.width,
    height: bounds.height,
    points: points,
    pen: pen,
    color: const Color(0xFF000000),
    strokeWidth: 3,
    opacity: 1,
    zIndex: zIndex,
  );
}

ShapeElement _rectShape(String id, double x, double y, double w, double h) =>
    ShapeElement(
      id: id,
      x: x,
      y: y,
      width: w,
      height: h,
      shapeKind: 'rect',
      strokeColor: 0xFF000000,
      strokeWidth: 2,
    );

void main() {
  group('BoardController strokes', () {
    test('addStroke puts normal strokes on top', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(_stroke('s1', [const Offset(0, 0), const Offset(10, 0)]));
      controller.addStroke(_stroke('s2', [const Offset(0, 10), const Offset(10, 10)]));
      expect(controller.elements[0].zIndex, 0);
      expect(controller.elements[1].zIndex, 1);
    });

    test('addStroke puts highlighters under everything', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(_stroke('s1', [const Offset(0, 0), const Offset(10, 0)]));
      controller.addStroke(
        _stroke(
          'h1',
          [const Offset(0, 10), const Offset(10, 10)],
          pen: PenType.highlighter,
        ),
      );
      final highlighter =
          controller.elements.firstWhere((e) => e.id == 'h1');
      expect(highlighter.zIndex, lessThan(0));
      expect(highlighter.zIndex, lessThan(controller.elements.first.zIndex));
    });

    test('eraseAt splits a stroke into remaining segments', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(
        _stroke('s1', [
          for (var x = 0; x <= 100; x += 10) Offset(x.toDouble(), 0),
        ]),
      );
      controller.beginEditSession();
      controller.eraseAt(const Offset(50, 0), radius: 12);
      expect(controller.elements.length, 2);
      expect(
        controller.elements.whereType<StrokeElement>().length,
        2,
      );
      // The two remaining segments do not cover the erased middle.
      final allPoints = controller.elements
          .whereType<StrokeElement>()
          .expand((s) => s.points);
      expect(allPoints.any((p) => (p.dx - 50).abs() < 5), isFalse);
    });

    test('eraseAt leaves non-stroke elements alone', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(_stroke('s1', [const Offset(0, 0), const Offset(10, 0)]));
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.beginEditSession();
      controller.eraseAt(const Offset(5, 0), radius: 100);
      expect(controller.elements.length, 1);
      expect(controller.elements.first.id, 'r1');
    });

    test('eraseAllStrokes removes strokes but keeps shapes', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(_stroke('s1', [const Offset(0, 0), const Offset(10, 0)]));
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.eraseAllStrokes();
      expect(controller.elements.length, 1);
      expect(controller.elements.first, isA<ShapeElement>());
    });

    test('eraseAllStrokes is undoable', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(_stroke('s1', [const Offset(0, 0), const Offset(10, 0)]));
      controller.eraseAllStrokes();
      expect(controller.elements, isEmpty);
      controller.undo();
      expect(controller.elements.length, 1);
    });
  });

  group('BoardController selection / clipboard / groups', () {
    test('copy/paste duplicates with an offset and new ids', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 10, 20, 50, 40));
      controller.select(['r1']);
      controller.copySelection();
      controller.paste();
      expect(controller.elements.length, 2);
      final pasted = controller.elements.last;
      expect(pasted.id, isNot('r1'));
      expect(pasted.x, 34);
      expect(pasted.y, 44);
      expect(controller.selectedIds, contains(pasted.id));
    });

    test('paste with an empty clipboard does nothing', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.paste();
      expect(controller.elements, isEmpty);
    });

    test('group/ungroup round trip restores the members', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.addElement(_rectShape('r2', 100, 0, 50, 50));
      final groupId = controller.group(['r1', 'r2']);
      expect(groupId, isNotNull);
      expect(controller.elements.length, 1);
      expect(controller.elements.first, isA<CustomElement>());
      expect(controller.elements.first.type, 'group');
      controller.ungroup(groupId!);
      expect(controller.elements.length, 2);
      expect(
        controller.elements.map((e) => e.id).toSet(),
        {'r1', 'r2'},
      );
    });

    test('group needs at least two elements', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      expect(controller.group(['r1']), isNull);
      expect(controller.elements.length, 1);
    });

    test('ungroup of a non-group does nothing', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.ungroup('r1');
      expect(controller.elements.length, 1);
    });

    test('toggleLock locks and unlocks', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.toggleLock(['r1']);
      expect(controller.elements.first.locked, isTrue);
      controller.toggleLock(['r1']);
      expect(controller.elements.first.locked, isFalse);
    });

    test('moveElements skips locked elements', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.addElement(_rectShape('r2', 100, 0, 50, 50));
      controller.toggleLock(['r1']);
      controller.moveElements(['r1', 'r2'], const Offset(10, 10));
      expect(controller.elements[0].x, 0);
      expect(controller.elements[1].x, 110);
    });

    test('moveElements moves group members with the group', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(_stroke('s1', [const Offset(0, 0), const Offset(10, 0)]));
      controller.addElement(_rectShape('r1', 20, 20, 50, 50));
      final groupId = controller.group(['s1', 'r1'])!;
      controller.moveElements([groupId], const Offset(100, 50));
      final group = controller.elements.first as CustomElement;
      expect(group.x, 100);
      expect(group.y, 50);
      final members = (group.data['members'] as List)
          .map((m) => BoardElement.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final movedStroke = members.whereType<StrokeElement>().first;
      expect(movedStroke.points.first, const Offset(100, 50));
      final movedRect = members.whereType<ShapeElement>().first;
      expect(movedRect.x, 120);
      expect(movedRect.y, 70);
    });

    test('selectAll / clearSelection / deleteSelection', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.addElement(_rectShape('r2', 100, 0, 50, 50));
      controller.selectAll();
      expect(controller.selectedIds.length, 2);
      controller.clearSelection();
      expect(controller.selectedIds, isEmpty);
      controller.selectAll();
      controller.deleteSelection();
      expect(controller.elements, isEmpty);
    });
  });

  group('BoardController pages', () {
    test('add / delete / duplicate page', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.newPage();
      expect(controller.currentBoard!.pages.length, 2);
      expect(controller.currentBoard!.currentPageIndex, 1);
      controller.goToPage(0);
      controller.duplicatePage(0);
      expect(controller.currentBoard!.pages.length, 3);
      expect(controller.currentBoard!.currentPageIndex, 1);
      // The duplicate has fresh element ids and the same content.
      final copy = controller.currentPage;
      expect(copy.elements.length, 1);
      expect(copy.elements.first.id, isNot('r1'));
      expect(copy.title, contains('(copy)'));
      controller.deletePage(1);
      expect(controller.currentBoard!.pages.length, 2);
    });

    test('cannot delete the last page', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.deletePage(0);
      expect(controller.currentBoard!.pages.length, 1);
    });

    test('reorderPage moves the page and keeps the current page', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.newPage(); // Page 2
      controller.newPage(); // Page 3
      controller.goToPage(2);
      controller.renamePage(0, 'First');
      controller.renamePage(1, 'Second');
      controller.renamePage(2, 'Third');
      controller.reorderPage(2, 0);
      final titles =
          controller.currentBoard!.pages.map((p) => p.title).toList();
      expect(titles, ['Third', 'First', 'Second']);
      expect(controller.currentBoard!.currentPageIndex, 0);
      expect(controller.currentPage.title, 'Third');
    });

    test('renamePage updates the title', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.renamePage(0, 'Notes');
      expect(controller.currentPage.title, 'Notes');
    });

    test('setBackground switches all six backgrounds', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      for (final type in BackgroundType.values) {
        controller.setBackground(type);
        expect(controller.currentPage.background, type);
      }
    });
  });

  group('BoardController page versions', () {
    test('save version then restore it', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.addPageVersion('before');
      expect(controller.currentPage.versions.length, 1);
      controller.addElement(_rectShape('r2', 100, 0, 50, 50));
      expect(controller.currentPage.elements.length, 2);
      final versionId = controller.currentPage.versions.first.id;
      controller.restorePageVersion(versionId);
      expect(controller.currentPage.elements.length, 1);
      expect(controller.currentPage.elements.first.id, 'r1');
      // The version list itself survives the restore.
      expect(controller.currentPage.versions.length, 1);
    });

    test('restoring an unknown version does nothing', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.restorePageVersion('nope');
      expect(controller.currentPage.elements.length, 1);
    });

    test('restore is undoable', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      controller.addPageVersion('v1');
      controller.addElement(_rectShape('r2', 100, 0, 50, 50));
      controller.restorePageVersion(
        controller.currentPage.versions.first.id,
      );
      expect(controller.currentPage.elements.length, 1);
      controller.undo();
      expect(controller.currentPage.elements.length, 2);
    });
  });

  group('BoardController overlays and autosave state', () {
    test('addOverlay / removeOverlay notify', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      var notified = false;
      controller.addListener(() => notified = true);
      Widget builder(BuildContext context) => const SizedBox.shrink();
      controller.addOverlay(builder);
      expect(controller.canvasOverlays.length, 1);
      expect(notified, isTrue);
      controller.removeOverlay(builder);
      expect(controller.canvasOverlays, isEmpty);
    });

    test('mutations mark unsaved changes; save() settles them', () async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 0, 0, 50, 50));
      expect(controller.hasUnsavedChanges, isTrue);
      expect(controller.lastSavedAt, isNull);
      await controller.save();
      expect(controller.hasUnsavedChanges, isFalse);
      expect(controller.lastSavedAt, isNotNull);
    });

    test('eraser settings update', () {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.setEraser(radius: 56, objectMode: true);
      expect(controller.eraserRadius, 56);
      expect(controller.objectEraserMode, isTrue);
    });
  });

  group('BoardCanvas widget', () {
    // InkRipple avoids the InkSparkle fragment shader
    // ('shaders/ink_sparkle.frag'), which is not bundled in flutter_tester
    // and throws when a button is tapped. A real build ships the shader.
    Widget wrap(BoardController controller) => MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(body: BoardCanvas(controller: controller)),
        );

    testWidgets('drawing with the pen commits a stroke', (tester) async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.setTool('pen');
      await tester.pumpWidget(wrap(controller));
      await tester.pump();

      final gesture =
          await tester.startGesture(const Offset(400, 300));
      await gesture.moveBy(const Offset(50, 0));
      await gesture.moveBy(const Offset(50, 0));
      await gesture.up();
      await tester.pump();

      expect(controller.elements.length, 1);
      final stroke = controller.elements.first as StrokeElement;
      expect(stroke.pen, PenType.pen);
      expect(stroke.points.first.dx, closeTo(400, 1));
      expect(stroke.points.first.dy, closeTo(300, 1));
      expect(stroke.points.last.dx, closeTo(500, 1));
    });

    testWidgets('smart pen converts a circle stroke to a shape',
        (tester) async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.setTool('smart');
      await tester.pumpWidget(wrap(controller));
      await tester.pump();

      // Trace a rough circle around (400, 300).
      final gesture =
          await tester.startGesture(const Offset(460, 300));
      for (var i = 1; i <= 24; i++) {
        final angle = 2 * 3.14159265 * i / 24;
        final target = Offset(
          400 + 60 * math.cos(angle),
          300 + 60 * math.sin(angle),
        );
        await gesture.moveTo(target);
      }
      await gesture.up();
      await tester.pump();

      expect(controller.elements.length, 1);
      expect(controller.elements.first, isA<ShapeElement>());
      expect(
        (controller.elements.first as ShapeElement).shapeKind,
        'circle',
      );
    });

    testWidgets('eraser drag splits a stroke', (tester) async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(
        _stroke('s1', [
          for (var x = 400; x <= 500; x += 10) Offset(x.toDouble(), 300),
        ]),
      );
      controller.setTool('eraser');
      await tester.pumpWidget(wrap(controller));
      await tester.pump();

      final gesture =
          await tester.startGesture(const Offset(450, 280));
      await gesture.moveBy(const Offset(0, 10));
      await gesture.moveBy(const Offset(0, 10));
      await gesture.moveBy(const Offset(0, 10));
      await gesture.moveBy(const Offset(0, 10));
      await gesture.up();
      await tester.pump();

      expect(controller.elements.whereType<StrokeElement>().length, 2);
    });

    testWidgets('tap selects a stroke (stroke-distance hit test)',
        (tester) async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(
        _stroke('s1', [const Offset(400, 300), const Offset(500, 300)]),
      );
      controller.setTool('select');
      await tester.pumpWidget(wrap(controller));
      await tester.pump();

      // Tap 8 px away from the line: inside the 12 px tolerance.
      await tester.tapAt(const Offset(450, 308));
      await tester.pump();
      expect(controller.selectedIds, contains('s1'));

      // Tap far away: clears the selection.
      await tester.tapAt(const Offset(100, 100));
      await tester.pump();
      expect(controller.selectedIds, isEmpty);
    });

    testWidgets('marquee drag selects only the enclosed elements',
        (tester) async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addStroke(
        _stroke('s1', [const Offset(400, 300), const Offset(500, 300)]),
      );
      controller.addStroke(
        _stroke('s2', [const Offset(400, 500), const Offset(500, 500)]),
      );
      controller.setTool('select');
      await tester.pumpWidget(wrap(controller));
      await tester.pump();

      final gesture =
          await tester.startGesture(const Offset(350, 250));
      await gesture.moveBy(const Offset(200, 100));
      await gesture.up();
      await tester.pump();

      expect(controller.selectedIds, contains('s1'));
      expect(controller.selectedIds, isNot(contains('s2')));
    });

    testWidgets('dragging a selected element moves it', (tester) async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      controller.addElement(_rectShape('r1', 400, 300, 50, 40));
      controller.setTool('select');
      await tester.pumpWidget(wrap(controller));
      await tester.pump();

      final gesture =
          await tester.startGesture(const Offset(425, 320));
      await gesture.moveBy(const Offset(20, 10));
      await gesture.up();
      await tester.pump();

      expect(controller.elements.first.x, closeTo(420, 1));
      expect(controller.elements.first.y, closeTo(310, 1));
      expect(controller.selectedIds, contains('r1'));
    });

    testWidgets('zoom controls change the scale and show the percent',
        (tester) async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller));
      await tester.pump();

      expect(find.text('100%'), findsOneWidget);
      await tester.tap(find.byTooltip('Zoom in'));
      await tester.pump();
      expect(controller.scale, closeTo(1.25, 0.01));
      expect(find.text('125%'), findsOneWidget);

      await tester.tap(find.byTooltip('Fit to screen'));
      await tester.pump();
      expect(controller.scale, closeTo(1 / 3, 0.01));

      await tester.tap(find.byTooltip('Reset zoom'));
      await tester.pump();
      expect(controller.scale, closeTo(1, 0.01));
    });

    testWidgets('all six backgrounds render', (tester) async {
      final controller = _controllerWithBoard();
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller));
      await tester.pump();
      for (final type in BackgroundType.values) {
        controller.setBackground(type);
        await tester.pump();
        expect(find.byType(BoardCanvas), findsOneWidget);
      }
    });
  });
}
