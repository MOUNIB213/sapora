/// Image-element tools: crop, rotate, z-order and delete.
///
/// Shown when an [ImageElement] is selected. The coordinator wires it in
/// by calling [buildImageElementToolbar] wherever the selection UI lives
/// (e.g. above the canvas in BoardScreen when the selection contains an
/// image), passing the controller and the selected element:
///
/// ```dart
/// final selected = controller.elements
///     .where((e) => controller.selectedIds.contains(e.id))
///     .whereType<ImageElement>()
///     .firstOrNull;
/// if (selected != null)
///   buildImageElementToolbar(context, controller, selected),
/// ```
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';
import '../../features/board/board_controller.dart';

/// Toolbar for a selected image element: crop, rotate 90°, bring
/// forward, send backward, delete.
Widget buildImageElementToolbar(
  BuildContext context,
  BoardController controller,
  ImageElement element,
) {
  return Material(
    elevation: 2,
    borderRadius: BorderRadius.circular(24),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.crop_outlined),
            tooltip: 'Crop',
            onPressed: () => showCropDialog(context, controller, element),
          ),
          IconButton(
            icon: const Icon(Icons.rotate_90_degrees_ccw_outlined),
            tooltip: 'Rotate 90°',
            onPressed: () => rotateImageElement(controller, element),
          ),
          IconButton(
            icon: const Icon(Icons.flip_to_front_outlined),
            tooltip: 'Bring forward',
            onPressed: () => bringForward(controller, element),
          ),
          IconButton(
            icon: const Icon(Icons.flip_to_back_outlined),
            tooltip: 'Send backward',
            onPressed: () => sendBackward(controller, element),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            tooltip: 'Delete image',
            onPressed: () => deleteImageElement(context, controller, element),
          ),
        ],
      ),
    ),
  );
}

/// Rotates the element 90° clockwise (updates [ImageElement.rotation]).
void rotateImageElement(BoardController controller, ImageElement element) {
  controller.updateElementWithHistory(
    element.copyWith(rotation: element.rotation + math.pi / 2),
  );
}

/// Moves the element above every other element (highest zIndex + 1).
void bringForward(BoardController controller, ImageElement element) {
  final maxZ = controller.elements.isEmpty
      ? 0
      : controller.elements.map((e) => e.zIndex).reduce(math.max);
  controller.updateElementWithHistory(
    element.copyWith(zIndex: maxZ + 1),
  );
}

/// Moves the element below every other element (lowest zIndex - 1).
void sendBackward(BoardController controller, ImageElement element) {
  final minZ = controller.elements.isEmpty
      ? 0
      : controller.elements.map((e) => e.zIndex).reduce(math.min);
  controller.updateElementWithHistory(
    element.copyWith(zIndex: minZ - 1),
  );
}

/// Deletes the element (with confirmation) and removes its asset file
/// when no other element on the board references it.
Future<void> deleteImageElement(
  BuildContext context,
  BoardController controller,
  ImageElement element,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete image?'),
      content: const Text('The image will be removed from this page.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  await deleteImageElementNow(controller, element);
}

/// Deletes the element and its asset file (if unreferenced) without UI.
Future<void> deleteImageElementNow(
  BoardController controller,
  ImageElement element,
) async {
  controller.removeElements([element.id]);
  final stillUsed = controller.elements
      .whereType<ImageElement>()
      .any((e) => e.imagePath == element.imagePath);
  if (!stillUsed) {
    final file = await _assetFile(controller, element);
    if (file != null && await file.exists()) {
      try {
        await file.delete();
      } catch (_) {
        // The board is already consistent; a leftover asset is harmless.
      }
    }
  }
  await controller.save();
}

/// Resolves the on-disk asset file for an image element.
Future<File?> _assetFile(
  BoardController controller,
  ImageElement element,
) async {
  final board = controller.currentBoard;
  if (board == null || element.imagePath.isEmpty) return null;
  final boardsDir = await BoardStore().boardsDir;
  return File('${boardsDir.path}/${board.id}/${element.imagePath}');
}

/// Shows the crop dialog: aspect presets (free / 1:1 / 4:3 / 16:9),
/// centre-crops with package:image and rewrites the asset file in place.
/// The element keeps its board width; its height follows the new aspect.
Future<void> showCropDialog(
  BuildContext context,
  BoardController controller,
  ImageElement element,
) async {
  final aspect = await showDialog<double?>(
    context: context,
    builder: (context) => _CropDialog(element: element),
  );
  if (aspect == null || aspect <= 0) return; // Free = no crop.
  final file = await _assetFile(controller, element);
  if (file == null || !await file.exists()) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Image file not found.')),
      );
    }
    return;
  }
  final cropped = await cropImageFile(file, aspectRatio: aspect);
  if (cropped == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not crop this image.')),
      );
    }
    return;
  }
  // Keep the board width, adjust height to the new aspect ratio.
  final newHeight = element.width / cropped.aspectRatio;
  controller.updateElementWithHistory(
    element.copyWith(height: newHeight),
  );
  await controller.save();
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Image cropped.')),
    );
  }
}

/// Centre-crops [file] to [aspectRatio] (width / height) with
/// package:image and rewrites the file. Returns the new dimensions, or
/// null when the image cannot be decoded. `aspectRatio <= 0` means free
/// (no crop).
Future<({int width, int height, double aspectRatio})?> cropImageFile(
  File file,
  {required double aspectRatio}
) async {
  final bytes = await file.readAsBytes();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  if (aspectRatio <= 0) return null;
  final current = decoded.width / decoded.height;
  var cropW = decoded.width;
  var cropH = decoded.height;
  var x = 0;
  var y = 0;
  if (current > aspectRatio) {
    // Too wide: trim sides.
    cropW = (decoded.height * aspectRatio).round();
    x = ((decoded.width - cropW) / 2).round();
  } else {
    // Too tall: trim top/bottom.
    cropH = (decoded.width / aspectRatio).round();
    y = ((decoded.height - cropH) / 2).round();
  }
  final cropped = img.copyCrop(
    decoded,
    x: x,
    y: y,
    width: cropW,
    height: cropH,
  );
  final ext = file.path.split('.').last.toLowerCase();
  final encoded = (ext == 'jpg' || ext == 'jpeg')
      ? img.encodeJpg(cropped, quality: 92)
      : img.encodePng(cropped);
  await file.writeAsBytes(encoded, flush: true);
  return (
    width: cropped.width,
    height: cropped.height,
    aspectRatio: cropped.width / cropped.height,
  );
}

class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.element});

  final ImageElement element;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<_CropDialog> {
  double _aspect = 0; // 0 = free

  static const _presets = <(String, double)>[
    ('Free', 0),
    ('1:1', 1),
    ('4:3', 4 / 3),
    ('16:9', 16 / 9),
  ];

  @override
  Widget build(BuildContext context) {
    final ratio = widget.element.width > 0 && widget.element.height > 0
        ? widget.element.width / widget.element.height
        : 1.0;
    return AlertDialog(
      title: const Text('Crop image'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Current aspect: ${ratio.toStringAsFixed(2)} '
            '(${widget.element.width.toStringAsFixed(0)} × '
            '${widget.element.height.toStringAsFixed(0)})',
          ),
          const SizedBox(height: 12),
          const Text('Aspect ratio (centre crop):'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final (label, value) in _presets)
                ChoiceChip(
                  label: Text(label),
                  selected: _aspect == value,
                  onSelected: (_) => setState(() => _aspect = value),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Free keeps the image unchanged. Other presets crop the '
            'centre of the image to that ratio and update the element size.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_aspect),
          child: const Text('Crop'),
        ),
      ],
    );
  }
}
