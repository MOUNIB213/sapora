/// Single dispatch point for tools-feature custom elements.
///
/// The coordinator wires this into BoardCanvas's `_buildCustomElement`
/// (see the wiring note in the phase report): when it returns a widget,
/// that widget renders instead of the placeholder box. Returns null for
/// element types this feature does not own.
///
/// Interactive widgets (table editor, mind-map editor, equation editor)
/// read the [BoardController] from Provider; when no controller is in
/// scope they render read-only.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models/board_models.dart';
import '../board/board_controller.dart';
import 'equation_editor.dart';
import 'flowchart_mindmap.dart';
import 'graph_tools.dart';
import 'table_tools.dart';

/// Builds the board widget for a tools-feature [CustomElement], or null
/// when [element] is not one of this feature's types.
Widget? buildToolsCustomWidget(
  BuildContext context,
  CustomElement element,
  String boardDir,
) {
  switch (element.type) {
    case 'equation':
      return _Tappable(
        onTap: () {
          final controller = _controllerOf(context);
          if (controller != null) {
            showEquationEditor(context, controller, existing: element);
          }
        },
        child: buildEquationWidget(element),
      );
    case 'graph':
      return _Tappable(
        onTap: () {
          final controller = _controllerOf(context);
          if (controller != null) {
            showGraphDialog(context, controller, existing: element);
          }
        },
        child: buildGraphWidget(element),
      );
    case 'axes':
      return buildAxesWidget(element);
    case 'table':
      return buildTableWidget(
        context,
        element,
        onTap: () {
          final controller = _controllerOf(context);
          if (controller != null) {
            showTableEditor(context, controller, element);
          }
        },
      );
    case 'mindmap':
      final controller = _controllerOf(context);
      if (controller == null) {
        return const Center(child: Text('Mind map'));
      }
      return MindMapWidget(element: element, controller: controller);
    default:
      return null;
  }
}

/// Reads the [BoardController] from Provider, or null when the widget
/// tree has no controller in scope (e.g. a bare test harness).
BoardController? _controllerOf(BuildContext context) {
  try {
    return Provider.of<BoardController>(context, listen: false);
  } catch (_) {
    return null;
  }
}

/// Wraps a child so a tap opens its editor without fighting the canvas
/// tap-to-select gesture (the canvas still selects the element first).
class _Tappable extends StatelessWidget {
  const _Tappable({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTap: onTap,
      child: child,
    );
  }
}
