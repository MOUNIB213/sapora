/// Registers the import tools + strings. Called from main.dart:
///
/// ```dart
/// registerImportTools();
/// ```
library;

import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../../core/tools/tool_registry.dart';
import 'import_panel.dart';

void registerImportTools() {
  AppStrings.register({
    'ar': {
      'importTool': 'استيراد',
      'importGallery': 'من المعرض',
      'importCamera': 'من الكاميرا',
      'importFiles': 'من الملفات (PDF / Office / نص / SVG)',
      'importBatch': 'صور متعددة',
      'importScreenshot': 'لقطة للوحة',
      'importInsertHere': 'إدراج كعناصر في هذه الصفحة',
      'importEachPage': 'كل صفحة PDF كصفحة لوحة جديدة',
      'importFirstPageOnly': 'إدراج الصفحة الحالية فقط',
    },
    'en': {
      'importTool': 'Import',
      'importGallery': 'From gallery',
      'importCamera': 'From camera',
      'importFiles': 'From files (PDF / Office / text / SVG)',
      'importBatch': 'Batch images',
      'importScreenshot': 'Screenshot of board',
      'importInsertHere': 'Insert as elements on this page',
      'importEachPage': 'Each PDF page as a new board page',
      'importFirstPageOnly': 'Insert current page only',
    },
    'fr': {
      'importTool': 'Importer',
      'importGallery': 'Depuis la galerie',
      'importCamera': 'Depuis l’appareil photo',
      'importFiles': 'Depuis des fichiers (PDF / Office / texte / SVG)',
      'importBatch': 'Images en lot',
      'importScreenshot': 'Capture du tableau',
      'importInsertHere': 'Insérer comme éléments sur cette page',
      'importEachPage': 'Chaque page PDF comme nouvelle page',
      'importFirstPageOnly': 'Insérer la page actuelle seulement',
    },
  });

  ToolRegistry.register(
    ToolDefinition(
      id: 'import',
      icon: Icons.file_upload_outlined,
      labelKey: 'importTool',
      feature: 'import',
      panelBuilder: (context, controller) =>
          ImportPanel(controller: controller),
    ),
  );
}
