/// Registers the Media tool (Phase 7).
///
/// Call [registerMediaTools] once from `main.dart` (coordinator wiring).
/// The tool's panel is [MediaPanel]; the collaboration tool lives in
/// `features/collaboration/register.dart`.
library;

import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../../core/tools/tool_registry.dart';
import 'media_panel.dart';

void registerMediaTools() {
  AppStrings.register({
    'ar': {
      'mediaTool': 'وسائط',
      'media': 'الوسائط',
      'recordNarration': 'تسجيل تعليق صوتي',
      'recordLesson': 'تسجيل الدرس',
      'replayLesson': 'إعادة الدرس',
      'screenRecordingUnavailable':
          'تسجيل الشاشة غير متوفر في هذه النسخة — يحتاج إلى تدفق إذن نظام؛ التعليق الصوتي وإعادة الدرس يعملان دون اتصال.',
    },
    'en': {
      'mediaTool': 'Media',
      'media': 'Media',
      'recordNarration': 'Record narration',
      'recordLesson': 'Record lesson',
      'replayLesson': 'Replay lesson',
      'screenRecordingUnavailable':
          'Screen recording is not available in this build — it needs a system permission flow; voice narration and session replay work offline.',
    },
    'fr': {
      'mediaTool': 'Médias',
      'media': 'Médias',
      'recordNarration': 'Enregistrer une narration',
      'recordLesson': 'Enregistrer la leçon',
      'replayLesson': 'Rejouer la leçon',
      'screenRecordingUnavailable':
          'L’enregistrement d’écran n’est pas disponible dans cette version — il nécessite un flux d’autorisation système ; la narration vocale et la relecture fonctionnent hors ligne.',
    },
  });
  ToolRegistry.register(
    ToolDefinition(
      id: 'media',
      icon: Icons.perm_media_outlined,
      labelKey: 'mediaTool',
      feature: 'media',
      panelBuilder: (_, controller) => MediaPanel(controller: controller),
    ),
  );
}
