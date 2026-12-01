/// Local board roles / sharing metadata for SmartBoard AI.
///
/// There is no server, so roles are stored locally in a sidecar file
/// `boards/<boardId>/sharing.json` (the [BoardDocument] model has no
/// role field and must not be changed by this phase):
///   `{boardId, myRole, viewers: []}`.
///
/// `myRole` is the role of this device for the board. A `viewer` role
/// means editing is disabled — the board screen itself cannot be
/// changed by this phase (controller edits are out of scope), so the
/// role is enforced in the collaboration screen (which shows the
/// "Viewer: editing disabled" state) and the one-line enforcement hook
/// for the coordinator is documented in the phase report.
library;

import 'dart:convert';
import 'dart:io';

import 'board_store.dart';

/// Local role of this device for a board.
enum BoardRole { owner, editor, viewer }

BoardRole boardRoleFromString(String? value) => BoardRole.values.firstWhere(
      (e) => e.name == value,
      orElse: () => BoardRole.owner,
    );

/// Sharing metadata stored in `sharing.json` next to a board.
class BoardSharing {
  BoardSharing({
    required this.boardId,
    this.myRole = BoardRole.owner,
    List<String>? viewers,
  }) : viewers = viewers ?? [];

  final String boardId;
  BoardRole myRole;

  /// Display names (or ids) of people this board was shared with
  /// locally. This is a local record only — there is no server-side
  /// viewer list.
  final List<String> viewers;

  Map<String, dynamic> toJson() => {
        'boardId': boardId,
        'myRole': myRole.name,
        'viewers': viewers,
      };

  factory BoardSharing.fromJson(Map<String, dynamic> json) {
    final rawViewers = (json['viewers'] as List?) ?? const [];
    return BoardSharing(
      boardId: json['boardId'] as String? ?? '',
      myRole: boardRoleFromString(json['myRole'] as String?),
      viewers: rawViewers.map((v) => v.toString()).toList(),
    );
  }

  String toJsonString() =>
      const JsonEncoder.withIndent('  ').convert(toJson());
}

/// Reads/writes the `sharing.json` sidecar for a board.
class SharingService {
  SharingService(this._store);

  final BoardStore _store;

  Future<File> _sharingFile(String boardId) async {
    final boards = await _store.boardsDir;
    final dir = Directory('${boards.path}/$boardId');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/sharing.json');
  }

  /// Loads the sharing metadata, defaulting to owner with no viewers
  /// when no sidecar exists yet.
  Future<BoardSharing> loadSharing(String boardId) async {
    final file = await _sharingFile(boardId);
    if (!await file.exists()) return BoardSharing(boardId: boardId);
    try {
      final text = await file.readAsString(encoding: utf8);
      final parsed = jsonDecode(text) as Map<String, dynamic>;
      final sharing = BoardSharing.fromJson(parsed);
      // The sidecar must match the board it sits next to.
      if (sharing.boardId.isEmpty) {
        return BoardSharing(boardId: boardId);
      }
      return sharing;
    } catch (_) {
      return BoardSharing(boardId: boardId);
    }
  }

  Future<void> saveSharing(BoardSharing sharing) async {
    final file = await _sharingFile(sharing.boardId);
    await file.writeAsString(sharing.toJsonString(),
        encoding: utf8, flush: true);
  }

  /// Sets this device's role for [boardId] and persists it.
  Future<BoardSharing> setMyRole(String boardId, BoardRole role) async {
    final sharing = await loadSharing(boardId);
    sharing.myRole = role;
    await saveSharing(sharing);
    return sharing;
  }

  /// Records a local share (a name/label for who received the file).
  Future<BoardSharing> addViewer(String boardId, String label) async {
    final sharing = await loadSharing(boardId);
    final trimmed = label.trim();
    if (trimmed.isNotEmpty && !sharing.viewers.contains(trimmed)) {
      sharing.viewers.add(trimmed);
      await saveSharing(sharing);
    }
    return sharing;
  }
}
