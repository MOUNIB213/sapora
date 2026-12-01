/// Flowchart stencil + mind map.
///
/// Flowchart shapes are [ShapeElement]s paired with a [TextElement]
/// label (the pair is inserted together; arrows connect them).
/// Mind maps are [CustomElement]s of type `'mindmap'` with
/// `data = {nodes: [{id, text, x, y, parentId?}]}` rendered by
/// [MindMapWidget].
library;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';
import '../board/board_controller.dart';
import 'tools_logic.dart';

const _uuid = Uuid();

/// One flowchart stencil entry.
class FlowchartStencil {
  const FlowchartStencil({
    required this.id,
    required this.label,
    required this.shapeKind,
    required this.sides,
  });

  final String id;
  final String label;

  /// ShapeElement shapeKind to insert.
  final String shapeKind;

  /// Sides for polygon kinds (diamond = 4).
  final int sides;
}

const List<FlowchartStencil> kFlowchartStencils = [
  FlowchartStencil(
    id: 'start',
    label: 'Start / End',
    shapeKind: 'ellipse',
    sides: 5,
  ),
  FlowchartStencil(
    id: 'process',
    label: 'Process',
    shapeKind: 'rect',
    sides: 5,
  ),
  FlowchartStencil(
    id: 'decision',
    label: 'Decision',
    shapeKind: 'polygon',
    sides: 4,
  ),
  FlowchartStencil(
    id: 'io',
    label: 'Input / Output',
    shapeKind: 'polygon',
    sides: 4,
  ),
  FlowchartStencil(
    id: 'arrow',
    label: 'Arrow',
    shapeKind: 'arrow',
    sides: 5,
  ),
];

/// Inserts a flowchart node (shape + centred label) at the board centre.
void insertFlowchartNode(
  BoardController controller,
  FlowchartStencil stencil, {
  String label = '',
}) {
  const width = 320.0;
  const height = 160.0;
  const x = 1040.0;
  const y = 720.0;
  final rotation = stencil.id == 'io' ? 0.35 : 0.0;
  controller.addElement(
    ShapeElement(
      id: _uuid.v4(),
      x: x,
      y: y,
      width: width,
      height: height,
      rotation: rotation,
      shapeKind: stencil.shapeKind,
      sides: stencil.sides,
      strokeColor: 0xFF000000,
      strokeWidth: 2,
    ),
  );
  if (stencil.shapeKind != 'arrow') {
    controller.addElement(
      TextElement(
        id: _uuid.v4(),
        x: x,
        y: y + height / 2 - 18,
        width: width,
        height: 36,
        text: label.isEmpty ? stencil.label : label,
        fontSize: 22,
        align: 'center',
      ),
    );
  }
}

/// Panel with the flowchart stencil buttons.
class FlowchartPanel extends StatelessWidget {
  const FlowchartPanel({super.key, required this.controller});

  final BoardController controller;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Flowchart — tap a shape to add it to the board centre.',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final stencil in kFlowchartStencils)
                OutlinedButton(
                  onPressed: () =>
                      insertFlowchartNode(controller, stencil),
                  child: Text(stencil.label),
                ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Tip: add an Arrow shape between two nodes, then drag its '
            'handles to connect them.',
          ),
        ],
      ),
    );
  }
}

/// Inserts a mind-map element with a single central node.
void insertMindMapElement(BoardController controller) {
  final nodes = addMindMapNode(const [], null, 'Main idea');
  controller.addElement(
    CustomElement(
      id: _uuid.v4(),
      type: 'mindmap',
      x: 400,
      y: 300,
      width: 900,
      height: 600,
      data: {'nodes': nodes},
    ),
  );
}

/// Renders a 'mindmap' [CustomElement]: lines between parent/child nodes
/// plus tappable rounded node chips.
///
/// Tapping a node opens an edit dialog (rename / add child / delete);
/// nodes can also be dragged to reposition them.
class MindMapWidget extends StatefulWidget {
  const MindMapWidget({
    super.key,
    required this.element,
    required this.controller,
  });

  final CustomElement element;
  final BoardController controller;

  @override
  State<MindMapWidget> createState() => _MindMapWidgetState();
}

class _MindMapWidgetState extends State<MindMapWidget> {
  List<Map<String, dynamic>> get _nodes =>
      mindMapNodesFromData(widget.element.data['nodes']);

  void _commit(List<Map<String, dynamic>> nodes) {
    // Preserve the rest of the element data (e.g. 'centralId' inserted
    // by the AI phase) — only the node list changes.
    widget.controller.updateElementWithHistory(
      widget.element.copyWith(
        data: {...widget.element.data, 'nodes': nodes},
      ),
    );
  }

  Future<void> _editNode(Map<String, dynamic> node) async {
    final textController = TextEditingController(
      text: (node['text'] as String?) ?? '',
    );
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit node'),
        content: TextField(
          controller: textController,
          decoration: const InputDecoration(
            labelText: 'Node text',
            border: OutlineInputBorder(),
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop('delete'),
            child: const Text(
              'Delete',
              style: TextStyle(color: Colors.red),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('child'),
            child: const Text('Add child'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop('save'),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    final id = node['id'] as String;
    switch (action) {
      case 'save':
        _commit(updateMindMapNodeText(_nodes, id, textController.text));
      case 'child':
        _commit(
          addMindMapNode(_nodes, id, 'New idea'),
        );
      case 'delete':
        _commit(removeMindMapNode(_nodes, id));
    }
    textController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nodes = _nodes;
    // The AI phase marks the hub with data['centralId']; older elements
    // have no centralId and mark the hub with parentId == null instead.
    final centralId = widget.element.data['centralId'] as String?;
    bool isCentral(Map<String, dynamic> node) =>
        (centralId != null && node['id'] == centralId) ||
        node['parentId'] == null;
    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _MindMapLinesPainter(nodes: nodes),
          ),
        ),
        for (final node in nodes)
          Positioned(
            left: (node['x'] as num? ?? 0).toDouble(),
            top: (node['y'] as num? ?? 0).toDouble(),
            child: GestureDetector(
              onTap: () => _editNode(node),
              onPanUpdate: (details) {
                // Drag repositions the node within the element.
                final id = node['id'] as String;
                final dx = (node['x'] as num? ?? 0).toDouble() +
                    details.delta.dx;
                final dy = (node['y'] as num? ?? 0).toDouble() +
                    details.delta.dy;
                widget.controller.updateElement(
                  widget.element.copyWith(
                    data: {
                      ...widget.element.data,
                      'nodes': moveMindMapNode(_nodes, id, dx, dy),
                    },
                  ),
                );
              },
              onPanEnd: (_) {
                widget.controller.updateElementWithHistory(
                  widget.element.copyWith(
                    data: {...widget.element.data, 'nodes': _nodes},
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isCentral(node)
                      ? Colors.blue
                      : Colors.blue.shade50,
                  border: Border.all(color: Colors.blue, width: 1.5),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  (node['text'] as String?) ?? '',
                  style: TextStyle(
                    fontSize: 17,
                    color: isCentral(node)
                        ? Colors.white
                        : Colors.black87,
                    fontWeight: isCentral(node)
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MindMapLinesPainter extends CustomPainter {
  _MindMapLinesPainter({required this.nodes});

  final List<Map<String, dynamic>> nodes;

  @override
  void paint(Canvas canvas, Size size) {
    final byId = {for (final n in nodes) n['id'] as String: n};
    final paint = Paint()
      ..color = Colors.blueGrey
      ..strokeWidth = 2;
    for (final node in nodes) {
      final parentId = node['parentId'] as String?;
      if (parentId == null) continue;
      final parent = byId[parentId];
      if (parent == null) continue;
      final from = Offset(
            (parent['x'] as num? ?? 0).toDouble() + 60,
            (parent['y'] as num? ?? 0).toDouble() + 20,
          );
      final to = Offset(
            (node['x'] as num? ?? 0).toDouble(),
            (node['y'] as num? ?? 0).toDouble() + 20,
          );
      canvas.drawLine(from, to, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _MindMapLinesPainter old) =>
      old.nodes != nodes;
}
