/// Import panel + import sheet.
///
/// The panel offers: gallery, camera, files (PDF/Office/text/SVG), batch
/// images, and board screenshot. After picking, an import sheet lists
/// what was found (thumbnails for images, page count for PDF, text-run
/// counts for Office) and lets the user choose how to insert it.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';
import '../../core/services/import_service.dart';
import '../../features/board/board_controller.dart';

/// Side panel shown when the Import tool is active.
class ImportPanel extends StatefulWidget {
  const ImportPanel({super.key, required this.controller});

  final BoardController controller;

  @override
  State<ImportPanel> createState() => _ImportPanelState();
}

class _ImportPanelState extends State<ImportPanel> {
  bool _busy = false;
  String? _status;

  BoardController get _controller => widget.controller;
  String? get _boardId => _controller.currentBoard?.id;

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await work();
    } on ImportException catch (e) {
      _setStatus(e.message);
    } catch (e) {
      _setStatus('Import failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setStatus(String message) {
    if (mounted) setState(() => _status = message);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _needBoard() => _setStatus('Open a board first to import into it.');

  Future<void> _pickGallery() async {
    if (_boardId == null) return _needBoard();
    await _run(() async {
      final service = ImportService();
      final picked = await service.pickImages();
      if (picked == null) return; // Cancelled.
      final files = picked.map((x) => File(x.path)).toList();
      final elements = await service.importImageFiles(files, _boardId!);
      if (elements.isEmpty) {
        _setStatus('No images could be imported.');
        return;
      }
      await _showImportSheet(
        title: 'Images (${elements.length})',
        items: elements
            .map(
              (e) => _SheetItem(
                element: e,
                label: e.originalName ?? 'Image',
                thumbnailPath: e.imagePath,
              ),
            )
            .toList(),
        summary: '${elements.length} image(s) ready to insert.',
      );
    });
  }

  Future<void> _pickCamera() async {
    if (_boardId == null) return _needBoard();
    await _run(() async {
      final service = ImportService();
      final picked = await service.pickImageFromCamera();
      if (picked == null) return;
      final element = await service.importImageFile(
        File(picked.path),
        _boardId!,
      );
      _controller.addElement(element);
      _controller.select([element.id]);
      await _controller.save();
      _setStatus('Photo added to the board.');
    });
  }

  Future<void> _pickFiles() async {
    if (_boardId == null) return _needBoard();
    await _run(() async {
      final service = ImportService();
      final picked = await service.pickFiles();
      if (picked == null) return;
      final outcomes = <ImportOutcome>[];
      final failures = <String>[];
      for (final file in picked) {
        try {
          outcomes.add(await service.importFile(file, _boardId!));
        } on ImportException catch (e) {
          failures.add('${file.uri.pathSegments.last}: ${e.message}');
        }
      }
      if (outcomes.isEmpty) {
        _setStatus(
          failures.isEmpty
              ? 'Nothing was imported.'
              : 'Import failed: ${failures.join('; ')}',
        );
        return;
      }
      final items = <_SheetItem>[];
      final summaries = <String>[];
      ImportOutcome? pdfOutcome;
      for (final outcome in outcomes) {
        summaries.add(outcome.summary);
        if (outcome.pdf != null) pdfOutcome = outcome;
        for (final el in outcome.elements) {
          items.add(_SheetItem(
            element: el,
            label: el is ImageElement
                ? (el.originalName ?? 'Image')
                : el is TextElement
                    ? _previewText(el.text)
                    : el is CustomElement
                        ? 'SVG: ${el.data['originalName'] ?? ''}'
                        : el.type,
            thumbnailPath: el is ImageElement ? el.imagePath : null,
          ));
        }
      }
      if (failures.isNotEmpty) {
        summaries.add('${failures.length} file(s) failed.');
      }
      await _showImportSheet(
        title: 'Import (${items.length} items)',
        items: items,
        summary: summaries.join('\n'),
        pdfOutcome: pdfOutcome,
      );
    });
  }

  Future<void> _screenshot() async {
    if (_boardId == null) return _needBoard();
    await _run(() async {
      final service = ImportService();
      final element = await service.importScreenshot(_boardId!);
      _controller.addElement(element);
      _controller.select([element.id]);
      await _controller.save();
      _setStatus('Screenshot added — annotate on top of it.');
    });
  }

  String _previewText(String text) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length > 48 ? '${oneLine.substring(0, 48)}…' : oneLine;
  }

  Future<void> _showImportSheet({
    required String title,
    required List<_SheetItem> items,
    required String summary,
    ImportOutcome? pdfOutcome,
  }) async {
    final boardDir = _boardId == null
        ? null
        : '${(await BoardStore().boardsDir).path}/$_boardId';
    if (!mounted) return;
    final choice = await showModalBottomSheet<_InsertChoice>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ImportSheet(
        title: title,
        items: items,
        summary: summary,
        boardDir: boardDir,
        hasPdf: pdfOutcome != null,
        pdfPageCount: pdfOutcome?.pdf?.pageCount ?? 0,
        pdfRendered: pdfOutcome?.pdf?.rendered ?? true,
        pdfNote: pdfOutcome?.pdf?.note,
      ),
    );
    if (choice == null) return;
    switch (choice) {
      case _InsertChoice.currentPage:
        for (final item in items) {
          _controller.addElement(item.element);
        }
        await _controller.save();
        _setStatus('${items.length} item(s) added to this page.');
      case _InsertChoice.eachPageAsNewPage:
        // Only meaningful for PDF pages: group consecutive image items
        // per board page. Other items go on the current page first.
        _insertPdfPagesAsNewPages(items);
        await _controller.save();
        _setStatus('PDF pages added as new board pages.');
      case _InsertChoice.currentPageOnly:
        if (items.isNotEmpty) {
          _controller.addElement(items.first.element);
          await _controller.save();
          _setStatus('First page added to this page.');
        }
    }
  }

  void _insertPdfPagesAsNewPages(List<_SheetItem> items) {
    final images =
        items.map((i) => i.element).whereType<ImageElement>().toList();
    final others =
        items.map((i) => i.element).where((e) => e is! ImageElement).toList();
    for (final el in others) {
      _controller.addElement(el);
    }
    // First image stays on the current page; each further image gets a
    // fresh page.
    for (var i = 0; i < images.length; i++) {
      if (i > 0) _controller.newPage();
      _controller.addElement(images[i]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppStrings.t('import', locale),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          _button(Icons.photo_library_outlined, 'From gallery', _pickGallery),
          _button(Icons.photo_camera_outlined, 'From camera', _pickCamera),
          _button(Icons.folder_open_outlined,
              'From files (PDF / Office / text / SVG)', _pickFiles),
          _button(Icons.collections_outlined, 'Batch images', _pickGallery),
          _button(Icons.screenshot_outlined, 'Screenshot of board',
              _screenshot),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(),
            ),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _status!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 4),
          const Text(
            'Imported images are normal board images — strokes drawn on '
            'top are separate, so deleting annotations never touches the image.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Widget _button(IconData icon, String label, VoidCallback onPressed) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: OutlinedButton.icon(
          icon: Icon(icon, size: 18),
          label: Align(
            alignment: Alignment.centerLeft,
            child: Text(label),
          ),
          onPressed: _busy ? null : onPressed,
        ),
      );
}

enum _InsertChoice { currentPage, eachPageAsNewPage, currentPageOnly }

class _SheetItem {
  _SheetItem({
    required this.element,
    required this.label,
    this.thumbnailPath,
  });

  final BoardElement element;
  final String label;
  final String? thumbnailPath;
}

/// Bottom sheet listing what an import found, with insert choices.
class _ImportSheet extends StatelessWidget {
  const _ImportSheet({
    required this.title,
    required this.items,
    required this.summary,
    required this.boardDir,
    required this.hasPdf,
    required this.pdfPageCount,
    required this.pdfRendered,
    this.pdfNote,
  });

  final String title;
  final List<_SheetItem> items;
  final String summary;
  final String? boardDir;
  final bool hasPdf;
  final int pdfPageCount;
  final bool pdfRendered;
  final String? pdfNote;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(summary, style: Theme.of(context).textTheme.bodySmall),
            if (hasPdf)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  pdfRendered
                      ? 'PDF: $pdfPageCount page(s) rendered.'
                      : 'PDF: $pdfPageCount page(s) detected — rendered: no. '
                          '${pdfNote ?? ''}',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: Colors.orange.shade800),
                ),
              ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ListTile(
                    leading: _thumbnail(item),
                    title: Text(
                      item.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(item.element.type),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(_InsertChoice.currentPage),
              child: const Text('Insert as elements on this page'),
            ),
            if (hasPdf) ...[
              const SizedBox(height: 6),
              OutlinedButton(
                onPressed: () => Navigator.of(context)
                    .pop(_InsertChoice.eachPageAsNewPage),
                child: const Text('Each PDF page as a new board page'),
              ),
              const SizedBox(height: 6),
              OutlinedButton(
                onPressed: () => Navigator.of(context)
                    .pop(_InsertChoice.currentPageOnly),
                child: const Text('Insert current page only'),
              ),
            ],
            TextButton(
              onPressed: () => Navigator.of(context).pop(null),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _thumbnail(_SheetItem item) {
    if (item.thumbnailPath != null && boardDir != null) {
      final file = File('$boardDir/${item.thumbnailPath}');
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Image.file(
            file,
            width: 48,
            height: 48,
            fit: BoxFit.cover,
          ),
        );
      }
    }
    final icon = switch (item.element.type) {
      'text' => Icons.text_fields_outlined,
      'svg' => Icons.draw_outlined,
      'image' => Icons.image_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
    return CircleAvatar(child: Icon(icon, size: 20));
  }
}
