/// Per-page undo/redo over page-JSON snapshots.
///
/// Pure Dart, no Flutter dependency, unit-testable.
/// A snapshot is the result of [BoardPage.toJson] — a deep copy is taken
/// on push so later mutation of the live page cannot corrupt history.
library;

import 'dart:convert';

class HistoryService {
  static const int maxSnapshots = 100;

  final List<Map<String, dynamic>> _undoStack = [];
  final List<Map<String, dynamic>> _redoStack = [];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  int get undoCount => _undoStack.length;
  int get redoCount => _redoStack.length;

  /// Pushes a snapshot of the page *before* a change is applied.
  /// Any new edit clears the redo stack.
  void push(Map<String, dynamic> pageJson) {
    _undoStack.add(_deepCopy(pageJson));
    if (_undoStack.length > maxSnapshots) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  /// Returns the snapshot to restore, or null when there is nothing to undo.
  /// Callers must pass the *current* page JSON so redo can restore it.
  Map<String, dynamic>? undo(Map<String, dynamic> currentPageJson) {
    if (_undoStack.isEmpty) return null;
    _redoStack.add(_deepCopy(currentPageJson));
    return _deepCopy(_undoStack.removeLast());
  }

  /// Returns the snapshot to restore, or null when there is nothing to redo.
  Map<String, dynamic>? redo(Map<String, dynamic> currentPageJson) {
    if (_redoStack.isEmpty) return null;
    _undoStack.add(_deepCopy(currentPageJson));
    return _deepCopy(_redoStack.removeLast());
  }

  void clear() {
    _undoStack.clear();
    _redoStack.clear();
  }

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> json) =>
      jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
}
