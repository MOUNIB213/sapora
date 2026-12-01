/// Export UI: tool panel + export dialog + backup section.
///
/// - [ExportPanel]: side panel for the Export tool (format / scope /
///   size / quality / background + Export + Share).
/// - [showExportDialog]: the same flow as a modal dialog (used from the
///   board overflow menu).
/// - [buildBackupSection]: Settings-adjacent backup/restore widget; the
///   coordinator adds it to SettingsScreen.
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../../core/services/board_store.dart';
import '../../core/services/export_service.dart';
import '../../core/services/pdf_service.dart';
import '../../features/board/board_controller.dart';

/// Side panel shown when the Export tool is active.
class ExportPanel extends StatefulWidget {
  const ExportPanel({super.key, required this.controller});

  final BoardController controller;

  @override
  State<ExportPanel> createState() => _ExportPanelState();
}

class _ExportPanelState extends State<ExportPanel> {
  ExportOptions _options = const ExportOptions();
  bool _busy = false;
  double _progress = 0;
  String? _result;
  File? _lastFile;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final board = widget.controller.currentBoard;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppStrings.t('export', locale),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          _ExportOptionsForm(
            options: _options,
            pageCount: board?.pages.length ?? 0,
            onChanged: (o) => setState(() => _options = o),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.file_download_outlined),
            label: const Text('Export'),
            onPressed: _busy || board == null ? null : _export,
          ),
          if (_lastFile != null) ...[
            const SizedBox(height: 6),
            OutlinedButton.icon(
              icon: const Icon(Icons.share_outlined),
              label: const Text('Share file'),
              onPressed: _busy ? null : _share,
            ),
          ],
          if (_busy)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(value: _progress),
            ),
          if (_result != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _result!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _export() async {
    final board = widget.controller.currentBoard;
    if (board == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _result = null;
      _lastFile = null;
    });
    try {
      final result = await ExportService().exportBoard(
        board,
        _options,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      _lastFile = result.file;
      if (mounted) {
        setState(() {
          _result =
              'Exported ${result.pageCount} page(s) to:\n${result.path}';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _result = 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    if (_lastFile == null) return;
    try {
      await ExportService().shareFile(_lastFile!);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Share failed: $e')),
        );
      }
    }
  }
}

/// The export dialog (same options as the panel, as a modal).
Future<ExportResult?> showExportDialog(
  BuildContext context,
  BoardController controller,
) async {
  final board = controller.currentBoard;
  if (board == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Open a board first to export it.')),
    );
    return null;
  }
  return showDialog<ExportResult>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _ExportDialog(controller: controller),
  );
}

class _ExportDialog extends StatefulWidget {
  const _ExportDialog({required this.controller});

  final BoardController controller;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  ExportOptions _options = const ExportOptions();
  bool _busy = false;
  double _progress = 0;
  String? _result;

  @override
  Widget build(BuildContext context) {
    final board = widget.controller.currentBoard!;
    return AlertDialog(
      title: const Text('Export board'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ExportOptionsForm(
              options: _options,
              pageCount: board.pages.length,
              onChanged: (o) => setState(() => _options = o),
            ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(value: _progress),
              ),
            if (_result != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_result!),
              ),
            const SizedBox(height: 8),
            const Text(
              'PDF: strokes and shapes export as vectors; Arabic text '
              'needs an embedded Arabic font to render correctly '
              '(Latin text is fine). SVG elements export as placeholders '
              'in PDF; PPTX slides embed a rendered image of each page.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : () => Navigator.of(context).pop(null),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: _busy ? null : _export,
          child: const Text('Export'),
        ),
      ],
    );
  }

  Future<void> _export() async {
    final board = widget.controller.currentBoard;
    if (board == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _result = null;
    });
    try {
      final result = await ExportService().exportBoard(
        board,
        _options,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (mounted) {
        setState(() {
          _result = 'Saved to:\n${result.path}';
        });
        Navigator.of(context).pop(result);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported to ${result.path}')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _result = 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// Shared options form used by the panel and the dialog.
class _ExportOptionsForm extends StatelessWidget {
  const _ExportOptionsForm({
    required this.options,
    required this.pageCount,
    required this.onChanged,
  });

  final ExportOptions options;
  final int pageCount;
  final ValueChanged<ExportOptions> onChanged;

  ExportOptions _copy({
    ExportFormat? format,
    ExportScope? scope,
    PdfPageSize? pageSize,
    ExportQuality? quality,
    bool? includeBackground,
  }) =>
      ExportOptions(
        format: format ?? options.format,
        scope: scope ?? options.scope,
        pageSize: pageSize ?? options.pageSize,
        quality: quality ?? options.quality,
        includeBackground: includeBackground ?? options.includeBackground,
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<ExportFormat>(
          value: options.format,
          decoration: const InputDecoration(labelText: 'Format'),
          items: [
            for (final f in ExportFormat.values)
              DropdownMenuItem(value: f, child: Text(f.label)),
          ],
          onChanged: (f) {
            if (f != null) onChanged(_copy(format: f));
          },
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<ExportScope>(
          value: options.scope,
          decoration: const InputDecoration(labelText: 'Scope'),
          items: const [
            DropdownMenuItem(
              value: ExportScope.currentPage,
              child: Text('This page'),
            ),
            DropdownMenuItem(
              value: ExportScope.allPages,
              child: Text('All pages'),
            ),
          ],
          onChanged: (s) {
            if (s != null) onChanged(_copy(scope: s));
          },
        ),
        if (options.format == ExportFormat.pdf) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<PdfPageSize>(
            value: options.pageSize,
            decoration: const InputDecoration(labelText: 'Page size'),
            items: [
              for (final s in PdfPageSize.values)
                DropdownMenuItem(value: s, child: Text(s.label)),
            ],
            onChanged: (s) {
              if (s != null) onChanged(_copy(pageSize: s));
            },
          ),
        ],
        if (options.format == ExportFormat.png ||
            options.format == ExportFormat.jpg ||
            options.format == ExportFormat.pptx) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<ExportQuality>(
            value: options.quality,
            decoration: const InputDecoration(labelText: 'Quality'),
            items: [
              for (final q in ExportQuality.values)
                DropdownMenuItem(value: q, child: Text(q.label)),
            ],
            onChanged: (q) {
              if (q != null) onChanged(_copy(quality: q));
            },
          ),
        ],
        const SizedBox(height: 4),
        SwitchListTile(
          title: const Text('Include board background'),
          subtitle: const Text('Off: white / transparent background'),
          value: options.includeBackground,
          onChanged: (v) => onChanged(_copy(includeBackground: v)),
        ),
        Text(
          '$pageCount page(s) in this board',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

// --- Backup ---------------------------------------------------------------

/// Backup / restore section for Settings. The coordinator adds it to
/// SettingsScreen, e.g. `buildBackupSection()` inside the settings list.
Widget buildBackupSection({BoardStore? store}) =>
    _BackupSection(store: store ?? BoardStore());

class _BackupSection extends StatefulWidget {
  const _BackupSection({required this.store});

  final BoardStore store;

  @override
  State<_BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends State<_BackupSection> {
  bool _busy = false;
  String? _status;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Backup & restore',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Backup saves all boards and their images into one ZIP file. '
              'Restore re-imports them; corrupt entries are skipped and '
              'reported.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.backup_outlined),
                    label: const Text('Backup all'),
                    onPressed: _busy ? null : _backup,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.restore_outlined),
                    label: const Text('Restore backup'),
                    onPressed: _busy ? null : _restore,
                  ),
                ),
              ],
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_status!),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _backup() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final service = ExportService(store: widget.store);
      final file = await service.backupAll();
      setState(() => _status = 'Backup saved to:\n${file.path}');
      await service.shareFile(file, subject: 'SmartBoard backup');
    } catch (e) {
      setState(() => _status = 'Backup failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (result == null || result.files.single.path == null) {
        setState(() => _status = 'Restore cancelled.');
        return;
      }
      final report = await ExportService(store: widget.store)
          .restoreBackup(File(result.files.single.path!));
      setState(() => _status = _reportText(report));
    } catch (e) {
      setState(() => _status = 'Restore failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _reportText(RestoreReport report) {
    final buf = StringBuffer(report.summary);
    if (report.imported.isNotEmpty) {
      buf.write('\nImported: ${report.imported.join(', ')}');
    }
    if (report.skipped.isNotEmpty) {
      buf.write('\nSkipped: ${report.skipped.join(', ')}');
    }
    if (report.errors.isNotEmpty) {
      buf.write('\n${report.errors.join('\n')}');
    }
    return buf.toString();
  }
}
