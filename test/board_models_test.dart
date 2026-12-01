import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/models/board_models.dart';

void main() {
  group('BoardElement JSON round-trip', () {
    test('stroke element', () {
      final stroke = StrokeElement(
        id: 's1',
        points: const [Offset(10, 20), Offset(30, 40)],
        pressures: const [0.5, 0.8],
        pen: PenType.highlighter,
        color: const Color(0xFFFF0000),
        strokeWidth: 5,
        opacity: 0.7,
        x: 10,
        y: 20,
        width: 20,
        height: 20,
      );
      final restored =
          BoardElement.fromJson(stroke.toJson()) as StrokeElement;
      expect(restored.id, 's1');
      expect(restored.type, 'stroke');
      expect(restored.points, stroke.points);
      expect(restored.pressures, const [0.5, 0.8]);
      expect(restored.pen, PenType.highlighter);
      expect(restored.color.toARGB32(), 0xFFFF0000);
      expect(restored.strokeWidth, 5);
      expect(restored.opacity, 0.7);
      expect(restored.isEmpty, isFalse);
      expect(StrokeElement(id: 'e', points: const []).isEmpty, isTrue);
    });

    test('shape element', () {
      final shape = ShapeElement(
        id: 'sh1',
        shapeKind: 'polygon',
        fillColor: 0xFF00FF00,
        strokeColor: 0xFF0000FF,
        strokeWidth: 2.5,
        sides: 6,
        filled: true,
        x: 5,
        y: 6,
        width: 100,
        height: 80,
        rotation: 0.5,
        zIndex: 3,
        locked: true,
      );
      final restored = BoardElement.fromJson(shape.toJson()) as ShapeElement;
      expect(restored.shapeKind, 'polygon');
      expect(restored.fillColor, 0xFF00FF00);
      expect(restored.strokeColor, 0xFF0000FF);
      expect(restored.strokeWidth, 2.5);
      expect(restored.sides, 6);
      expect(restored.filled, isTrue);
      expect(restored.rotation, 0.5);
      expect(restored.zIndex, 3);
      expect(restored.locked, isTrue);
    });

    test('text element', () {
      final text = TextElement(
        id: 't1',
        text: 'مرحبا بالعالم',
        fontSize: 32,
        color: 0xFF123456,
        bold: true,
        italic: true,
        underline: true,
        align: 'center',
        fontFamily: 'Cairo',
        x: 0,
        y: 0,
        width: 300,
        height: 60,
      );
      final restored = BoardElement.fromJson(text.toJson()) as TextElement;
      expect(restored.text, 'مرحبا بالعالم');
      expect(restored.fontSize, 32);
      expect(restored.color, 0xFF123456);
      expect(restored.bold, isTrue);
      expect(restored.italic, isTrue);
      expect(restored.underline, isTrue);
      expect(restored.align, 'center');
      expect(restored.fontFamily, 'Cairo');
    });

    test('image element', () {
      final image = ImageElement(
        id: 'i1',
        imagePath: 'assets/photo.png',
        originalName: 'photo.png',
        x: 10,
        y: 10,
        width: 200,
        height: 150,
      );
      final restored = BoardElement.fromJson(image.toJson()) as ImageElement;
      expect(restored.imagePath, 'assets/photo.png');
      expect(restored.originalName, 'photo.png');
      expect(restored.width, 200);
    });

    test('custom element keeps kind and data', () {
      final custom = CustomElement(
        id: 'c1',
        type: 'table',
        data: {
          'rows': 3,
          'cols': 2,
          'cells': ['a', 'b'],
        },
      );
      final restored = BoardElement.fromJson(custom.toJson()) as CustomElement;
      expect(restored.type, 'table');
      expect(restored.data['rows'], 3);
      expect(restored.data['cells'], ['a', 'b']);
    });

    test('unknown type falls back to CustomElement', () {
      final restored = BoardElement.fromJson({
        'id': 'u1',
        'type': 'futureWidget',
        'x': 0,
        'y': 0,
        'width': 10,
        'height': 10,
        'rotation': 0,
        'zIndex': 0,
        'locked': false,
        'data': {'v': 1},
      });
      expect(restored, isA<CustomElement>());
      expect(restored.type, 'futureWidget');
    });

    test('copyWith overrides base fields', () {
      final stroke = StrokeElement(
        id: 's1',
        points: const [Offset(0, 0)],
      );
      final copy = stroke.copyWith(x: 9, locked: true);
      expect(copy.x, 9);
      expect(copy.locked, isTrue);
      expect(copy.id, 's1');
    });
  });

  group('BoardDocument / BoardPage round-trip', () {
    test('full document survives JSON', () {
      final doc = BoardDocument(
        id: 'b1',
        title: 'لوحة اختبار',
        folderId: 'f1',
        pages: [
          BoardPage(
            id: 'p1',
            title: 'Page 1',
            background: BackgroundType.grid,
            elements: [
              TextElement(id: 't1', text: 'hi'),
              StrokeElement(id: 's1', points: const [Offset(1, 2)]),
            ],
            versions: [
              PageVersion(
                id: 'v1',
                timestamp: DateTime.utc(2026, 1, 2),
                label: 'v1',
                pageJson: {'id': 'p1'},
              ),
            ],
          ),
        ],
        currentPageIndex: 0,
      );
      final restored = BoardDocument.fromJsonString(doc.toJsonString());
      expect(restored.id, 'b1');
      expect(restored.title, 'لوحة اختبار');
      expect(restored.folderId, 'f1');
      expect(restored.pages.length, 1);
      expect(restored.pages.first.background, BackgroundType.grid);
      expect(restored.pages.first.elements.length, 2);
      expect(restored.pages.first.elements.first, isA<TextElement>());
      expect(restored.pages.first.versions.length, 1);
      expect(restored.pages.first.versions.first.label, 'v1');
      expect(restored.currentPage.title, 'Page 1');
    });
  });
}
