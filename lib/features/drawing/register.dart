/// Drawing tools registration (SmartBoard AI phases 1–2).
///
/// Call [registerDrawingTools] once at startup (from `main.dart` — the
/// coordinator wires that call). It registers the pen family, the hand
/// (pan) tool, and replaces the built-in select / eraser tools with the
/// versions that carry the drawing panels. It also registers the
/// drawing strings for ar/en/fr.
library;

import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../../core/tools/tool_registry.dart';
import '../board/board_controller.dart';
import 'pen_panel.dart';
import 'selection_panel.dart';

Widget _penPanel(BuildContext context, BoardController controller) =>
    PenPanel(controller: controller);

Widget _eraserPanel(BuildContext context, BoardController controller) =>
    EraserPanel(controller: controller);

Widget _selectionPanel(BuildContext context, BoardController controller) =>
    SelectionPanel(controller: controller);

Widget _noPanel(BuildContext context, BoardController controller) =>
    const SizedBox.shrink();

void registerDrawingTools() {
  AppStrings.register({
    'ar': {
      'handTool': 'يد (تحريك)',
      'customColor': 'لون مخصص',
      'savePalette': 'حفظ اللوحة الحالية',
      'eraserSize': 'حجم الممحاة',
      'objectEraser': 'ممحاة العناصر',
      'eraseAllStrokes': 'مسح كل الخطوط',
      'eraseAllStrokesConfirm':
          'سيتم حذف جميع الخطوط في هذه الصفحة. الأشكال والنصوص والصور ستبقى.',
      'saveVersion': 'حفظ نسخة',
      'versions': 'النسخ المحفوظة',
      'restore': 'استعادة',
      'versionLabel': 'اسم النسخة',
      'moveLeft': 'نقل لليسار',
      'moveRight': 'نقل لليمين',
      'duplicatePage': 'تكرار الصفحة',
      'renamePage': 'إعادة تسمية الصفحة',
    },
    'en': {
      'handTool': 'Hand (pan)',
      'customColor': 'Custom color',
      'savePalette': 'Save current palette',
      'eraserSize': 'Eraser size',
      'objectEraser': 'Object eraser',
      'eraseAllStrokes': 'Erase all strokes',
      'eraseAllStrokesConfirm':
          'All strokes on this page will be deleted. Shapes, text and images stay.',
      'saveVersion': 'Save version',
      'versions': 'Saved versions',
      'restore': 'Restore',
      'versionLabel': 'Version name',
      'moveLeft': 'Move left',
      'moveRight': 'Move right',
      'duplicatePage': 'Duplicate page',
      'renamePage': 'Rename page',
    },
    'fr': {
      'handTool': 'Main (déplacer)',
      'customColor': 'Couleur personnalisée',
      'savePalette': 'Enregistrer la palette actuelle',
      'eraserSize': 'Taille de la gomme',
      'objectEraser': 'Gomme d’objets',
      'eraseAllStrokes': 'Effacer tous les traits',
      'eraseAllStrokesConfirm':
          'Tous les traits de cette page seront supprimés. Les formes, textes et images restent.',
      'saveVersion': 'Enregistrer une version',
      'versions': 'Versions enregistrées',
      'restore': 'Restaurer',
      'versionLabel': 'Nom de la version',
      'moveLeft': 'Déplacer à gauche',
      'moveRight': 'Déplacer à droite',
      'duplicatePage': 'Dupliquer la page',
      'renamePage': 'Renommer la page',
    },
  });

  ToolRegistry.registerAll([
    ToolDefinition(
      id: 'select',
      icon: Icons.near_me_outlined,
      labelKey: 'selectTool',
      feature: 'drawing',
      panelBuilder: _selectionPanel,
    ),
    ToolDefinition(
      id: 'hand',
      icon: Icons.pan_tool_outlined,
      labelKey: 'handTool',
      feature: 'drawing',
      panelBuilder: _noPanel,
    ),
    ToolDefinition(
      id: 'pen',
      icon: Icons.edit_outlined,
      labelKey: 'pen',
      feature: 'drawing',
      panelBuilder: _penPanel,
    ),
    ToolDefinition(
      id: 'ink',
      icon: Icons.brush_outlined,
      labelKey: 'ink',
      feature: 'drawing',
      panelBuilder: _penPanel,
    ),
    ToolDefinition(
      id: 'pencil',
      icon: Icons.create_outlined,
      labelKey: 'pencil',
      feature: 'drawing',
      panelBuilder: _penPanel,
    ),
    ToolDefinition(
      id: 'calligraphy',
      icon: Icons.draw_outlined,
      labelKey: 'calligraphy',
      feature: 'drawing',
      panelBuilder: _penPanel,
    ),
    ToolDefinition(
      id: 'highlighter',
      icon: Icons.highlight_outlined,
      labelKey: 'highlighter',
      feature: 'drawing',
      panelBuilder: _penPanel,
    ),
    ToolDefinition(
      id: 'neon',
      icon: Icons.lightbulb_outline,
      labelKey: 'neon',
      feature: 'drawing',
      panelBuilder: _penPanel,
    ),
    ToolDefinition(
      id: 'smart',
      icon: Icons.auto_awesome_outlined,
      labelKey: 'smart',
      feature: 'drawing',
      panelBuilder: _penPanel,
    ),
    ToolDefinition(
      id: 'eraser',
      icon: Icons.auto_fix_normal_outlined,
      labelKey: 'eraser',
      feature: 'drawing',
      panelBuilder: _eraserPanel,
    ),
  ]);
}
