/// BoardScreen: the editor screen.
///
/// AppBar: editable board title, undo/redo, save indicator, overflow menu
/// (pages, background, settings, presentation, AI assistant, import,
/// export, share).
/// Body: [BoardCanvas] (wrapped in a [Screenshot] for screenshot import)
/// + image toolbar when an image is selected + bottom toolbar built from
/// [ToolRegistry] plus the active tool's panel, and a page strip.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:screenshot/screenshot.dart';

import '../../core/localization/app_strings.dart';
import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';
import '../../core/services/import_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/tools/tool_registry.dart';
import '../ai/ai_panel.dart';
import '../drawing/pen_engine.dart';
import '../import/image_tools.dart';
import '../presentation/presentation_screen.dart';
import '../settings/settings_screen.dart';
import 'board_canvas.dart';
import 'board_controller.dart';

class BoardScreen extends StatefulWidget {
  const BoardScreen({super.key, required this.boardId, this.store});

  /// Id of the board to open. The board is loaded from [store].
  final String boardId;

  /// Injectable for tests; defaults to a real [BoardStore].
  final BoardStore? store;

  @override
  State<BoardScreen> createState() => _BoardScreenState();
}

class _BoardScreenState extends State<BoardScreen> {
  late final BoardController _controller;
  late final TextEditingController _titleController;
  final BoardStore _defaultStore = BoardStore();
  BoardStore get _store => widget.store ?? _defaultStore;
  String? _boardDir;
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _controller = BoardController();
    _titleController = TextEditingController();
    _loadBoard();
  }

  Future<void> _loadBoard() async {
    BoardDocument? doc;
    try {
      doc = await _store.loadBoard(widget.boardId);
    } catch (_) {
      doc = null;
    }
    if (!mounted) return;
    if (doc == null) {
      setState(() {
        _loading = false;
        _loadError = 'Board not found';
      });
      return;
    }
    final loaded = doc;
    final boardsDir = await _store.boardsDir;
    if (!mounted) return;
    setState(() {
      _boardDir = '${boardsDir.path}/${loaded.id}';
      _titleController.text = loaded.title;
      _loading = false;
    });
    _controller.openBoard(loaded);
    final settings = context.read<SettingsService>();
    _controller.setPen(
      pen: settings.defaultPen,
      color: Color(settings.defaultColor),
      width: settings.defaultWidth,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    _titleController.dispose();
    super.dispose();
  }

  String _t(String key) =>
      AppStrings.t(key, context.read<SettingsService>().locale);

  /// "Saving…" while a write is in flight or a debounced autosave is
  /// pending, otherwise "Saved HH:MM" (or the plain "Saved" string when
  /// nothing has been saved yet in this session).
  Widget _buildSaveIndicator(String locale) {
    final saving =
        _controller.isSaving || _controller.hasUnsavedChanges;
    final savedAt = _controller.lastSavedAt;
    final label = saving
        ? AppStrings.t('saving', locale)
        : savedAt == null
            ? AppStrings.t('saved', locale)
            : '${AppStrings.t('saved', locale)} '
                '${savedAt.hour.toString().padLeft(2, '0')}:'
                '${savedAt.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (saving)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              const Icon(Icons.check, size: 14),
            const SizedBox(width: 4),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    await _controller.save();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('boardSaved'))),
    );
  }

  Future<void> _export() async {
    try {
      final file = await _store.exportBoardFile(widget.boardId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${_t('exported')} ${file.path}')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('error'))),
      );
    }
  }

  Future<void> _share() async {
    // share_plus is wired in the export/share phase; for now export the
    // .sboard file and report its path (foundation placeholder).
    await _export();
  }

  void _showBackgroundSheet() {
    final locale = context.read<SettingsService>().locale;
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(AppStrings.t('background', locale)),
            ),
            for (final entry in <(BackgroundType, String, IconData)>[
              (BackgroundType.white, 'white', Icons.square_outlined),
              (BackgroundType.black, 'black', Icons.square),
              (BackgroundType.grid, 'grid', Icons.grid_on_outlined),
              (BackgroundType.lines, 'lines', Icons.format_line_spacing),
              (BackgroundType.dots, 'dots', Icons.blur_on_outlined),
              (
                BackgroundType.engineering,
                'engineering',
                Icons.architecture_outlined
              ),
            ])
              ListTile(
                leading: Icon(entry.$3),
                title: Text(AppStrings.t(entry.$2, locale)),
                trailing: _controller.currentPage.background == entry.$1
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  _controller.setBackground(entry.$1);
                  Navigator.of(context).pop();
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showPagesSheet() {
    final locale = context.read<SettingsService>().locale;
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final board = _controller.currentBoard;
          final pages = board?.pages ?? const <BoardPage>[];
          final versions = _controller.currentPage.versions;
          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(title: Text(AppStrings.t('pages', locale))),
                  for (var index = 0; index < pages.length; index++)
                    ListTile(
                      leading: CircleAvatar(child: Text('${index + 1}')),
                      title: Text(pages[index].title),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (board?.currentPageIndex == index)
                            const Icon(Icons.check),
                          IconButton(
                            icon: const Icon(Icons.arrow_back),
                            tooltip: AppStrings.t('moveLeft', locale),
                            onPressed: index == 0
                                ? null
                                : () => _controller.reorderPage(
                                      index,
                                      index - 1,
                                    ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.arrow_forward),
                            tooltip: AppStrings.t('moveRight', locale),
                            onPressed: index == pages.length - 1
                                ? null
                                : () => _controller.reorderPage(
                                      index,
                                      index + 1,
                                    ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined),
                            tooltip: AppStrings.t('renamePage', locale),
                            onPressed: () =>
                                _renamePageDialog(index, pages[index].title),
                          ),
                          IconButton(
                            icon: const Icon(Icons.copy_outlined),
                            tooltip: AppStrings.t('duplicatePage', locale),
                            onPressed: () =>
                                _controller.duplicatePage(index),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: AppStrings.t('deletePage', locale),
                            onPressed: () {
                              if (pages.length <= 1) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      AppStrings.t(
                                        'cannotDeleteLastPage',
                                        locale,
                                      ),
                                    ),
                                  ),
                                );
                                return;
                              }
                              _controller.deletePage(index);
                            },
                          ),
                        ],
                      ),
                      onTap: () {
                        _controller.goToPage(index);
                        Navigator.of(context).pop();
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.add),
                    title: Text(AppStrings.t('addPage', locale)),
                    onTap: () {
                      _controller.newPage();
                      Navigator.of(context).pop();
                    },
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.history_outlined),
                    title: Text(AppStrings.t('saveVersion', locale)),
                    onTap: () => _saveVersionDialog(),
                  ),
                  if (versions.isNotEmpty)
                    ListTile(
                      title: Text(AppStrings.t('versions', locale)),
                    ),
                  for (final version in versions)
                    ListTile(
                      leading: const Icon(Icons.restore_outlined),
                      title: Text(
                        version.label.isEmpty
                            ? version.timestamp.toIso8601String()
                            : version.label,
                      ),
                      subtitle: Text(
                        '${version.timestamp.year}-'
                        '${version.timestamp.month.toString().padLeft(2, '0')}-'
                        '${version.timestamp.day.toString().padLeft(2, '0')} '
                        '${version.timestamp.hour.toString().padLeft(2, '0')}:'
                        '${version.timestamp.minute.toString().padLeft(2, '0')}',
                      ),
                      trailing: TextButton(
                        child: Text(AppStrings.t('restore', locale)),
                        onPressed: () {
                          _controller.restorePageVersion(version.id);
                          Navigator.of(context).pop();
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _renamePageDialog(int index, String currentTitle) async {
    final locale = context.read<SettingsService>().locale;
    final input = TextEditingController(text: currentTitle);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppStrings.t('renamePage', locale)),
        content: TextField(
          controller: input,
          autofocus: true,
          decoration: InputDecoration(
            labelText: AppStrings.t('page', locale),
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
    if (result != null && result.isNotEmpty) {
      _controller.renamePage(index, result);
    }
  }

  Future<void> _saveVersionDialog() async {
    final locale = context.read<SettingsService>().locale;
    final input = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppStrings.t('saveVersion', locale)),
        content: TextField(
          controller: input,
          autofocus: true,
          decoration: InputDecoration(
            labelText: AppStrings.t('versionLabel', locale),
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
    if (result != null) {
      _controller.addPageVersion(result);
    }
  }

  /// Long-press menu for a page chip: rename / duplicate / delete /
  /// move left / move right.
  Future<void> _showPageMenu(int index) async {
    final locale = context.read<SettingsService>().locale;
    final board = _controller.currentBoard;
    final pages = board?.pages ?? const <BoardPage>[];
    if (index < 0 || index >= pages.length) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(AppStrings.t('renamePage', locale)),
              onTap: () => Navigator.of(context).pop('rename'),
            ),
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: Text(AppStrings.t('duplicatePage', locale)),
              onTap: () => Navigator.of(context).pop('duplicate'),
            ),
            ListTile(
              leading: const Icon(Icons.arrow_back),
              title: Text(AppStrings.t('moveLeft', locale)),
              enabled: index > 0,
              onTap: () => Navigator.of(context).pop('left'),
            ),
            ListTile(
              leading: const Icon(Icons.arrow_forward),
              title: Text(AppStrings.t('moveRight', locale)),
              enabled: index < pages.length - 1,
              onTap: () => Navigator.of(context).pop('right'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(AppStrings.t('deletePage', locale)),
              enabled: pages.length > 1,
              onTap: () => Navigator.of(context).pop('delete'),
            ),
          ],
        ),
      ),
    );
    switch (action) {
      case 'rename':
        _renamePageDialog(index, pages[index].title);
      case 'duplicate':
        _controller.duplicatePage(index);
      case 'left':
        _controller.reorderPage(index, index - 1);
      case 'right':
        _controller.reorderPage(index, index + 1);
      case 'delete':
        _controller.deletePage(index);
      case null:
        break;
    }
  }

  Future<void> _renameBoard() async {
    final locale = context.read<SettingsService>().locale;
    final input = TextEditingController(text: _controller.currentBoard?.title);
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
    if (result != null && result.isNotEmpty) {
      _controller.currentBoard?.title = result;
      _titleController.text = result;
      await _controller.save();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final locale = settings.locale;

    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(AppStrings.t('board', locale))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(title: Text(AppStrings.t('board', locale))),
        body: Center(child: Text(_loadError!)),
      );
    }

    return ChangeNotifierProvider<BoardController>.value(
      value: _controller,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final board = _controller.currentBoard;
          final pages = board?.pages ?? const <BoardPage>[];
          final currentIndex = board?.currentPageIndex ?? 0;
          final activeTool = _controller.activeToolId ?? 'select';

          return Scaffold(
            appBar: AppBar(
              title: TextField(
                controller: _titleController,
                style: Theme.of(context).textTheme.titleLarge,
                decoration: const InputDecoration(border: InputBorder.none),
                onSubmitted: (value) async {
                  if (board != null && value.trim().isNotEmpty) {
                    board.title = value.trim();
                    await _controller.save();
                  }
                },
              ),
              actions: [
                _buildSaveIndicator(locale),
                IconButton(
                  icon: const Icon(Icons.undo),
                  tooltip: AppStrings.t('undo', locale),
                  onPressed: _controller.canUndo ? _controller.undo : null,
                ),
                IconButton(
                  icon: const Icon(Icons.redo),
                  tooltip: AppStrings.t('redo', locale),
                  onPressed: _controller.canRedo ? _controller.redo : null,
                ),
                IconButton(
                  icon: const Icon(Icons.save_outlined),
                  tooltip: AppStrings.t('save', locale),
                  onPressed: _save,
                ),
                PopupMenuButton<String>(
                  onSelected: (value) {
                    switch (value) {
                      case 'pages':
                        _showPagesSheet();
                      case 'background':
                        _showBackgroundSheet();
                      case 'rename':
                        _renameBoard();
                      case 'settings':
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SettingsScreen(),
                          ),
                        );
                      case 'presentation':
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => PresentationScreen(
                              controller: _controller,
                              boardDir: _boardDir,
                            ),
                          ),
                        );
                      case 'ai':
                        AiAssistantScreen.open(context, _controller);
                      case 'import':
                        // The import tool's panel is the import UI.
                        _controller.setTool('import');
                      case 'share':
                        _share();
                      case 'export':
                        _export();
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'pages',
                      child: Text(AppStrings.t('pages', locale)),
                    ),
                    PopupMenuItem(
                      value: 'background',
                      child: Text(AppStrings.t('background', locale)),
                    ),
                    PopupMenuItem(
                      value: 'rename',
                      child: Text(AppStrings.t('rename', locale)),
                    ),
                    PopupMenuItem(
                      value: 'presentation',
                      child: Text(AppStrings.t('presentation', locale)),
                    ),
                    PopupMenuItem(
                      value: 'ai',
                      child: Text(AppStrings.t('aiAssistant', locale)),
                    ),
                    PopupMenuItem(
                      value: 'import',
                      child: Text(AppStrings.t('import', locale)),
                    ),
                    PopupMenuItem(
                      value: 'export',
                      child: Text(AppStrings.t('export', locale)),
                    ),
                    PopupMenuItem(
                      value: 'share',
                      child: Text(AppStrings.t('share', locale)),
                    ),
                    PopupMenuItem(
                      value: 'settings',
                      child: Text(AppStrings.t('settings', locale)),
                    ),
                  ],
                ),
              ],
            ),
            body: Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Screenshot(
                        controller: importScreenshotController,
                        child: BoardCanvas(
                          controller: _controller,
                          boardDir: _boardDir,
                        ),
                      ),
                      // Canvas overlays (ruler / laser / spotlight in
                      // later phases). Each builder positions itself.
                      for (final overlay in _controller.canvasOverlays)
                        overlay(context),
                    ],
                  ),
                ),
                _buildSelectedImageToolbar(),
                _buildActiveToolPanel(context, activeTool),
                _buildToolbar(context, activeTool, locale),
                _buildPageStrip(pages, currentIndex, locale),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Image toolbar (crop / rotate / z-order / delete) when the
  /// selection contains an image element.
  Widget _buildSelectedImageToolbar() {
    ImageElement? selected;
    for (final element in _controller.selectedElements) {
      if (element is ImageElement) {
        selected = element;
        break;
      }
    }
    if (selected == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Center(
        child: buildImageElementToolbar(context, _controller, selected),
      ),
    );
  }

  /// The active tool's panel (pen / eraser / selection), if it has one.
  Widget _buildActiveToolPanel(BuildContext context, String activeTool) {
    final definition = ToolRegistry.byId(activeTool);
    if (definition == null) return const SizedBox.shrink();
    return definition.panelBuilder(context, _controller);
  }

  Widget _buildToolbar(
    BuildContext context,
    String activeTool,
    String locale,
  ) {
    final tools = ToolRegistry.tools;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final tool in tools)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: ChoiceChip(
                  label: Text(AppStrings.t(tool.labelKey, locale)),
                  avatar: Icon(tool.icon, size: 18),
                  selected: activeTool == tool.id,
                  onSelected: (_) {
                    _controller.setTool(tool.id);
                    final pen = penTypeFromToolId(tool.id);
                    if (pen != null) {
                      _controller.setPen(pen: pen);
                    }
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPageStrip(
    List<BoardPage> pages,
    int currentIndex,
    String locale,
  ) {
    return Container(
      height: 56,
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        itemCount: pages.length + 1,
        itemBuilder: (context, index) {
          if (index == pages.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: Text(AppStrings.t('addPage', locale)),
                onPressed: _controller.newPage,
              ),
            );
          }
          final selected = index == currentIndex;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: GestureDetector(
              onLongPress: () => _showPageMenu(index),
              child: ChoiceChip(
                label: Text('${index + 1} · ${pages[index].title}'),
                selected: selected,
                onSelected: (_) => _controller.goToPage(index),
              ),
            ),
          );
        },
      ),
    );
  }
}
