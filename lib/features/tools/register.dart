/// Registers the geometry/math tools and the presentation tool.
///
/// Called once from main.dart (or from the feature's screen):
/// `registerTools();`
library;

import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../../core/tools/tool_registry.dart';
import '../presentation/presentation_screen.dart';
import 'equation_editor.dart';
import 'flowchart_mindmap.dart';
import 'graph_tools.dart';
import 'measure_tools.dart';
import 'shape_tools.dart';
import 'table_tools.dart';
import 'tools_state.dart';

void registerTools() {
  AppStrings.register(const {
    'ar': {
      'shapeTool': 'الأشكال',
      'fillShape': 'تعبئة',
      'strokeColor': 'لون الحد',
      'fillColor': 'لون التعبئة',
      'polygonSides': 'الأضلاع',
      'measureTool': 'أدوات القياس',
      'equationTool': 'معادلة',
      'graphTool': 'رسم بياني',
      'tableTool': 'جدول',
      'flowchartTool': 'مخطط انسيابي',
      'mindmapTool': 'خريطة ذهنية',
      'presentTool': 'عرض تقديمي',
      'startPresentation': 'بدء العرض التقديمي',
      'insertTable': 'إدراج جدول',
      'insertGraph': 'إدراج رسم بياني',
      'insertAxes': 'إدراج محاور',
      'insertMindmap': 'إدراج خريطة ذهنية',
    },
    'en': {
      'shapeTool': 'Shapes',
      'fillShape': 'Fill',
      'strokeColor': 'Stroke colour',
      'fillColor': 'Fill colour',
      'polygonSides': 'Sides',
      'measureTool': 'Measure',
      'equationTool': 'Equation',
      'graphTool': 'Graph',
      'tableTool': 'Table',
      'flowchartTool': 'Flowchart',
      'mindmapTool': 'Mind map',
      'presentTool': 'Present',
      'startPresentation': 'Start presentation',
      'insertTable': 'Insert table',
      'insertGraph': 'Insert function graph',
      'insertAxes': 'Insert coordinate axes',
      'insertMindmap': 'Insert mind map',
    },
    'fr': {
      'shapeTool': 'Formes',
      'fillShape': 'Remplissage',
      'strokeColor': 'Couleur du trait',
      'fillColor': 'Couleur de remplissage',
      'polygonSides': 'Côtés',
      'measureTool': 'Mesure',
      'equationTool': 'Équation',
      'graphTool': 'Graphique',
      'tableTool': 'Tableau',
      'flowchartTool': 'Organigramme',
      'mindmapTool': 'Carte mentale',
      'presentTool': 'Présenter',
      'startPresentation': 'Démarrer la présentation',
      'insertTable': 'Insérer un tableau',
      'insertGraph': 'Insérer un graphique',
      'insertAxes': 'Insérer des axes',
      'insertMindmap': 'Insérer une carte mentale',
    },
  });

  ToolRegistry.registerAll([
    ToolDefinition(
      id: 'shapes',
      icon: Icons.category_outlined,
      labelKey: 'shapeTool',
      feature: 'tools',
      panelBuilder: (context, controller) =>
          ShapePanel(controller: controller),
    ),
    ToolDefinition(
      id: 'measure',
      icon: Icons.straighten_outlined,
      labelKey: 'measureTool',
      feature: 'tools',
      panelBuilder: (context, controller) =>
          MeasurePanel(controller: controller),
    ),
    ToolDefinition(
      id: 'equation',
      icon: Icons.functions,
      labelKey: 'equationTool',
      feature: 'tools',
      panelBuilder: (context, controller) => _ActionPanel(
        labelKey: 'equationTool',
        onPressed: () => showEquationEditor(context, controller),
      ),
    ),
    ToolDefinition(
      id: 'graph',
      icon: Icons.show_chart,
      labelKey: 'graphTool',
      feature: 'tools',
      panelBuilder: (context, controller) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              onPressed: () => showGraphDialog(context, controller),
              child: const Text('Insert function graph'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => insertAxesElement(controller),
              child: const Text('Insert coordinate axes'),
            ),
          ],
        ),
      ),
    ),
    ToolDefinition(
      id: 'table',
      icon: Icons.table_chart_outlined,
      labelKey: 'tableTool',
      feature: 'tools',
      panelBuilder: (context, controller) => _ActionPanel(
        labelKey: 'insertTable',
        onPressed: () => insertTableElement(controller, rows: 3, cols: 3),
      ),
    ),
    ToolDefinition(
      id: 'flowchart',
      icon: Icons.account_tree_outlined,
      labelKey: 'flowchartTool',
      feature: 'tools',
      panelBuilder: (context, controller) =>
          FlowchartPanel(controller: controller),
    ),
    ToolDefinition(
      id: 'mindmap',
      icon: Icons.hub_outlined,
      labelKey: 'mindmapTool',
      feature: 'tools',
      panelBuilder: (context, controller) => _ActionPanel(
        labelKey: 'insertMindmap',
        onPressed: () => insertMindMapElement(controller),
      ),
    ),
    ToolDefinition(
      id: 'present',
      icon: Icons.present_to_all,
      labelKey: 'presentTool',
      feature: 'presentation',
      panelBuilder: (context, controller) => Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton.icon(
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PresentationScreen(controller: controller),
              ),
            );
          },
          icon: const Icon(Icons.play_arrow),
          label: const Text('Start presentation'),
        ),
      ),
    ),
  ]);
}

/// A one-button panel used by the action-style tools.
class _ActionPanel extends StatelessWidget {
  const _ActionPanel({required this.labelKey, required this.onPressed});

  final String labelKey;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: FilledButton(
        onPressed: onPressed,
        child: Text(AppStrings.t(labelKey, 'en')),
      ),
    );
  }
}

/// Convenience accessor for the shared tools state.
ToolsState get toolsState => ToolsState.instance;
