/// Registers the Collaborate tool (Phase 8).
///
/// Call [registerCollaborationTools] once from `main.dart` (coordinator
/// wiring). The tool's panel is a small card that opens the full
/// [CollaborationScreen]; the media tool lives in
/// `features/media/register.dart`.
library;

import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../../core/tools/tool_registry.dart';
import 'collaboration_screen.dart';

void registerCollaborationTools() {
  AppStrings.register({
    'ar': {
      'collaborateTool': 'تعاون',
      'collaborate': 'تعاون ومشاركة',
    },
    'en': {
      'collaborateTool': 'Collaborate',
      'collaborate': 'Collaborate & share',
    },
    'fr': {
      'collaborateTool': 'Collaborer',
      'collaborate': 'Collaborer et partager',
    },
  });
  ToolRegistry.register(
    ToolDefinition(
      id: 'collaborate',
      icon: Icons.group_outlined,
      labelKey: 'collaborateTool',
      feature: 'collaboration',
      panelBuilder: (context, controller) {
        final boardId = controller.currentBoard?.id;
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Share this board or check who can edit it.',
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                icon: const Icon(Icons.group_outlined),
                label: const Text('Collaborate & share'),
                onPressed: boardId == null
                    ? null
                    : () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                CollaborationScreen(boardId: boardId),
                          ),
                        );
                      },
              ),
            ],
          ),
        );
      },
    ),
  );
}
