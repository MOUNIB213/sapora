import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/services/history_service.dart';

Map<String, dynamic> page(int n) => {
      'id': 'p1',
      'title': 'Page $n',
      'elements': [
        {'id': 'e$n', 'type': 'text', 'text': 'v$n'},
      ],
    };

void main() {
  group('HistoryService', () {
    test('undo/redo round-trip', () {
      final history = HistoryService();
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);

      history.push(page(1));
      history.push(page(2));
      expect(history.canUndo, isTrue);

      // Current state is v3; undo restores v2, then v1.
      final backTo2 = history.undo(page(3));
      expect(backTo2?['title'], 'Page 2');
      expect(history.canRedo, isTrue);

      final backTo1 = history.undo(page(2));
      expect(backTo1?['title'], 'Page 1');

      expect(history.undo(page(1)), isNull);

      final forwardTo2 = history.redo(page(1));
      expect(forwardTo2?['title'], 'Page 2');
      final forwardTo3 = history.redo(page(2));
      expect(forwardTo3?['title'], 'Page 3');
      expect(history.redo(page(3)), isNull);
    });

    test('new push clears redo stack', () {
      final history = HistoryService();
      history.push(page(1));
      history.push(page(2));
      history.undo(page(3));
      expect(history.canRedo, isTrue);
      history.push(page(9));
      expect(history.canRedo, isFalse);
      // The newest snapshot (page 9) is what undo restores now.
      expect(history.undo(page(10))?['title'], 'Page 9');
    });

    test('snapshots are deep copies', () {
      final history = HistoryService();
      final snapshot = page(1);
      history.push(snapshot);
      // Mutate the original after pushing; history must be unaffected.
      (snapshot['elements'] as List).clear();
      final restored = history.undo(page(2));
      expect((restored?['elements'] as List).length, 1);
    });

    test('max 100 snapshots are kept', () {
      final history = HistoryService();
      for (var i = 0; i < 120; i++) {
        history.push(page(i));
      }
      expect(history.undoCount, HistoryService.maxSnapshots);
    });

    test('clear empties both stacks', () {
      final history = HistoryService();
      history.push(page(1));
      history.undo(page(2));
      history.clear();
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
    });
  });
}
