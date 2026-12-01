/// Editable tables.
///
/// Inserts [CustomElement]s of type `'table'` with
/// `data = {rows, cols, cells: List<List<String>>}`. Tapping a table on
/// the board opens [showTableEditor]; the board rendering is
/// [buildTableWidget].
library;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';
import '../board/board_controller.dart';
import 'tools_logic.dart';

const _uuid = Uuid();

/// Inserts a table element with [rows] x [cols] empty cells.
CustomElement insertTableElement(
  BoardController controller, {
  int rows = 3,
  int cols = 3,
}) {
  final cells = List<List<String>>.generate(
    rows,
    (_) => List<String>.filled(cols, ''),
  );
  final element = CustomElement(
    id: _uuid.v4(),
    type: 'table',
    x: 500,
    y: 400,
    width: 120.0 * cols,
    height: 48.0 * rows,
    data: {'rows': rows, 'cols': cols, 'cells': cells},
  );
  controller.addElement(element);
  return element;
}

/// Reads the cells matrix out of a table element's data.
List<List<String>> tableCellsOf(CustomElement element) {
  final raw = element.data['cells'];
  if (raw is! List) return const [];
  return raw
      .whereType<List>()
      .map((row) => row.map((c) => c?.toString() ?? '').toList())
      .toList();
}

/// Shows the table editor dialog for [element].
Future<void> showTableEditor(
  BuildContext context,
  BoardController controller,
  CustomElement element,
) async {
  var cells = tableCellsOf(element);
  if (cells.isEmpty) {
    cells = List.generate(2, (_) => List.filled(2, ''));
  }
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        void commit() {
          controller.updateElementWithHistory(
            element.copyWith(data: {
              'rows': cells.length,
              'cols': cells.isEmpty ? 0 : cells.first.length,
              'cells': cells,
            }),
          );
        }

        return AlertDialog(
          title: const Text('Edit table'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 560,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Table(
                      defaultColumnWidth: const FixedColumnWidth(140),
                      border: TableBorder.all(color: Colors.grey),
                      children: [
                        for (var r = 0; r < cells.length; r++)
                          TableRow(
                            children: [
                              for (var c = 0;
                                  c < cells[r].length;
                                  c++)
                                Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: TextField(
                                    key: ValueKey('cell-$r-$c'),
                                    controller: TextEditingController(
                                      text: cells[r][c],
                                    ),
                                    decoration: const InputDecoration(
                                      border: InputBorder.none,
                                      isDense: true,
                                    ),
                                    onChanged: (v) => cells[r][c] = v,
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () =>
                            setState(() => cells = addTableRow(cells)),
                        icon: const Icon(Icons.add),
                        label: const Text('Add row'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => setState(
                          () => cells =
                              removeTableRow(cells, cells.length - 1),
                        ),
                        icon: const Icon(Icons.remove),
                        label: const Text('Remove row'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            setState(() => cells = addTableColumn(cells)),
                        icon: const Icon(Icons.add),
                        label: const Text('Add column'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => setState(
                          () => cells = removeTableColumn(
                            cells,
                            cells.first.length - 1,
                          ),
                        ),
                        icon: const Icon(Icons.remove),
                        label: const Text('Remove column'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                commit();
                Navigator.of(context).pop();
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    ),
  );
}

/// Renders a 'table' [CustomElement] on the board.
///
/// The widget itself is read-only; tapping it opens the editor (the
/// tap handler is attached by [buildTableWidget] when a controller is
/// available through Provider).
Widget buildTableWidget(
  BuildContext context,
  CustomElement element, {
  VoidCallback? onTap,
}) {
  final cells = tableCellsOf(element);
  if (cells.isEmpty) {
    return const Center(child: Text('Empty table'));
  }
  return GestureDetector(
    onTap: onTap,
    child: Container(
      color: Colors.white,
      child: Table(
        border: TableBorder.all(color: Colors.black87, width: 1.2),
        children: [
          for (var r = 0; r < cells.length; r++)
            TableRow(
              decoration: r == 0
                  ? BoxDecoration(color: Colors.blue.shade50)
                  : null,
              children: [
                for (var c = 0; c < cells[r].length; c++)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Text(
                      cells[r][c],
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: r == 0
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    ),
  );
}
