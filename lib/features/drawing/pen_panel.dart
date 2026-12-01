/// Pen panel (shown when a pen tool is active) and eraser panel.
///
/// Pen panel: preset palette + custom color (flutter_colorpicker) +
/// saved palettes from [SettingsService], thickness slider (1–30) and
/// opacity slider (0.1–1.0).
///
/// Eraser panel: size presets (S/M/L/XL), object-eraser toggle and an
/// "erase all strokes" button.
library;

import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:provider/provider.dart';

import '../../core/localization/app_strings.dart';
import '../../core/services/settings_service.dart';
import '../board/board_controller.dart';

class PenPanel extends StatelessWidget {
  const PenPanel({super.key, required this.controller});

  final BoardController controller;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final locale = settings.locale;
    final currentColor = controller.currentColor;

    return _PanelContainer(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                AppStrings.t('color', locale),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const Spacer(),
              TextButton.icon(
                icon: const Icon(Icons.colorize_outlined, size: 18),
                label: Text(AppStrings.t('customColor', locale)),
                onPressed: () => _showCustomColorPicker(context, settings),
              ),
              IconButton(
                icon: const Icon(Icons.bookmark_add_outlined),
                tooltip: AppStrings.t('savePalette', locale),
                onPressed: () => _saveCurrentPalette(context, settings),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final colorValue in SettingsService.defaultPalette)
                _ColorDot(
                  color: Color(colorValue),
                  selected: currentColor.toARGB32() == colorValue,
                  onTap: () => controller.setPen(color: Color(colorValue)),
                ),
            ],
          ),
          for (var i = 0; i < settings.savedPalettes.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  for (final colorValue in settings.savedPalettes[i])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _ColorDot(
                        color: Color(colorValue),
                        selected: currentColor.toARGB32() == colorValue,
                        onTap: () =>
                            controller.setPen(color: Color(colorValue)),
                      ),
                    ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    tooltip: AppStrings.t('delete', locale),
                    onPressed: () => settings.removeSavedPalette(i),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 90,
                child: Text(
                  '${AppStrings.t('thickness', locale)} '
                  '${controller.currentWidth.toStringAsFixed(0)}',
                ),
              ),
              Expanded(
                child: Slider(
                  value: controller.currentWidth,
                  min: 1,
                  max: 30,
                  divisions: 29,
                  onChanged: (v) => controller.setPen(width: v),
                ),
              ),
            ],
          ),
          Row(
            children: [
              SizedBox(
                width: 90,
                child: Text(
                  '${AppStrings.t('opacity', locale)} '
                  '${controller.currentOpacity.toStringAsFixed(2)}',
                ),
              ),
              Expanded(
                child: Slider(
                  value: controller.currentOpacity,
                  min: 0.1,
                  max: 1,
                  divisions: 18,
                  onChanged: (v) => controller.setPen(opacity: v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showCustomColorPicker(
    BuildContext context,
    SettingsService settings,
  ) async {
    var picked = controller.currentColor;
    final locale = settings.locale;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppStrings.t('customColor', locale)),
        content: SingleChildScrollView(
          child: ColorPicker(
            pickerColor: controller.currentColor,
            onColorChanged: (color) => picked = color,
            enableAlpha: true,
            displayThumbColor: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(AppStrings.t('cancel', locale)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(AppStrings.t('ok', locale)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      controller.setPen(color: picked);
    }
  }

  Future<void> _saveCurrentPalette(
    BuildContext context,
    SettingsService settings,
  ) async {
    final current = [
      ...SettingsService.defaultPalette,
      controller.currentColor.toARGB32(),
    ];
    await settings.addSavedPalette(current);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.t('saved', settings.locale))),
      );
    }
  }
}

class EraserPanel extends StatelessWidget {
  const EraserPanel({super.key, required this.controller});

  final BoardController controller;

  static const List<(String, double)> sizes = [
    ('S', 8),
    ('M', 16),
    ('L', 32),
    ('XL', 56),
  ];

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final locale = settings.locale;
    return _PanelContainer(
      child: Row(
        children: [
          Text(
            AppStrings.t('eraserSize', locale),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(width: 8),
          for (final (label, radius) in sizes)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: ChoiceChip(
                label: Text(label),
                selected: controller.eraserRadius == radius,
                onSelected: (_) => controller.setEraser(radius: radius),
              ),
            ),
          const SizedBox(width: 8),
          FilterChip(
            label: Text(AppStrings.t('objectEraser', locale)),
            selected: controller.objectEraserMode,
            onSelected: (value) =>
                controller.setEraser(objectMode: value),
          ),
          const Spacer(),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            label: Text(AppStrings.t('eraseAllStrokes', locale)),
            onPressed: () => _confirmEraseAll(context, locale),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmEraseAll(BuildContext context, String locale) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppStrings.t('eraseAllStrokes', locale)),
        content: Text(AppStrings.t('eraseAllStrokesConfirm', locale)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(AppStrings.t('cancel', locale)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(AppStrings.t('delete', locale)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      controller.eraseAllStrokes();
    }
  }
}

class _PanelContainer extends StatelessWidget {
  const _PanelContainer({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: child,
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: CircleAvatar(
        backgroundColor: color,
        radius: 16,
        child: selected
            ? Icon(
                Icons.check,
                size: 16,
                color: color.toARGB32() == 0xFFFFFFFF
                    ? Colors.black
                    : Colors.white,
              )
            : null,
      ),
    );
  }
}
