/// Equation editor: a dialog with a TeX text field, a symbol palette
/// that inserts at the cursor, a live flutter_math_fork preview, and
/// numeric evaluation via math_expressions.
///
/// Inserts/updates a [CustomElement] of type `'equation'` with
/// `data = {'tex': String, 'result': double?}`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';
import '../board/board_controller.dart';
import 'tools_logic.dart';

const _uuid = Uuid();

/// Symbols the palette can insert. Each entry is (label, TeX to insert).
const List<(String, String)> kEquationSymbols = [
  ('π', r'\pi'),
  ('±', r'\pm'),
  ('≠', r'\ne'),
  ('≤', r'\le'),
  ('≥', r'\ge'),
  ('∞', r'\infty'),
  ('√', r'\sqrt{}'),
  ('x²', 'x^{2}'),
  ('xⁿ', 'x^{}'),
  ('½', r'\frac{1}{2}'),
  ('a/b', r'\frac{}{}'),
  ('∫', r'\int'),
  ('∑', r'\sum'),
  ('α', r'\alpha'),
  ('β', r'\beta'),
  ('γ', r'\gamma'),
  ('θ', r'\theta'),
  ('λ', r'\lambda'),
  ('Δ', r'\Delta'),
  ('Ω', r'\Omega'),
  ('÷', r'\div'),
  ('×', r'\times'),
  ('∈', r'\in'),
  ('→', r'\to'),
];

/// Shows the equation editor dialog.
///
/// Returns after the element was inserted/updated (or the dialog was
/// dismissed). When [existing] is given, edits it in place.
Future<void> showEquationEditor(
  BuildContext context,
  BoardController controller, {
  CustomElement? existing,
}) async {
  final texController = TextEditingController(
    text: (existing?.data['tex'] as String?) ?? '',
  );
  var previewTex = texController.text;
  double? result;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        void insertSymbol(String tex) {
          final selection = texController.selection;
          final text = texController.text;
          final start = selection.isValid ? selection.start : text.length;
          final end = selection.isValid ? selection.end : text.length;
          final next = text.replaceRange(start, end, tex);
          texController.value = TextEditingValue(
            text: next,
            selection: TextSelection.collapsed(
              offset: start + tex.length,
            ),
          );
          setState(() => previewTex = next);
        }

        void evaluate() {
          // math_expressions cannot parse TeX; evaluate a plain-ASCII
          // reading of the field (strip common TeX wrappers).
          final plain = previewTex
              .replaceAll(r'\pi', 'pi')
              .replaceAll(r'\times', '*')
              .replaceAll(r'\div', '/')
              .replaceAll(r'\pm', '+')
              .replaceAllMapped(
                RegExp(r'\\frac\{([^}]*)\}\{([^}]*)\}'),
                (m) => '(${m[1]}/${m[2]})',
              )
              .replaceAllMapped(
                RegExp(r'\\sqrt\{([^}]*)\}'),
                (m) => 'sqrt(${m[1]})',
              )
              .replaceAllMapped(
                RegExp(r'\^\{([^}]*)\}'),
                (m) => '^(${m[1]})',
              )
              .replaceAll(r'\', '');
          setState(() => result = evaluateExpression(plain));
        }

        return AlertDialog(
          title: const Text('Equation'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: texController,
                    decoration: const InputDecoration(
                      labelText: 'TeX (e.g. \\frac{-b \\pm \\sqrt{b^2-4ac}}{2a})',
                      border: OutlineInputBorder(),
                    ),
                    maxLines: 2,
                    onChanged: (v) => setState(() => previewTex = v),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (label, tex) in kEquationSymbols)
                        OutlinedButton(
                          onPressed: () => insertSymbol(tex),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            minimumSize: Size.zero,
                          ),
                          child: Text(label),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: previewTex.trim().isEmpty
                        ? const Text('Preview')
                        : Math.tex(
                            previewTex,
                            textStyle: const TextStyle(fontSize: 22),
                          ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: evaluate,
                        child: const Text('Evaluate'),
                      ),
                      const SizedBox(width: 12),
                      if (result != null)
                        Text(
                          '= ${result!.toStringAsFixed(4)}',
                          style: Theme.of(context).textTheme.titleMedium,
                        )
                      else
                        const Text('Numeric expressions only'),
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
              onPressed: previewTex.trim().isEmpty
                  ? null
                  : () {
                      final data = <String, dynamic>{
                        'tex': previewTex.trim(),
                        if (result != null) 'result': result,
                      };
                      if (existing != null) {
                        controller.updateElementWithHistory(
                          existing.copyWith(data: data),
                        );
                      } else {
                        controller.addElement(
                          CustomElement(
                            id: _uuid.v4(),
                            type: 'equation',
                            x: 600,
                            y: 500,
                            width: 480,
                            height: 120,
                            data: data,
                          ),
                        );
                      }
                      Navigator.of(context).pop();
                    },
              child: const Text('Insert'),
            ),
          ],
        );
      },
    ),
  );
  texController.dispose();
}

/// Renders an 'equation' [CustomElement] on the board.
Widget buildEquationWidget(CustomElement element) {
  final tex = (element.data['tex'] as String?) ?? '';
  final result = element.data['result'];
  return Container(
    padding: const EdgeInsets.all(8),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Math.tex(
          tex,
          textStyle: const TextStyle(fontSize: 24),
        ),
        if (result is num)
          Text(
            '= ${result.toStringAsFixed(4)}',
            style: const TextStyle(fontSize: 18),
          ),
      ],
    ),
  );
}
