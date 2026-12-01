/// Canvas rendering for elements imported by the import phase.
///
/// BoardCanvas does NOT know about these types, so the coordinator wires
/// this in with one line inside `_buildCustomElement` in
/// `lib/features/board/board_canvas.dart`:
///
/// ```dart
/// Widget _buildCustomElement(CustomElement element, BoardController controller) {
///   final imported = buildImportElementWidget(context, element, widget.boardDir);
///   if (imported != null) return imported;   // <-- add these two lines
///   // ... existing placeholder rendering ...
/// }
/// ```
///
/// Without that wiring, imported SVG elements still load (they are plain
/// [CustomElement]s) but render as the generic placeholder box.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/models/board_models.dart';

/// Returns the widget for an imported [CustomElement], or null when this
/// element is not an import-phase type and the canvas should use its
/// default rendering.
///
/// [boardDir] is the absolute board directory (`boards/<id>`) used to
/// resolve the relative asset path stored in `element.data['path']`.
Widget? buildImportElementWidget(
  BuildContext context,
  CustomElement element,
  String? boardDir,
) {
  switch (element.type) {
    case 'svg':
      return _buildSvgElement(context, element, boardDir);
    case 'docpage':
      return _buildDocPageElement(context, element, boardDir);
    default:
      return null;
  }
}

/// Minimal selection-aware wrapper. The real selection handling lives in
/// the canvas; this helper only draws the border when [selected].
Widget _selectedBorder(Widget child, {required bool selected}) => Container(
      decoration: selected
          ? BoxDecoration(
              border: Border.all(color: Colors.blue, width: 1.5),
            )
          : null,
      child: child,
    );

Widget _buildSvgElement(
  BuildContext context,
  CustomElement element,
  String? boardDir,
) {
  final path = element.data['path'] as String?;
  final selected = _isSelected(context, element.id);
  Widget child;
  if (boardDir != null && path != null && path.isNotEmpty) {
    final file = File('$boardDir/$path');
    child = file.existsSync()
        ? SvgPicture.file(
            file,
            fit: BoxFit.fill,
            placeholderBuilder: (_) =>
                const Center(child: CircularProgressIndicator()),
          )
        : _placeholder(Icons.broken_image, 'Missing SVG');
  } else {
    child = _placeholder(Icons.image_outlined, 'SVG');
  }
  return Positioned(
    left: element.x,
    top: element.y,
    width: element.width > 0 ? element.width : 200,
    height: element.height > 0 ? element.height : 120,
    child: _selectedBorder(child, selected: selected),
  );
}

/// 'docpage' elements are document pages imported as images: `data` holds
/// `imagePath` (relative to the board dir) and `sourceName`.
Widget _buildDocPageElement(
  BuildContext context,
  CustomElement element,
  String? boardDir,
) {
  final path = element.data['imagePath'] as String?;
  final selected = _isSelected(context, element.id);
  Widget child;
  if (boardDir != null && path != null && path.isNotEmpty) {
    final file = File('$boardDir/$path');
    child = file.existsSync()
        ? Image.file(file, fit: BoxFit.fill)
        : _placeholder(Icons.broken_image, 'Missing page image');
  } else {
    child = _placeholder(Icons.image_outlined, 'Document page');
  }
  return Positioned(
    left: element.x,
    top: element.y,
    width: element.width > 0 ? element.width : 200,
    height: element.height > 0 ? element.height : 120,
    child: _selectedBorder(child, selected: selected),
  );
}

Widget _placeholder(IconData icon, String label) => Container(
      color: Colors.grey.shade200,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.grey),
          Text(label, style: const TextStyle(color: Colors.grey)),
        ],
      ),
    );

/// Reads selection state without importing BoardController (which would
/// create a feature->feature dependency). The canvas passes selection via
/// an [InheritedWidget] if present; otherwise elements render unselected.
/// The coordinator's one-line wiring calls this builder from inside the
/// canvas, where selection is known — see the doc comment at the top.
bool _isSelected(BuildContext context, String elementId) {
  final scope = context
      .dependOnInheritedWidgetOfExactType<_ImportSelectionScope>();
  return scope?.selectedIds.contains(elementId) ?? false;
}

/// Optional scope the coordinator can wrap the canvas in so imported
/// elements can draw their selection border. Not required: without it,
/// imported elements simply render without a selection outline.
class ImportSelectionScope extends InheritedWidget {
  const ImportSelectionScope({
    super.key,
    required this.selectedIds,
    required super.child,
  });

  final Set<String> selectedIds;

  @override
  bool updateShouldNotify(covariant ImportSelectionScope oldWidget) =>
      oldWidget.selectedIds != selectedIds;
}

typedef _ImportSelectionScope = ImportSelectionScope;
