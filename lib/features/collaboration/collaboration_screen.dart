/// Collaboration screen.
///
/// Honest status screen for sharing a board. It states plainly that
/// live multi-user editing needs a backend server (not included in
/// this build) and shows no fake collaborators, cursors or live sync.
/// What is real here:
///   * the designed role model (owner / editor / viewer), stored per
///     board in `sharing.json` via [SharingService];
///   * real local sharing: board as `.sboard` file, current page as
///     PNG or PDF, via the system share sheet;
///   * real local-network read-only sharing: a tiny HTTP server on
///     this device serving the board JSON + a read-only viewer to
///     anyone on the same Wi-Fi ([LanSharingService]).
///
/// Viewer-role enforcement: this phase may not change the board
/// controller/screen, so a `viewer` role is shown here as
/// "editing disabled" state. The coordinator hook is one line in
/// `BoardScreen` (see the phase report): check
/// `SharingService.loadSharing(boardId)` and disable editing widgets
/// when `myRole == BoardRole.viewer`.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';
import '../../core/services/sharing_service.dart';
import 'lan_sharing.dart';
import 'share_service.dart';

class CollaborationScreen extends StatefulWidget {
  const CollaborationScreen({super.key, required this.boardId});

  final String boardId;

  @override
  State<CollaborationScreen> createState() => _CollaborationScreenState();
}

class _CollaborationScreenState extends State<CollaborationScreen> {
  BoardStore get _store {
    try {
      return context.read<BoardStore>();
    } catch (_) {
      return BoardStore();
    }
  }

  BoardDocument? _board;
  BoardSharing? _sharing;
  String? _loadError;
  bool _sharingBusy = false;
  LanSharingService? _lan;
  bool _lanRunning = false;
  String? _lanUrl;
  String? _lanError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    // Stop the LAN server when leaving the screen.
    unawaited(_lan?.stop());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final board = await _store.loadBoard(widget.boardId);
      final sharing =
          await SharingService(_store).loadSharing(widget.boardId);
      if (mounted) {
        setState(() {
          _board = board;
          _sharing = sharing;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  Future<Directory> _boardDir() async {
    final boards = await _store.boardsDir;
    return Directory('${boards.path}/${widget.boardId}');
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setRole(BoardRole role) async {
    setState(() => _sharingBusy = true);
    try {
      final sharing =
          await SharingService(_store).setMyRole(widget.boardId, role);
      if (mounted) setState(() => _sharing = sharing);
    } finally {
      if (mounted) setState(() => _sharingBusy = false);
    }
  }

  Future<void> _addViewer() async {
    final textController = TextEditingController();
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Record a share'),
        content: TextField(
          controller: textController,
          decoration: const InputDecoration(
            labelText: 'Who did you share it with?',
            hintText: 'e.g. Sara — sent the .sboard file',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(textController.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (label == null || label.isEmpty) return;
    final sharing =
        await SharingService(_store).addViewer(widget.boardId, label);
    if (mounted) setState(() => _sharing = sharing);
  }

  Future<void> _toggleLan() async {
    if (_lanRunning) {
      await _lan?.stop();
      _lan = null;
      if (mounted) {
        setState(() {
          _lanRunning = false;
          _lanUrl = null;
          _lanError = null;
        });
      }
      return;
    }
    _lan ??= LanSharingService(_store);
    final url = await _lan!.start(widget.boardId);
    if (!mounted) return;
    if (url == null) {
      setState(() {
        _lanError = 'Could not start local sharing. '
            'Make sure this device is connected to Wi-Fi.';
      });
    } else {
      setState(() {
        _lanRunning = true;
        _lanUrl = url;
        _lanError = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final board = _board;
    final sharing = _sharing;
    return Scaffold(
      appBar: AppBar(title: const Text('Collaborate & share')),
      body: _loadError != null
          ? Center(child: Text('Could not load board: $_loadError'))
          : board == null || sharing == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      board.title,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 12),
                    _LiveStatusCard(),
                    const SizedBox(height: 12),
                    _RoleCard(
                      sharing: sharing,
                      busy: _sharingBusy,
                      onRoleChanged: _setRole,
                    ),
                    if (sharing.myRole == BoardRole.viewer)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Card(
                          child: Padding(
                            padding: EdgeInsets.all(12),
                            child: Text(
                              'Viewer: editing is disabled for this board on '
                              'this device. (Enforcement lives in the '
                              'collaboration screen; the board editor does '
                              'not yet read this role — see the phase notes.)',
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    _ShareCard(
                      onShareBoard: () async {
                        await shareBoardFile(_store, widget.boardId);
                        _showMessage('Board file shared.');
                      },
                      onSharePng: () async {
                        await sharePagePng(
                            _store, board, await _boardDir());
                        _showMessage('Page image shared.');
                      },
                      onSharePdf: () async {
                        await sharePagePdf(
                            _store, board, await _boardDir());
                        _showMessage('Page PDF shared.');
                      },
                    ),
                    const SizedBox(height: 12),
                    _LanCard(
                      running: _lanRunning,
                      url: _lanUrl,
                      error: _lanError,
                      onToggle: _toggleLan,
                    ),
                    const SizedBox(height: 12),
                    _ViewersCard(
                      sharing: sharing,
                      onAdd: _addViewer,
                    ),
                  ],
                ),
    );
  }
}

/// Honest statement about live collaboration.
class _LiveStatusCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return const Card(
      child: Padding(
        padding: EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.group_outlined),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Live collaboration',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            SizedBox(height: 6),
            Text(
              'Live multi-user editing is not available in this build: '
              'it needs a backend server to sync edits between devices, '
              'and no server is included. Nothing on this screen pretends '
              'other people are here — there are no simulated collaborators '
              'or live cursors. Use the share actions below, or the '
              'local-network read-only view.',
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.sharing,
    required this.busy,
    required this.onRoleChanged,
  });

  final BoardSharing sharing;
  final bool busy;
  final ValueChanged<BoardRole> onRoleChanged;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'My role for this board',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Owner can do everything, editor can edit, viewer can only '
              'view. The role is stored on this device in sharing.json.',
            ),
            const SizedBox(height: 8),
            SegmentedButton<BoardRole>(
              segments: const [
                ButtonSegment(value: BoardRole.owner, label: Text('Owner')),
                ButtonSegment(value: BoardRole.editor, label: Text('Editor')),
                ButtonSegment(value: BoardRole.viewer, label: Text('Viewer')),
              ],
              selected: {sharing.myRole},
              onSelectionChanged: busy
                  ? null
                  : (selected) {
                      if (selected.isNotEmpty) onRoleChanged(selected.first);
                    },
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({
    required this.onShareBoard,
    required this.onSharePng,
    required this.onSharePdf,
  });

  final VoidCallback onShareBoard;
  final VoidCallback onSharePng;
  final VoidCallback onSharePdf;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Share',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'There is no server, so there is no view link — these actions '
              'share real files through the system share sheet.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.file_upload_outlined),
                  label: const Text('Board file (.sboard)'),
                  onPressed: onShareBoard,
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Page as PNG'),
                  onPressed: onSharePng,
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('Page as PDF'),
                  onPressed: onSharePdf,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LanCard extends StatelessWidget {
  const _LanCard({
    required this.running,
    required this.url,
    required this.error,
    required this.onToggle,
  });

  final bool running;
  final String? url;
  final String? error;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Local network sharing (read-only)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Starts a small server on this device. Anyone on the same '
              'Wi-Fi can open the address in a browser and read this board. '
              'They cannot edit it.',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                FilledButton.icon(
                  icon: Icon(running ? Icons.stop : Icons.wifi),
                  label: Text(running ? 'Stop sharing' : 'Share on this Wi-Fi'),
                  onPressed: onToggle,
                ),
              ],
            ),
            if (running && url != null) ...[
              const SizedBox(height: 8),
              SelectableText(
                url!,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const Text('Open this address in any browser on the same Wi-Fi.'),
            ],
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(error!),
            ],
          ],
        ),
      ),
    );
  }
}

class _ViewersCard extends StatelessWidget {
  const _ViewersCard({required this.sharing, required this.onAdd});

  final BoardSharing sharing;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Shared with (local record)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'A local note of who received this board — not a live '
              'presence list.',
            ),
            const SizedBox(height: 8),
            if (sharing.viewers.isEmpty)
              const Text('Nobody recorded yet.')
            else
              ...sharing.viewers.map(
                (viewer) => ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(viewer),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Record a share'),
                onPressed: onAdd,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
