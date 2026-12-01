/// Shape tools: drag-to-create shapes with live preview and the shape
/// settings panel. Resize/rotate handles for the selected shape come
/// from BoardCanvas itself (`_buildSelectionHandles`).
///
/// Wiring (coordinator): place [ToolsOverlay] as the LAST child of the
/// board-size Stack inside BoardCanvas (the Stack that holds the
/// background painter and the elements painter) so it shares the board
/// coordinate space (2400 x 1600) and the InteractiveViewer transform.
/// Do NOT put it in `controller.canvasOverlays`: that slot renders in
/// screen space next to BoardCanvas, where board coordinates do not
/// apply.
/// The shape panel is the `panelBuilder` of the `shapes` tool.
library;

import 'package:flutter/material.dart';

import '../../core/localization/app_strings.dart';
import '../board/board_controller.dart';
import 'measure_tools.dart';
import 'shape_painter.dart';
import 'tools_logic.dart';
import 'tools_state.dart';

/// The overlay that lives on top of the board canvas.
///
/// Handles shape drag-creation (when the `shapes` tool is active) and
/// the ruler / protractor / compass overlays. Resize/rotate handles for
/// the selected shape are provided by BoardCanvas itself
/// (`_buildSelectionHandles`), so this overlay does not duplicate them.
class ToolsOverlay extends StatelessWidget {
  const ToolsOverlay({super.key, required this.controller});

  final BoardController controller;

  @override
  Widget build(BuildContext context) {
    // The overlay fills the board surface, so its own RenderBox maps
    // global pointer positions back to board coordinates.
    Offset toBoard(Offset global) {
      final box = context.findRenderObject() as RenderBox?;
      return box?.globalToLocal(global) ?? global;
    }

    return SizedBox(
      width: 2400,
      height: 1600,
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, ToolsState.instance]),
        builder: (context, _) {
          final tools = ToolsState.instance;
          final activeTool = controller.activeToolId ?? 'select';

          return Stack(
            children: [
              if (activeTool == 'shapes')
                _ShapeDrawLayer(controller: controller),
              if (tools.rulerVisible) RulerOverlay(toBoard: toBoard),
              if (tools.protractorVisible)
                ProtractorOverlay(toBoard: toBoard),
              if (tools.compassVisible)
                CompassOverlay(controller: controller, toBoard: toBoard),
            ],
          );
        },
      ),
    );
  }
}

/// Full-board gesture layer that creates a shape by dragging.
class _ShapeDrawLayer extends StatelessWidget {
  const _ShapeDrawLayer({required this.controller});

  final BoardController controller;

  @override
  Widget build(BuildContext context) {
    final tools = ToolsState.instance;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (details) {
        tools.setDragPreview(details.localPosition, details.localPosition);
      },
      onPanUpdate: (details) {
        tools.setDragPreview(tools.dragStart, details.localPosition);
      },
      onPanEnd: (_) {
        final start = tools.dragStart;
        final end = tools.dragCurrent;
        tools.setDragPreview(null, null);
        if (start == null || end == null) return;
        if ((end - start).distance < 4) return;
        controller.addElement(shapeFromDrag(
          shapeKind: tools.shapeKind,
          start: start,
          end: end,
          strokeColor: tools.shapeStrokeColor,
          fillColor: tools.shapeFillColor,
          strokeWidth: tools.shapeStrokeWidth,
          sides: tools.polygonSides,
          filled: tools.shapeFilled,
        ));
      },
      child: ListenableBuilder(
        listenable: tools,
        builder: (context, _) {
          final start = tools.dragStart;
          final end = tools.dragCurrent;
          if (start == null || end == null) {
            return const SizedBox.expand();
          }
          final preview = shapeFromDrag(
            shapeKind: tools.shapeKind,
            start: start,
            end: end,
            strokeColor: tools.shapeStrokeColor,
            fillColor: tools.shapeFillColor,
            strokeWidth: tools.shapeStrokeWidth,
            sides: tools.polygonSides,
            filled: tools.shapeFilled,
          );
          return CustomPaint(
            size: const Size(2400, 1600),
            painter: ShapePreviewPainter(preview),
          );
        },
      ),
    );
  }
}

/// Settings panel for the shape tool (fill, stroke, width, polygon sides).
class ShapePanel extends StatelessWidget {
  const ShapePanel({super.key, required this.controller});

  final BoardController controller;

  @override
  Widget build(BuildContext context) {
    final tools = ToolsState.instance;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                AppStrings.t('shapeTool', 'en', fallback: 'Shape'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final kind in kShapeKinds)
                    ChoiceChip(
                      label: Text(kShapeKindLabels[kind] ?? kind),
                      selected: tools.shapeKind == kind,
                      onSelected: (_) => tools.setShapeKind(kind),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                title: Text(
                  AppStrings.t('fillShape', 'en', fallback: 'Fill'),
                ),
                value: tools.shapeFilled,
                onChanged: (v) => tools.setShapeStyle(filled: v),
                contentPadding: EdgeInsets.zero,
              ),
              _ColorRow(
                label: AppStrings.t('strokeColor', 'en', fallback: 'Stroke'),
                value: tools.shapeStrokeColor,
                onPick: (c) => tools.setShapeStyle(strokeColor: c),
              ),
              if (tools.shapeFilled)
                _ColorRow(
                  label: AppStrings.t('fillColor', 'en', fallback: 'Fill'),
                  value: tools.shapeFillColor,
                  onPick: (c) => tools.setShapeStyle(fillColor: c),
                ),
              const SizedBox(height: 8),
              Text(
                '${AppStrings.t('thickness', 'en', fallback: 'Thickness')}: '
                '${tools.shapeStrokeWidth.toStringAsFixed(0)}',
              ),
              Slider(
                value: tools.shapeStrokeWidth,
                min: 1,
                max: 20,
                divisions: 19,
                onChanged: (v) => tools.setShapeStyle(strokeWidth: v),
              ),
              if (tools.shapeKind == 'polygon') ...[
                Text(
                  '${AppStrings.t('polygonSides', 'en', fallback: 'Sides')}: '
                  '${tools.polygonSides}',
                ),
                Slider(
                  value: tools.polygonSides.toDouble(),
                  min: 3,
                  max: 8,
                  divisions: 5,
                  onChanged: (v) =>
                      tools.setShapeStyle(sides: v.round()),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

const _kPalette = <int>[
  0xFF000000,
  0xFFFFFFFF,
  0xFFE53935,
  0xFF1E88E5,
  0xFF43A047,
  0xFFFFB300,
  0xFF8E24AA,
  0xFF00ACC1,
];

class _ColorRow extends StatelessWidget {
  const _ColorRow({
    required this.label,
    required this.value,
    required this.onPick,
  });

  final String label;
  final int value;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          children: [
            for (final c in _kPalette)
              GestureDetector(
                onTap: () => onPick(c),
                child: CircleAvatar(
                  radius: 14,
                  backgroundColor: Color(c),
                  child: value == c
                      ? Icon(
                          Icons.check,
                          size: 14,
                          color: c == 0xFFFFFFFF ? Colors.black : Colors.white,
                        )
                      : null,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
