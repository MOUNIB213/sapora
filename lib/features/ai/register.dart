/// AI feature registration.
///
/// Call [registerAiTools] once at startup (from `main.dart`, before
/// `runApp`) so the "AI Assistant" tool appears in the board toolbar and
/// its strings are available. Re-registering is safe: [ToolRegistry]
/// replaces a tool with the same id and [AppStrings.register] overwrites
/// the same keys.
library;

import 'package:flutter/material.dart';

import '../../core/tools/tool_registry.dart';
import 'ai_panel.dart';
import 'strings_ai.dart';

void registerAiTools() {
  registerAiStrings();
  ToolRegistry.register(
    ToolDefinition(
      id: 'ai',
      icon: Icons.auto_awesome_outlined,
      labelKey: 'aiAssistant',
      feature: 'ai',
      panelBuilder: (context, controller) =>
          AiPanelLauncher(controller: controller),
    ),
  );
}
