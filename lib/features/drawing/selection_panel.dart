/// Selection panel: actions for the current selection, shown when the
/// select tool is active and something is selected.
///
/// Copy / paste / delete / lock-unlock / group / ungroup / select-all.
/// Buttons enable only when they apply to the current selection.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/localization/app_strings.dart';
import '../../core/models/board_models.dart';
import '../../core/services/settings_service.dart';
import '../board/board_controller.dart';

class SelectionPanel extends StatelessWidget {
  const SelectionPanel({super.key, required this.controller});

  final BoardController controller;

  @override
  Widget build(BuildContext context) {
    final locale = _locale(context);
    final selected = controller.selectedElements;
    if (selected.isEmpty) return const SizedBox.shrink();

    final allLocked = selected.every((e) => e.locked);
    final anyGroup = selected.any(
      (e) => e is CustomElement && e.type == 'group',
    );

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _Action(
              icon: Icons.copy_outlined,
              label: AppStrings.t('copy', locale),
              onPressed: controller.copySelection,
            ),
            _Action(
              icon: Icons.paste_outlined,
              label: AppStrings.t('paste', locale),
              onPressed: controller.paste,
            ),
            _Action(
              icon: Icons.delete_outline,
              label: AppStrings.t('delete', locale),
              onPressed: controller.deleteSelection,
            ),
            _Action(
              icon: allLocked
                  ? Icons.lock_open_outlined
                  : Icons.lock_outline,
              label: AppStrings.t(
                allLocked ? 'unlock' : 'lock',
                locale,
              ),
              onPressed: () => controller.toggleLock(
                selected.map((e) => e.id).toList(),
              ),
            ),
            _Action(
              icon: Icons.group_work_outlined,
              label: AppStrings.t('group', locale),
              onPressed: selected.length >= 2 && !anyGroup
                  ? () => controller.group(
                        selected.map((e) => e.id).toList(),
                      )
                  : null,
            ),
            if (anyGroup)
              _Action(
                icon: Icons.group_off_outlined,
                label: AppStrings.t('ungroup', locale),
                onPressed: selected.length == 1
                    ? () => controller.ungroup(selected.first.id)
                    : null,
              ),
            _Action(
              icon: Icons.select_all_outlined,
              label: AppStrings.t('selectAll', locale),
              onPressed: controller.selectAll,
            ),
          ],
        ),
      ),
    );
  }

  /// Locale from the app settings when available (BoardScreen provides
  /// SettingsService above this panel); Arabic when used standalone.
  String _locale(BuildContext context) {
    try {
      return context.read<SettingsService>().locale;
    } catch (_) {
      return 'ar';
    }
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: TextButton.icon(
        icon: Icon(icon, size: 18),
        label: Text(label),
        onPressed: onPressed,
      ),
    );
  }
}
