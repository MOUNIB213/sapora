/// Real local sharing for SmartBoard AI.
///
/// No export service from another phase existed when this was written
/// (no `features/export/` in the tree), so PNG/PDF sharing is
/// implemented here directly instead of duplicating a stub:
///   * [renderPagePng] draws a page (background, strokes, shapes,
///     text, images) to PNG bytes with dart:ui.
///   * [buildPagePdf] embeds that rendering in a PDF built by hand
///     (dart:io zlib + a minimal PDF writer — the `pdf` package is
///     deliberately NOT used: it pulls in `package:image` 4.11.0,
///     which does not compile against the resolved `archive` 4.0.9,
///     see the phase report).
///   * [shareBoardFile] / [sharePagePng] / [sharePagePdf] write the
///     file to the temp dir and hand it to `share_plus`.
/// There is no server, so no "board link" is invented.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';

/// Logical board surface size (same as the editor canvas).
const double _kBoardWidth = 2400;
const double _kBoardHeight = 1600;

/// Draws [page] onto a canvas and returns the finished image at
/// [width] pixels wide (height follows the board aspect).
Future<ui.Image> _renderPageImage(
  BoardPage page,
  Directory boardDir, {
  int width = 1600,
}) async {
  final scale = width / _kBoardWidth;
  final height = (_kBoardHeight * scale).round();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);

  // Background.
  final bgColor = page.background == BackgroundType.black
      ? const Color(0xFF111111)
      : Colors.white;
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = bgColor,
  );

  for (final element in page.elements) {
    if (element is StrokeElement) {
      if (element.points.length < 2) continue;
      final paint = Paint()
        ..color = element.color.withValues(alpha: element.opacity)
        ..strokeWidth = element.strokeWidth * scale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()
        ..moveTo(
          element.points.first.dx * scale,
          element.points.first.dy * scale,
        );
      for (final point in element.points.skip(1)) {
        path.lineTo(point.dx * scale, point.dy * scale);
      }
      canvas.drawPath(path, paint);
    } else if (element is ShapeElement) {
      final rect = Rect.fromLTWH(
        element.x * scale,
        element.y * scale,
        element.width * scale,
        element.height * scale,
      );
      if (element.filled) {
        canvas.drawRect(rect, Paint()..color = Color(element.fillColor));
      }
      final strokePaint = Paint()
        ..color = Color(element.strokeColor)
        ..strokeWidth = element.strokeWidth * scale
        ..style = PaintingStyle.stroke;
      if (element.shapeKind == 'circle' || element.shapeKind == 'ellipse') {
        canvas.drawOval(rect, strokePaint);
      } else {
        canvas.drawRect(rect, strokePaint);
      }
    } else if (element is TextElement) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: element.text,
          style: TextStyle(
            fontSize: element.fontSize * scale,
            color: Color(element.color),
            fontWeight: element.bold ? FontWeight.bold : FontWeight.normal,
            fontStyle: element.italic ? FontStyle.italic : FontStyle.normal,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: element.width * scale);
      textPainter.paint(
        canvas,
        Offset(element.x * scale, element.y * scale),
      );
    } else if (element is ImageElement) {
      final file = File('${boardDir.path}/${element.imagePath}');
      if (await file.exists()) {
        try {
          final bytes = await file.readAsBytes();
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          canvas.drawImageRect(
            frame.image,
            Rect.fromLTWH(
              0,
              0,
              frame.image.width.toDouble(),
              frame.image.height.toDouble(),
            ),
            Rect.fromLTWH(
              element.x * scale,
              element.y * scale,
              element.width * scale,
              element.height * scale,
            ),
            Paint(),
          );
        } catch (_) {
          // A broken image must not block the whole export.
        }
      }
    }
    // Custom elements (media, tables, ...) are skipped in the PNG:
    // they are interactive widgets, not drawable content.
  }

  final picture = recorder.endRecording();
  return picture.toImage(width, height);
}

String _safeFileName(String title) {
  final cleaned = title.replaceAll(RegExp(r'[^\w\- ]+'), '').trim();
  return cleaned.isEmpty ? 'board' : cleaned.replaceAll(' ', '_');
}

/// Shares the board as a `.sboard` file via the system share sheet.
/// Returns true when the share sheet was shown.
Future<bool> shareBoardFile(BoardStore store, String boardId) async {
  final file = await store.exportBoardFile(boardId);
  await SharePlus.instance.share(
    ShareParams(files: [XFile(file.path)], text: 'SmartBoard AI board'),
  );
  return true;
}

/// Renders [page] to PNG bytes at [width] pixels wide (the board's
/// logical surface is 2400x1600, so the height follows its aspect).
Future<Uint8List> renderPagePng(
  BoardPage page,
  Directory boardDir, {
  int width = 1600,
}) async {
  final image = await _renderPageImage(page, boardDir, width: width);
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  return byteData!.buffer.asUint8List();
}

/// Renders [page] to raw RGB bytes (no alpha) plus dimensions, for
/// embedding in the hand-built PDF below.
Future<({Uint8List rgb, int width, int height})> _renderPageRgb(
  BoardPage page,
  Directory boardDir, {
  int width = 1600,
}) async {
  final image = await _renderPageImage(page, boardDir, width: width);
  final byteData =
      await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final rgba = byteData!.buffer.asUint8List();
  final rgb = Uint8List(image.width * image.height * 3);
  for (var i = 0, j = 0; i < rgba.length; i += 4, j += 3) {
    rgb[j] = rgba[i];
    rgb[j + 1] = rgba[i + 1];
    rgb[j + 2] = rgba[i + 2];
  }
  return (rgb: rgb, width: image.width, height: image.height);
}

String _pdfEscape(String text) {
  final buffer = StringBuffer();
  for (final unit in text.codeUnits) {
    if (unit == 0x28 || unit == 0x29 || unit == 0x5C) {
      buffer.write('\\${String.fromCharCode(unit)}');
    } else if (unit >= 0x20 && unit <= 0x7E) {
      buffer.writeCharCode(unit);
    } else {
      buffer.write('?');
    }
  }
  return buffer.toString();
}

/// Builds a one-page PDF (A4 landscape) containing [page]'s rendering
/// plus a title line. Written by hand: a catalog, one page, one
/// FlateDecode RGB image XObject, a Helvetica font, and a content
/// stream. The xref offsets are computed from the actual byte
/// positions, so any standard PDF reader opens it.
Future<Uint8List> buildPagePdf(
  BoardDocument board,
  BoardPage page,
  Directory boardDir,
) async {
  final rendered = await _renderPageRgb(page, boardDir);
  final compressed = ZLibEncoder().convert(rendered.rgb);

  // Fit the image inside A4 landscape (842 x 595 pt) with margins.
  const pageWidth = 842.0;
  const pageHeight = 595.0;
  const margin = 36.0;
  const titleHeight = 28.0;
  final maxWidth = pageWidth - margin * 2;
  final maxHeight = pageHeight - margin * 2 - titleHeight;
  final scale = (maxWidth / rendered.width)
      .clamp(0.0, maxHeight / rendered.height);
  final drawWidth = rendered.width * scale;
  final drawHeight = rendered.height * scale;
  final x = (pageWidth - drawWidth) / 2;
  final y = margin + (maxHeight - drawHeight) / 2;

  final title = _pdfEscape('${board.title} — ${page.title}');
  final content = 'BT /F1 18 Tf $margin ${pageHeight - margin - 18} Td '
      '($title) Tj ET\n'
      'q ${drawWidth.toStringAsFixed(2)} 0 0 '
      '${drawHeight.toStringAsFixed(2)} ${x.toStringAsFixed(2)} '
      '${y.toStringAsFixed(2)} cm /Im0 Do Q';
  final contentBytes = utf8.encode(content);

  final out = BytesBuilder();
  final offsets = <int>[];
  void addObject(int number, List<int> body) {
    offsets.add(out.length);
    out.add(utf8.encode('$number 0 obj\n'));
    out.add(body);
    out.add(utf8.encode('\nendobj\n'));
  }

  out.add(utf8.encode('%PDF-1.4\n'));
  addObject(1, utf8.encode('<< /Type /Catalog /Pages 2 0 R >>'));
  addObject(2, utf8.encode('<< /Type /Pages /Kids [3 0 R] /Count 1 >>'));
  addObject(
    3,
    utf8.encode(
      '<< /Type /Page /Parent 2 0 R '
      '/MediaBox [0 0 $pageWidth $pageHeight] '
      '/Resources << /XObject << /Im0 4 0 R >> '
      '/Font << /F1 6 0 R >> >> /Contents 5 0 R >>',
    ),
  );
  final imageDict = utf8.encode(
    '<< /Type /XObject /Subtype /Image '
    '/Width ${rendered.width} /Height ${rendered.height} '
    '/ColorSpace /DeviceRGB /BitsPerComponent 8 '
    '/Filter /FlateDecode /Length ${compressed.length} >>\n'
    'stream\n',
  );
  offsets.add(out.length);
  out.add(utf8.encode('4 0 obj\n'));
  out.add(imageDict);
  out.add(compressed);
  out.add(utf8.encode('\nendstream\nendobj\n'));
  final contentDict = utf8.encode(
    '<< /Length ${contentBytes.length} >>\nstream\n',
  );
  offsets.add(out.length);
  out.add(utf8.encode('5 0 obj\n'));
  out.add(contentDict);
  out.add(contentBytes);
  out.add(utf8.encode('\nendstream\nendobj\n'));
  addObject(
    6,
    utf8.encode('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>'),
  );

  final xrefOffset = out.length;
  final xref = StringBuffer('xref\n0 7\n0000000000 65535 f \n');
  for (final offset in offsets) {
    xref.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  xref.write(
    'trailer\n<< /Size 7 /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF',
  );
  out.add(utf8.encode(xref.toString()));
  return out.takeBytes();
}
Future<bool> sharePagePng(
  BoardStore store,
  BoardDocument board,
  Directory boardDir,
) async {
  final png = await renderPagePng(board.currentPage, boardDir);
  final tmp = await getTemporaryDirectory();
  final file = File(
    '${tmp.path}/${_safeFileName(board.title)}_${_safeFileName(board.currentPage.title)}.png',
  );
  await file.writeAsBytes(png, flush: true);
  await SharePlus.instance.share(
    ShareParams(files: [XFile(file.path)], text: board.title),
  );
  return true;
}

/// Renders the board's current page to PDF and shares it.
Future<bool> sharePagePdf(
  BoardStore store,
  BoardDocument board,
  Directory boardDir,
) async {
  final pdfBytes = await buildPagePdf(board, board.currentPage, boardDir);
  final tmp = await getTemporaryDirectory();
  final file = File(
    '${tmp.path}/${_safeFileName(board.title)}_${_safeFileName(board.currentPage.title)}.pdf',
  );
  await file.writeAsBytes(pdfBytes, flush: true);
  await SharePlus.instance.share(
    ShareParams(files: [XFile(file.path)], text: board.title),
  );
  return true;
}
