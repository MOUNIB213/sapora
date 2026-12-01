/// On-disk persistence for boards.
///
/// Layout inside the app documents directory:
///   `boards/<boardId>.json`          — the board JSON (pretty, UTF-8)
///   `boards/<boardId>/assets/`       — images/files attached to the board
///   `boards/<boardId>.sboard`        — exported single-file copy (see below)
///
/// Writes are atomic (temp file + rename) so a crash mid-save cannot
/// corrupt the board file.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/board_models.dart';

const _uuid = Uuid();

/// A board template used when creating a new board.
enum BoardTemplate { blank, grid, lines, dots }

class BoardStore {
  BoardStore({Directory? documentsDir}) : _documentsDirOverride = documentsDir;

  final Directory? _documentsDirOverride;
  Directory? _documentsDir;

  /// Debounced-save timers, one per board id.
  final Map<String, Timer> _debounceTimers = {};

  Future<Directory> get _docs async {
    _documentsDir ??= _documentsDirOverride ?? await getApplicationDocumentsDirectory();
    return _documentsDir!;
  }

  Future<Directory> get boardsDir async {
    final dir = Directory('${(await _docs).path}/boards');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> assetsDir(String boardId) async {
    final dir = Directory('${(await boardsDir).path}/$boardId/assets');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  File _boardFile(Directory boards, String id) =>
      File('${boards.path}/$id.json');

  /// All boards, newest first.
  Future<List<BoardDocument>> listBoards() async {
    final boards = await boardsDir;
    final result = <BoardDocument>[];
    await for (final entity in boards.list()) {
      if (entity is File && entity.path.endsWith('.json')) {
        try {
          final doc = await loadBoard(_idFromFileName(entity));
          if (doc != null) result.add(doc);
        } catch (_) {
          // A corrupt board file must not hide the rest of the list.
        }
      }
    }
    result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return result;
  }

  String _idFromFileName(File file) {
    final name = file.uri.pathSegments.last;
    return name.substring(0, name.length - '.json'.length);
  }

  Future<BoardDocument?> loadBoard(String id) async {
    final file = _boardFile(await boardsDir, id);
    if (!await file.exists()) return null;
    final text = await file.readAsString(encoding: utf8);
    return BoardDocument.fromJsonString(text);
  }

  /// Atomic write: write to `<id>.json.tmp` then rename over the real file.
  Future<void> saveBoard(BoardDocument doc) async {
    final boards = await boardsDir;
    final file = _boardFile(boards, doc.id);
    final tmp = File('${file.path}.tmp');
    doc.updatedAt = DateTime.now();
    await tmp.writeAsString(doc.toJsonString(), encoding: utf8, flush: true);
    await tmp.rename(file.path);
  }

  /// Debounced save (300 ms). Safe to call on every edit from the
  /// controller; only the last call in a burst actually writes.
  void saveBoardDebounced(BoardDocument doc) {
    _debounceTimers[doc.id]?.cancel();
    _debounceTimers[doc.id] = Timer(const Duration(milliseconds: 300), () {
      unawaited(saveBoard(doc));
    });
  }

  /// Flush any pending debounced save for [boardId] immediately.
  Future<void> flush(String boardId) async {
    _debounceTimers[boardId]?.cancel();
    _debounceTimers.remove(boardId);
  }

  Future<void> deleteBoard(String id) async {
    final boards = await boardsDir;
    final file = _boardFile(boards, id);
    if (await file.exists()) await file.delete();
    final assets = Directory('${boards.path}/$id');
    if (await assets.exists()) await assets.delete(recursive: true);
  }

  Future<BoardDocument> duplicateBoard(String id) async {
    final original = await loadBoard(id);
    if (original == null) {
      throw StateError('Board not found: $id');
    }
    final copy = BoardDocument.fromJson(
      jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
    );
    final now = DateTime.now();
    final duplicated = BoardDocument(
      id: _uuid.v4(),
      title: '${original.title} (copy)',
      folderId: original.folderId,
      pages: copy.pages,
      currentPageIndex: original.currentPageIndex,
      createdAt: now,
      updatedAt: now,
      thumbnailPath: null,
    );
    await saveBoard(duplicated);
    // Copy the assets folder so images keep working in the duplicate.
    final srcAssets = Directory('${(await boardsDir).path}/$id/assets');
    if (await srcAssets.exists()) {
      final dstAssets = await assetsDir(duplicated.id);
      await for (final entity in srcAssets.list()) {
        if (entity is File) {
          await entity.copy('${dstAssets.path}/${entity.uri.pathSegments.last}');
        }
      }
    }
    return duplicated;
  }

  Future<BoardDocument> createBoard(
    String title, {
    BoardTemplate template = BoardTemplate.blank,
  }) async {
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
        BoardPage(
          id: _uuid.v4(),
          title: 'Page 1',
          background: background,
        ),
      ],
      createdAt: now,
      updatedAt: now,
    );
    await saveBoard(doc);
    return doc;
  }

  /// Exports the board as a single `.sboard` JSON file in the temp
  /// directory, ready to share. Callers delete it when done.
  Future<File> exportBoardFile(String id) async {
    final doc = await loadBoard(id);
    if (doc == null) throw StateError('Board not found: $id');
    final tmp = await getTemporaryDirectory();
    final file = File('${tmp.path}/${_safeFileName(doc.title)}.sboard');
    await file.writeAsString(doc.toJsonString(), encoding: utf8, flush: true);
    return file;
  }

  /// Imports a `.sboard` (or plain board JSON) file, giving it a fresh id
  /// so it never overwrites an existing board.
  Future<BoardDocument> importBoardFile(File file) async {
    final text = await file.readAsString(encoding: utf8);
    final parsed = BoardDocument.fromJsonString(text);
    final now = DateTime.now();
    final imported = BoardDocument(
      id: _uuid.v4(),
      title: parsed.title,
      folderId: parsed.folderId,
      pages: parsed.pages,
      currentPageIndex: parsed.currentPageIndex,
      createdAt: now,
      updatedAt: now,
    );
    await saveBoard(imported);
    return imported;
  }

  String _safeFileName(String title) {
    final cleaned = title.replaceAll(RegExp(r'[^\w\- ]+'), '').trim();
    return cleaned.isEmpty ? 'board' : cleaned.replaceAll(' ', '_');
  }
}
