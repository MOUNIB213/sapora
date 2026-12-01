/// BoardController: the single source of truth for the open board.
///
/// Holds the current document/page, the selection, the active tool and
/// pen settings, and the canvas viewport (scale/pan). All mutations go
/// through here so undo/redo and autosave stay consistent.
///
/// Works with an empty / no-board state: [currentPage] falls back to a
/// transient empty page and mutating methods no-op when no board is open.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';
import '../../core/services/history_service.dart';
import '../drawing/geometry.dart';

const _uuid = Uuid();

class BoardController extends ChangeNotifier {
  BoardController({BoardStore? store, HistoryService? history})
      : _store = store ?? BoardStore(),
        _history = history ?? HistoryService();

  final BoardStore _store;
  final HistoryService _history;

  BoardDocument? _currentBoard;

  /// The open board, or null when none is open.
  BoardDocument? get currentBoard => _currentBoard;

  /// The current page; a transient empty page when no board is open.
  BoardPage get currentPage {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) {
      return BoardPage(id: 'empty', title: '');
    }
    return board.currentPage;
  }

  List<BoardElement> get elements => currentPage.elements;

  final Set<String> _selectedIds = {};
  Set<String> get selectedIds => Set.unmodifiable(_selectedIds);

  String? activeToolId;
  PenType currentPen = PenType.pen;
  Color currentColor = Colors.black;
  double currentWidth = 3;
  double currentOpacity = 1;

  /// Canvas viewport (mirrored into the InteractiveViewer controller).
  double scale = 1;
  Offset panOffset = Offset.zero;

  bool get canUndo => _history.canUndo;
  bool get canRedo => _history.canRedo;

  bool _isSaving = false;
  bool get isSaving => _isSaving;

  // --- Canvas overlays (drawing phase) ------------------------------------
  //
  // Later features (ruler, laser, spotlight) render into the canvas
  // through these builders. Each builder is called with the screen
  // context and must position itself (e.g. with Positioned).
  final List<Widget Function(BuildContext)> canvasOverlays = [];

  void addOverlay(Widget Function(BuildContext) builder) {
    canvasOverlays.add(builder);
    notifyListeners();
  }

  void removeOverlay(Widget Function(BuildContext) builder) {
    canvasOverlays.remove(builder);
    notifyListeners();
  }

  // --- Autosave state ------------------------------------------------------
  //
  // [_dirty] is set on every mutation and cleared ~600 ms later, once the
  // store's 300 ms debounced write has landed. [lastSavedAt] is the time
  // of the last settled save (debounced or explicit).
  DateTime? lastSavedAt;
  bool _dirty = false;
  bool get hasUnsavedChanges => _dirty;

  Timer? _autosaveTimer;
  bool _disposed = false;

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _disposed = true;
    super.dispose();
  }

  // --- Eraser state (drawing phase) ----------------------------------------

  /// Eraser radius in board coordinates.
  double eraserRadius = 24;

  /// When true, tapping an element deletes the whole element instead of
  /// partially erasing strokes.
  bool objectEraserMode = false;

  void setEraser({double? radius, bool? objectMode}) {
    if (radius != null) eraserRadius = radius;
    if (objectMode != null) objectEraserMode = objectMode;
    notifyListeners();
  }

  /// Elements currently selected, in page order.
  List<BoardElement> get selectedElements =>
      elements.where((e) => _selectedIds.contains(e.id)).toList();

  bool get hasSelection => _selectedIds.isNotEmpty;

  // --- Board lifecycle -----------------------------------------------------

  void openBoard(BoardDocument doc) {
    _currentBoard = doc;
    _selectedIds.clear();
    _history.clear();
    activeToolId = 'select';
    notifyListeners();
  }

  BoardDocument newBoardDocument(String title, {BoardTemplate template = BoardTemplate.blank}) {
    final now = DateTime.now();
    final background = switch (template) {
      BoardTemplate.blank => BackgroundType.white,
      BoardTemplate.grid => BackgroundType.grid,
      BoardTemplate.lines => BackgroundType.lines,
      BoardTemplate.dots => BackgroundType.dots,
    };
    final doc = BoardDocument(
      id: _uuid.v4(),
      title: title.trim().isEmpty ? 'Untitled board' : title.trim(),
      pages: [
        BoardPage(id: _uuid.v4(), title: 'Page 1', background: background),
      ],
      createdAt: now,
      updatedAt: now,
    );
    openBoard(doc);
    return doc;
  }

  void closeBoard() {
    _currentBoard = null;
    _selectedIds.clear();
    _history.clear();
    notifyListeners();
  }

  // --- Pages ---------------------------------------------------------------

  void newPage() {
    final board = _currentBoard;
    if (board == null) return;
    _pushHistory();
    board.pages.add(
      BoardPage(
        id: _uuid.v4(),
        title: 'Page ${board.pages.length + 1}',
        background: currentPage.background,
      ),
    );
    board.currentPageIndex = board.pages.length - 1;
    _selectedIds.clear();
    _touch();
  }

  void goToPage(int index) {
    final board = _currentBoard;
    if (board == null || index < 0 || index >= board.pages.length) return;
    board.currentPageIndex = index;
    _selectedIds.clear();
    notifyListeners();
  }

  void deletePage(int index) {
    final board = _currentBoard;
    if (board == null || board.pages.length <= 1) return;
    if (index < 0 || index >= board.pages.length) return;
    _pushHistory();
    board.pages.removeAt(index);
    if (board.currentPageIndex >= board.pages.length) {
      board.currentPageIndex = board.pages.length - 1;
    }
    _selectedIds.clear();
    _touch();
  }

  void renamePage(int index, String title) {
    final board = _currentBoard;
    if (board == null || index < 0 || index >= board.pages.length) return;
    board.pages[index].title = title;
    _touch();
  }

  /// Duplicates page [index] (deep copy: every element — including group
  /// members — gets a fresh id) and switches to the copy.
  void duplicatePage(int index) {
    final board = _currentBoard;
    if (board == null || index < 0 || index >= board.pages.length) return;
    _pushHistory();
    final source = board.pages[index];
    final json =
        jsonDecode(jsonEncode(source.toJson())) as Map<String, dynamic>;
    final mapping = <String, String>{};
    void collectIds(dynamic node) {
      if (node is Map) {
        if (node['id'] is String) {
          mapping[node['id'] as String] = _uuid.v4();
        }
        node.values.forEach(collectIds);
      } else if (node is List) {
        node.forEach(collectIds);
      }
    }

    collectIds(json['elements']);
    final remapped = _remapIds(json, mapping) as Map<String, dynamic>;
    final copy = BoardPage.fromJson(remapped).copyWith(
      id: _uuid.v4(),
      title: '${source.title} (copy)',
      versions: <PageVersion>[],
    );
    board.pages.insert(index + 1, copy);
    board.currentPageIndex = index + 1;
    _selectedIds.clear();
    _touch();
  }

  /// Re-assigns every 'id' value in [json] (including group 'memberIds'
  /// entries) through [mapping].
  static dynamic _remapIds(dynamic json, Map<String, String> mapping) {
    if (json is Map<String, dynamic>) {
      final out = <String, dynamic>{};
      for (final entry in json.entries) {
        if (entry.key == 'id' &&
            entry.value is String &&
            mapping.containsKey(entry.value)) {
          out[entry.key] = mapping[entry.value];
        } else if (entry.key == 'memberIds' && entry.value is List) {
          out[entry.key] = (entry.value as List)
              .map((id) => mapping[id] ?? id)
              .toList();
        } else {
          out[entry.key] = _remapIds(entry.value, mapping);
        }
      }
      return out;
    }
    if (json is List) {
      return json.map((v) => _remapIds(v, mapping)).toList();
    }
    return json;
  }

  /// Moves the page at [oldIndex] to [newIndex], keeping the current
  /// page selection on the same page.
  void reorderPage(int oldIndex, int newIndex) {
    final board = _currentBoard;
    if (board == null ||
        oldIndex < 0 ||
        oldIndex >= board.pages.length ||
        newIndex < 0 ||
        newIndex >= board.pages.length ||
        oldIndex == newIndex) {
      return;
    }
    _pushHistory();
    final page = board.pages.removeAt(oldIndex);
    board.pages.insert(newIndex, page);
    final current = board.currentPageIndex;
    if (current == oldIndex) {
      board.currentPageIndex = newIndex;
    } else if (oldIndex < current && newIndex >= current) {
      board.currentPageIndex = current - 1;
    } else if (oldIndex > current && newIndex <= current) {
      board.currentPageIndex = current + 1;
    }
    _touch();
  }

  /// Restores a manual page version: replaces the current page's elements
  /// (and background/title) with the snapshot, keeping the current
  /// version list so later versions stay restorable. Undoable.
  void restorePageVersion(String versionId) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    final page = currentPage;
    PageVersion? version;
    for (final v in page.versions) {
      if (v.id == versionId) version = v;
    }
    if (version == null) return;
    _pushHistory();
    final restored = BoardPage.fromJson(version.pageJson);
    board.pages[board.currentPageIndex] =
        restored.copyWith(versions: page.versions);
    _selectedIds.clear();
    _touch();
  }

  void setBackground(BackgroundType type) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    _pushHistory();
    currentPage.background = type;
    _touch();
  }

  void addPageVersion(String label) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    final page = currentPage;
    page.versions.add(
      PageVersion(
        id: _uuid.v4(),
        timestamp: DateTime.now(),
        label: label,
        pageJson: page.toJson(),
      ),
    );
    _touch();
  }

  // --- Elements ------------------------------------------------------------

  void addElement(BoardElement element) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    _pushHistory();
    final el = element.copyWith(
      zIndex: elements.isEmpty
          ? 0
          : elements.map((e) => e.zIndex).reduce((a, b) => a > b ? a : b) + 1,
    );
    currentPage.elements.add(el);
    _touch();
  }

  void removeElements(List<String> ids) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    _pushHistory();
    currentPage.elements.removeWhere((e) => ids.contains(e.id));
    _selectedIds.removeAll(ids);
    _touch();
  }

  void updateElement(BoardElement element) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    final index = currentPage.elements.indexWhere((e) => e.id == element.id);
    if (index < 0) return;
    currentPage.elements[index] = element;
    _touch(notify: true, pushHistory: false);
  }

  /// Like [updateElement] but records an undo step first — use for discrete
  /// edits (move/resize end, property change), not for live drags.
  void updateElementWithHistory(BoardElement element) {
    _pushHistory();
    updateElement(element);
  }

  /// Adds a stroke, honouring the highlighter z-rule: highlighters go
  /// *under* every other element (lowest zIndex), all other strokes go
  /// on top (highest zIndex + 1).
  void addStroke(StrokeElement element) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    _pushHistory();
    final z = element.pen == PenType.highlighter
        ? (elements.isEmpty
            ? 0
            : elements.map((e) => e.zIndex).reduce(math.min) - 1)
        : (elements.isEmpty
            ? 0
            : elements.map((e) => e.zIndex).reduce(math.max) + 1);
    currentPage.elements.add(element.copyWith(zIndex: z));
    _touch();
  }

  /// Pushes one undo snapshot for a continuous edit session (erase drag,
  /// move drag, resize drag). Call once at drag start; the per-move
  /// mutations then use the no-history path.
  void beginEditSession() => _pushHistory();

  /// Partial-erase step: removes the points of every stroke within
  /// [radius] of [point], splitting strokes into the remaining segments.
  /// No history push — call [beginEditSession] once before a drag.
  /// Non-stroke elements are untouched.
  void eraseAt(Offset point, {double? radius}) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    final r = radius ?? eraserRadius;
    var changed = false;
    final next = <BoardElement>[];
    for (final el in currentPage.elements) {
      if (el is! StrokeElement) {
        next.add(el);
        continue;
      }
      final segments = eraseStrokeSegments(el.points, point, r);
      final untouched =
          segments.length == 1 && segments.first.length == el.points.length;
      if (untouched) {
        next.add(el);
        continue;
      }
      changed = true;
      for (final segment in segments) {
        final bounds = strokeBounds(segment);
        next.add(
          el.copyWith(
            id: _uuid.v4(),
            points: segment,
            x: bounds?.left ?? el.x,
            y: bounds?.top ?? el.y,
            width: bounds?.width ?? 0,
            height: bounds?.height ?? 0,
          ),
        );
      }
    }
    if (!changed) return;
    currentPage.elements
      ..clear()
      ..addAll(next);
    _touch();
  }

  /// Deletes every stroke on the current page (shapes/text/images stay).
  /// Undoable via the history snapshot taken first.
  void eraseAllStrokes() {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    final removedIds =
        elements.whereType<StrokeElement>().map((e) => e.id).toList();
    if (removedIds.isEmpty) return;
    _pushHistory();
    currentPage.elements.removeWhere((e) => e is StrokeElement);
    _selectedIds.removeAll(removedIds);
    _touch();
  }

  /// Moves [ids] by [delta] in board coordinates (no history push —
  /// pair with [beginEditSession] at drag start). Locked elements are
  /// skipped. Group members move with the group: stroke points and
  /// member positions inside the group are offset too.
  void moveElements(List<String> ids, Offset delta) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty || delta == Offset.zero) {
      return;
    }
    var changed = false;
    for (var i = 0; i < currentPage.elements.length; i++) {
      final el = currentPage.elements[i];
      if (!ids.contains(el.id) || el.locked) continue;
      currentPage.elements[i] = _movedElement(el, delta);
      changed = true;
    }
    if (changed) _touch();
  }

  BoardElement _movedElement(BoardElement el, Offset delta) {
    if (el is CustomElement && el.type == 'group') {
      final members = ((el.data['members'] as List?) ?? const [])
          .whereType<Map>()
          .map((rawMember) {
        final member = Map<String, dynamic>.from(rawMember);
        if (member['type'] == 'stroke') {
          final points = ((member['points'] as List?) ?? const [])
              .whereType<Map>()
              .map(
                (p) => {
                  'x': ((p['x'] as num?)?.toDouble() ?? 0) + delta.dx,
                  'y': ((p['y'] as num?)?.toDouble() ?? 0) + delta.dy,
                },
              )
              .toList();
          member['points'] = points;
          member['x'] = ((member['x'] as num?)?.toDouble() ?? 0) + delta.dx;
          member['y'] = ((member['y'] as num?)?.toDouble() ?? 0) + delta.dy;
        } else {
          member['x'] = ((member['x'] as num?)?.toDouble() ?? 0) + delta.dx;
          member['y'] = ((member['y'] as num?)?.toDouble() ?? 0) + delta.dy;
        }
        return member;
      }).toList();
      return el.copyWith(
        x: el.x + delta.dx,
        y: el.y + delta.dy,
        data: {...el.data, 'members': members},
      );
    }
    if (el is StrokeElement) {
      return el.copyWith(
        points: el.points.map((p) => p + delta).toList(),
        x: el.x + delta.dx,
        y: el.y + delta.dy,
      );
    }
    return el.copyWith(x: el.x + delta.dx, y: el.y + delta.dy);
  }

  // --- Selection / clipboard -----------------------------------------------

  void select(List<String> ids) {
    _selectedIds
      ..clear()
      ..addAll(ids.where((id) => elements.any((e) => e.id == id)));
    notifyListeners();
  }

  void clearSelection() {
    if (_selectedIds.isEmpty) return;
    _selectedIds.clear();
    notifyListeners();
  }

  void selectAll() {
    _selectedIds
      ..clear()
      ..addAll(elements.map((e) => e.id));
    notifyListeners();
  }

  List<BoardElement> _clipboard = [];

  void copySelection() {
    _clipboard = elements
        .where((e) => _selectedIds.contains(e.id))
        .map((e) => BoardElement.fromJson(e.toJson()))
        .toList();
  }

  void paste() {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty || _clipboard.isEmpty) return;
    _pushHistory();
    final pasted = _clipboard
        .map(
          (e) => BoardElement.fromJson(e.toJson()).copyWith(
                id: _uuid.v4(),
                x: e.x + 24,
                y: e.y + 24,
              ),
        )
        .toList();
    currentPage.elements.addAll(pasted);
    _selectedIds
      ..clear()
      ..addAll(pasted.map((e) => e.id));
    _touch();
  }

  void deleteSelection() {
    if (_selectedIds.isEmpty) return;
    removeElements(_selectedIds.toList());
  }

  void toggleLock(List<String> ids) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    _pushHistory();
    for (var i = 0; i < currentPage.elements.length; i++) {
      final el = currentPage.elements[i];
      if (ids.contains(el.id)) {
        currentPage.elements[i] = el.copyWith(locked: !el.locked);
      }
    }
    _touch();
  }

  /// Groups elements by wrapping them in a CustomElement of type 'group'
  /// whose data holds the member ids. Returns the group id, or null.
  String? group(List<String> ids) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return null;
    final members =
        elements.where((e) => ids.contains(e.id)).toList();
    if (members.length < 2) return null;
    _pushHistory();
    final groupId = _uuid.v4();
    final minX = members.map((e) => e.x).reduce((a, b) => a < b ? a : b);
    final minY = members.map((e) => e.y).reduce((a, b) => a < b ? a : b);
    final maxX = members
        .map((e) => e.x + e.width)
        .reduce((a, b) => a > b ? a : b);
    final maxY = members
        .map((e) => e.y + e.height)
        .reduce((a, b) => a > b ? a : b);
    currentPage.elements.removeWhere((e) => ids.contains(e.id));
    final groupEl = CustomElement(
      id: groupId,
      type: 'group',
      x: minX,
      y: minY,
      width: maxX - minX,
      height: maxY - minY,
      data: {
        'memberIds': members.map((e) => e.id).toList(),
        'members': members.map((e) => e.toJson()).toList(),
      },
    );
    currentPage.elements.add(groupEl);
    _selectedIds
      ..clear()
      ..add(groupId);
    _touch();
    return groupId;
  }

  /// Restores the members of a group created by [group].
  void ungroup(String groupId) {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    final index =
        currentPage.elements.indexWhere((e) => e.id == groupId);
    if (index < 0) return;
    final el = currentPage.elements[index];
    if (el is! CustomElement || el.type != 'group') return;
    final rawMembers = (el.data['members'] as List?) ?? const [];
    final members = rawMembers
        .whereType<Map>()
        .map((m) => BoardElement.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    if (members.isEmpty) return;
    _pushHistory();
    currentPage.elements.removeAt(index);
    currentPage.elements.addAll(members);
    _selectedIds
      ..clear()
      ..addAll(members.map((e) => e.id));
    _touch();
  }

  // --- Undo / redo ---------------------------------------------------------

  void _pushHistory() {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    _history.push(currentPage.toJson());
  }

  void undo() {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    final snapshot = _history.undo(currentPage.toJson());
    if (snapshot == null) return;
    _restorePage(snapshot);
  }

  void redo() {
    final board = _currentBoard;
    if (board == null || board.pages.isEmpty) return;
    final snapshot = _history.redo(currentPage.toJson());
    if (snapshot == null) return;
    _restorePage(snapshot);
  }

  void _restorePage(Map<String, dynamic> pageJson) {
    final board = _currentBoard;
    if (board == null) return;
    final restored = BoardPage.fromJson(pageJson);
    board.pages[board.currentPageIndex] = restored;
    _selectedIds.clear();
    _touch();
  }

  // --- Tools / pen ---------------------------------------------------------

  void setTool(String id) {
    activeToolId = id;
    notifyListeners();
  }

  void setPen({
    PenType? pen,
    Color? color,
    double? width,
    double? opacity,
  }) {
    if (pen != null) currentPen = pen;
    if (color != null) currentColor = color;
    if (width != null) currentWidth = width;
    if (opacity != null) currentOpacity = opacity;
    notifyListeners();
  }

  void setViewport({double? scale, Offset? panOffset}) {
    if (scale != null) this.scale = scale;
    if (panOffset != null) this.panOffset = panOffset;
  }

  // --- Persistence ---------------------------------------------------------

  /// Saves now (awaits the write). Sets [isSaving] while writing.
  Future<void> save() async {
    final board = _currentBoard;
    if (board == null) return;
    _isSaving = true;
    notifyListeners();
    try {
      await _store.saveBoard(board);
      _autosaveTimer?.cancel();
      _dirty = false;
      lastSavedAt = DateTime.now();
    } finally {
      _isSaving = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Debounced autosave (300 ms) via [BoardStore.saveBoardDebounced].
  void saveDebounced() {
    final board = _currentBoard;
    if (board == null) return;
    _store.saveBoardDebounced(board);
  }

  void _touch({bool notify = true, bool pushHistory = false}) {
    final board = _currentBoard;
    if (board != null) {
      board.updatedAt = DateTime.now();
      currentPage.updatedAt = DateTime.now();
    }
    saveDebounced();
    _dirty = true;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 600), () {
      if (_disposed) return;
      _dirty = false;
      lastSavedAt = DateTime.now();
      notifyListeners();
    });
    if (notify) notifyListeners();
  }
}
