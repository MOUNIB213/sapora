/// HomeScreen: the board list.
///
/// Lists boards from [BoardStore] with search, create (title + template),
/// rename / delete / duplicate via popup menu, and a minimal folder filter
/// (All + folders created from a dialog). Tap opens [BoardScreen].
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/localization/app_strings.dart';
import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';
import '../../core/services/settings_service.dart';
import '../board/board_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.store});

  /// Injectable for tests; defaults to a real [BoardStore].
  final BoardStore? store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final BoardStore _defaultStore = BoardStore();
  BoardStore get _store => widget.store ?? _defaultStore;
  final TextEditingController _searchController = TextEditingController();

  List<BoardDocument> _boards = [];
  List<String> _folders = [];
  String? _selectedFolder; // null = All
  String _query = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    List<BoardDocument> boards;
    try {
      boards = await _store.listBoards();
    } catch (_) {
      // Storage failure must not leave the screen spinning forever.
      boards = [];
    }
    if (!mounted) return;
    final folders = <String>{};
    for (final board in boards) {
      if (board.folderId != null && board.folderId!.isNotEmpty) {
        folders.add(board.folderId!);
      }
    }
    setState(() {
      _boards = boards;
      _folders = folders.toList()..sort();
      _loading = false;
    });
  }

  List<BoardDocument> get _visibleBoards {
    return _boards.where((board) {
      if (_selectedFolder != null && board.folderId != _selectedFolder) {
        return false;
      }
      if (_query.isEmpty) return true;
      return board.title.toLowerCase().contains(_query.toLowerCase());
    }).toList();
  }

  Future<void> _createBoard() async {
    final locale = context.read<SettingsService>().locale;
    final titleController = TextEditingController();
    BoardTemplate template = BoardTemplate.blank;
    final result = await showDialog<(String, BoardTemplate)?>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(AppStrings.t('newBoard', locale)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleController,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: AppStrings.t('boardTitle', locale),
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<BoardTemplate>(
                value: template,
                decoration: InputDecoration(
                  labelText: AppStrings.t('template', locale),
                ),
                items: BoardTemplate.values
                    .map(
                      (t) => DropdownMenuItem(
                        value: t,
                        child: Text(AppStrings.t(_templateKey(t), locale)),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => template = value);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(AppStrings.t('cancel', locale)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(
                (titleController.text.trim(), template),
              ),
              child: Text(AppStrings.t('create', locale)),
            ),
          ],
        ),
      ),
    );
    if (result == null) return;
    final doc = await _store.createBoard(
      result.$1.isEmpty
          ? AppStrings.t('newBoard', locale)
          : result.$1,
      template: result.$2,
    );
    await _reload();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BoardScreen(boardId: doc.id, store: _store),
      ),
    );
    await _reload();
  }

  String _templateKey(BoardTemplate template) => switch (template) {
        BoardTemplate.blank => 'blank',
        BoardTemplate.grid => 'grid',
        BoardTemplate.lines => 'lines',
        BoardTemplate.dots => 'dots',
      };

  Future<void> _openBoard(BoardDocument board) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BoardScreen(boardId: board.id, store: _store),
      ),
    );
    await _reload();
  }

  Future<void> _renameBoard(BoardDocument board) async {
    final locale = context.read<SettingsService>().locale;
    final input = TextEditingController(text: board.title);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppStrings.t('rename', locale)),
        content: TextField(
          controller: input,
          autofocus: true,
          decoration: InputDecoration(
            labelText: AppStrings.t('boardTitle', locale),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(AppStrings.t('cancel', locale)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(input.text.trim()),
            child: Text(AppStrings.t('ok', locale)),
          ),
        ],
      ),
    );
    if (result == null || result.isEmpty) return;
    final updated = board.copyWith(title: result);
    await _store.saveBoard(updated);
    await _reload();
  }

  Future<void> _deleteBoard(BoardDocument board) async {
    final locale = context.read<SettingsService>().locale;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppStrings.t('delete', locale)),
        content: Text(AppStrings.t('deleteBoardConfirm', locale)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(AppStrings.t('cancel', locale)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(AppStrings.t('delete', locale)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _store.deleteBoard(board.id);
    await _reload();
  }

  Future<void> _createFolder() async {
    final locale = context.read<SettingsService>().locale;
    final input = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppStrings.t('newFolder', locale)),
        content: TextField(
          controller: input,
          autofocus: true,
          decoration: InputDecoration(
            labelText: AppStrings.t('folderName', locale),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(AppStrings.t('cancel', locale)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(input.text.trim()),
            child: Text(AppStrings.t('ok', locale)),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    setState(() {
      if (!_folders.contains(name)) _folders.add(name);
      _selectedFolder = name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final locale = settings.locale;
    final visible = _visibleBoards;

    return Scaffold(
      appBar: AppBar(
        title: Text(AppStrings.t('homeTitle', locale)),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: AppStrings.t('settings', locale),
            onPressed: () => Navigator.of(context).pushNamed('/settings'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: AppStrings.t('searchBoards', locale),
                      prefixIcon: const Icon(Icons.search),
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
                SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ChoiceChip(
                          label: Text(AppStrings.t('all', locale)),
                          selected: _selectedFolder == null,
                          onSelected: (_) =>
                              setState(() => _selectedFolder = null),
                        ),
                      ),
                      for (final folder in _folders)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ChoiceChip(
                            label: Text(folder),
                            selected: _selectedFolder == folder,
                            onSelected: (_) =>
                                setState(() => _selectedFolder = folder),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ActionChip(
                          avatar: const Icon(Icons.create_new_folder_outlined,
                              size: 18),
                          label: Text(AppStrings.t('newFolder', locale)),
                          onPressed: _createFolder,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: visible.isEmpty
                      ? _buildEmptyState(locale)
                      : RefreshIndicator(
                          onRefresh: _reload,
                          child: ListView.builder(
                            itemCount: visible.length,
                            itemBuilder: (context, index) {
                              final board = visible[index];
                              return Card(
                                child: ListTile(
                                  leading: const CircleAvatar(
                                    child: Icon(Icons.dashboard_outlined),
                                  ),
                                  title: Text(board.title),
                                  subtitle: Text(
                                    '${board.pages.length} ${AppStrings.t('pages', locale)}',
                                  ),
                                  trailing: PopupMenuButton<String>(
                                    onSelected: (value) async {
                                      switch (value) {
                                        case 'rename':
                                          await _renameBoard(board);
                                        case 'duplicate':
                                          await _store
                                              .duplicateBoard(board.id);
                                          await _reload();
                                        case 'delete':
                                          await _deleteBoard(board);
                                      }
                                    },
                                    itemBuilder: (context) => [
                                      PopupMenuItem(
                                        value: 'rename',
                                        child: Text(
                                          AppStrings.t('rename', locale),
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'duplicate',
                                        child: Text(
                                          AppStrings.t('duplicate', locale),
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text(
                                          AppStrings.t('delete', locale),
                                        ),
                                      ),
                                    ],
                                  ),
                                  onTap: () => _openBoard(board),
                                ),
                              );
                            },
                          ),
                        ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createBoard,
        icon: const Icon(Icons.add),
        label: Text(AppStrings.t('newBoard', locale)),
      ),
    );
  }

  Widget _buildEmptyState(String locale) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.dashboard_customize_outlined,
                size: 72,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                AppStrings.t('noBoardsYet', locale),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                AppStrings.t('createFirstBoard', locale),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _createBoard,
                icon: const Icon(Icons.add),
                label: Text(AppStrings.t('newBoard', locale)),
              ),
            ],
          ),
        ),
      );
}
