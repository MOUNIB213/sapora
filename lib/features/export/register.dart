/// Registers the export tools + strings. Called from main.dart:
///
/// ```dart
/// registerExportTools();
/// ```
library;

import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../../core/tools/tool_registry.dart';
import 'export_panel.dart';

void registerExportTools() {
  AppStrings.register({
    'ar': {
      'exportTool': 'تصدير',
      'exportFormat': 'الصيغة',
      'exportScope': 'النطاق',
      'exportThisPage': 'هذه الصفحة',
      'exportAllPages': 'كل الصفحات',
      'exportPageSize': 'حجم الصفحة',
      'exportQuality': 'الجودة',
      'exportIncludeBackground': 'تضمين خلفية اللوحة',
      'backupRestore': 'نسخ احتياطي واستعادة',
      'backupAll': 'نسخ احتياطي للكل',
      'restoreBackup': 'استعادة نسخة احتياطية',
    },
    'en': {
      'exportTool': 'Export',
      'exportFormat': 'Format',
      'exportScope': 'Scope',
      'exportThisPage': 'This page',
      'exportAllPages': 'All pages',
      'exportPageSize': 'Page size',
      'exportQuality': 'Quality',
      'exportIncludeBackground': 'Include board background',
      'backupRestore': 'Backup & restore',
      'backupAll': 'Backup all',
      'restoreBackup': 'Restore backup',
    },
    'fr': {
      'exportTool': 'Exporter',
      'exportFormat': 'Format',
      'exportScope': 'Portée',
      'exportThisPage': 'Cette page',
      'exportAllPages': 'Toutes les pages',
      'exportPageSize': 'Taille de page',
      'exportQuality': 'Qualité',
      'exportIncludeBackground': 'Inclure l’arrière-plan',
      'backupRestore': 'Sauvegarde et restauration',
      'backupAll': 'Tout sauvegarder',
      'restoreBackup': 'Restaurer une sauvegarde',
    },
  });

  ToolRegistry.register(
    ToolDefinition(
      id: 'export',
      icon: Icons.file_download_outlined,
      labelKey: 'exportTool',
      feature: 'export',
      panelBuilder: (context, controller) =>
          ExportPanel(controller: controller),
    ),
  );
}
