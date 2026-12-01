/// Tool registry: how feature phases plug tools into the board toolbar
/// without editing shared files.
///
/// A phase registers its tools once (typically from its `register.dart`)
/// via [ToolRegistry.register]; [BoardScreen] builds the toolbar from
/// [ToolRegistry.tools]. Built-in tools (select / pen / eraser) are
/// registered here so the toolbar always has a baseline.
library;

import 'package:flutter/material.dart';

import '../../features/board/board_controller.dart';

/// One toolbar tool.
class ToolDefinition {
  const ToolDefinition({
    required this.id,
    required this.icon,
    required this.labelKey,
    required this.feature,
    required this.panelBuilder,
  });

  /// Stable id, e.g. 'select', 'pen', 'eraser', 'ai'.
  final String id;

  final IconData icon;

  /// Key into [AppStrings] for the toolbar label.
  final String labelKey;

  /// Feature that owns the tool ('core', 'drawing', 'import', 'ai', ...).
  final String feature;

  /// Builds the tool's side panel (color/size pickers, options, ...).
  /// Return a [SizedBox.shrink] when the tool has no panel.
  final Widget Function(BuildContext context, BoardController controller)
      panelBuilder;
}

class ToolRegistry {
  static final List<ToolDefinition> _tools = [
    ToolDefinition(
      id: 'select',
      icon: Icons.near_me_outlined,
      labelKey: 'selectTool',
      feature: 'core',
      panelBuilder: (_, __) => const SizedBox.shrink(),
    ),
    ToolDefinition(
      id: 'pen',
      icon: Icons.edit_outlined,
      labelKey: 'pen',
      feature: 'core',
      panelBuilder: (_, __) => const SizedBox.shrink(),
    ),
    ToolDefinition(
      id: 'eraser',
      icon: Icons.auto_fix_normal_outlined,
      labelKey: 'eraser',
      feature: 'core',
      panelBuilder: (_, __) => const SizedBox.shrink(),
    ),
  ];

  /// All registered tools, in registration order. Unmodifiable.
  static List<ToolDefinition> get tools => List.unmodifiable(_tools);

  /// Feature phases call this from their `register.dart`. Registering a
  /// tool with an id that already exists replaces it.
  static void register(ToolDefinition tool) {
    final index = _tools.indexWhere((t) => t.id == tool.id);
    if (index >= 0) {
      _tools[index] = tool;
    } else {
      _tools.add(tool);
    }
  }

  static void registerAll(Iterable<ToolDefinition> tools) {
    for (final tool in tools) {
      register(tool);
    }
  }

  static ToolDefinition? byId(String id) {
    for (final tool in _tools) {
      if (tool.id == id) return tool;
    }
    return null;
  }

  static List<ToolDefinition> byFeature(String feature) =>
      _tools.where((t) => t.feature == feature).toList();
}
