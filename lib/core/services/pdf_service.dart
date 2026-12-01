/// PdfService: renders board pages into a real vector PDF using
/// `package:pdf`.
///
/// Strokes become vector paths, shapes become vector rects/ellipses/
/// polygons, text becomes real PDF text, and images are embedded from
/// the board's asset files.
///
/// Known limitation: `package:pdf` ships only Latin fonts (Helvetica).
/// Latin text exports as real selectable text; Arabic text is written
/// with the same font and will NOT render correctly until an Arabic
/// TTF is bundled and embedded (future work — see PHASE_NOTES.md).
/// SVG custom elements are drawn as labelled placeholder boxes, because
/// the pdf package cannot consume flutter_svg output.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/board_models.dart';
import '../theme/app_theme.dart';

/// Page-size choices for PDF / PPTX export.
enum PdfPageSize { a4, letter, board }

extension PdfPageSizeX on PdfPageSize {
  PdfPageFormat get format => switch (this) {
        PdfPageSize.a4 => PdfPageFormat.a4,
        PdfPageSize.letter => PdfPageFormat.letter,
        // 1 board unit = 1 PDF point, so the board maps 1:1.
        PdfPageSize.board => const PdfPageFormat(2400, 1600),
      };

  String get label => switch (this) {
        PdfPageSize.a4 => 'A4',
        PdfPageSize.letter => 'Letter',
        PdfPageSize.board => 'Board size (2400 × 1600)',
      };
}

class PdfExportOptions {
  const PdfExportOptions({
    this.pageSize = PdfPageSize.a4,
    this.includeBackground = true,
    this.imageQuality = 90,
  });

  final PdfPageSize pageSize;

  /// When false the page is plain white (no board background colour or
  /// pattern).
  final bool includeBackground;

  /// JPEG quality used when re-encoding images (0..100). PNG sources are
  /// embedded as-is.
  final int imageQuality;
}

class PdfService {
  /// Builds a [pw.Document] for [pages] of [doc].
  ///
  /// [boardDir] is the absolute board directory (`boards/<id>`) used to
  /// resolve [ImageElement.imagePath]. Null = images become placeholders.
  Future<pw.Document> buildDocument(
    BoardDocument doc,
    List<BoardPage> pages,
    String? boardDir,
    PdfExportOptions options, {
    void Function(double progress)? onProgress,
  }) async {
    final pdf = pw.Document(
      title: doc.title,
      author: 'SmartBoard AI',
    );
    final format = options.pageSize.format;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final images = <String, Uint8List>{};
      for (final el in page.elements.whereType<ImageElement>()) {
        if (boardDir == null || el.imagePath.isEmpty) continue;
        final file = File('$boardDir/${el.imagePath}');
        if (await file.exists()) {
          images[el.id] = await file.readAsBytes();
        }
      }
      pdf.addPage(
        pw.Page(
          pageFormat: format,
          build: (context) => _buildPage(
            page,
            format,
            images,
            options,
          ),
        ),
      );
      onProgress?.call((i + 1) / pages.length);
    }
    return pdf;
  }

  /// Renders the document to PDF bytes.
  Future<Uint8List> renderPdf(
    BoardDocument doc,
    List<BoardPage> pages,
    String? boardDir,
    PdfExportOptions options, {
    void Function(double progress)? onProgress,
  }) async {
    final pdf = await buildDocument(
      doc,
      pages,
      boardDir,
      options,
      onProgress: onProgress,
    );
    return pdf.save();
  }

  /// Renders and writes `<title>.pdf` into [outputDir].
  Future<File> savePdf(
    BoardDocument doc,
    List<BoardPage> pages,
    String? boardDir,
    PdfExportOptions options,
    Directory outputDir, {
    void Function(double progress)? onProgress,
  }) async {
    final bytes = await renderPdf(
      doc,
      pages,
      boardDir,
      options,
      onProgress: onProgress,
    );
    final name = _safeFileName(doc.title);
    final file = File('${outputDir.path}/$name.pdf');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  String _safeFileName(String title) {
    final cleaned = title.replaceAll(RegExp(r'[^\w\- ]+'), '').trim();
    return cleaned.isEmpty ? 'board' : cleaned.replaceAll(' ', '_');
  }

  // --- Page layout ---------------------------------------------------------

  pw.Widget _buildPage(
    BoardPage page,
    PdfPageFormat format,
    Map<String, Uint8List> images,
    PdfExportOptions options,
  ) {
    final pageW = format.width;
    final pageH = format.height;
    const boardW = 2400.0;
    const boardH = 1600.0;
    final scale = math.min(pageW / boardW, pageH / boardH);
    final offsetX = (pageW - boardW * scale) / 2;
    final offsetY = (pageH - boardH * scale) / 2;
    final bg = options.includeBackground
        ? AppTheme.pageBackground(page.background)
        : Colors.white;

    final sorted = [...page.elements]
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

    return pw.Stack(
      children: [
        pw.Positioned.fill(
          child: pw.Container(color: PdfColor.fromInt(bg.toARGB32())),
        ),
        // Vector layer: background pattern + strokes + shapes.
        pw.Positioned(
          left: offsetX,
          top: offsetY,
          child: pw.CustomPaint(
            size: PdfPoint(boardW * scale, boardH * scale),
            painter: (canvas, size) {
              _paintVectorLayer(
                canvas,
                page,
                sorted,
                scale,
                boardH,
              );
            },
          ),
        ),
        // Text + image + SVG-placeholder widgets.
        for (final el in sorted)
          if (el is TextElement) _textWidget(el, scale, offsetX, offsetY),
        for (final el in sorted)
          if (el is ImageElement) _imageWidget(el, images, scale, offsetX, offsetY),
        for (final el in sorted)
          if (el is CustomElement && el.type == 'svg')
            _svgPlaceholderWidget(el, scale, offsetX, offsetY),
      ],
    );
  }

  pw.Widget _textWidget(
    TextElement el,
    double scale,
    double offsetX,
    double offsetY,
  ) =>
      pw.Positioned(
        left: offsetX + el.x * scale,
        top: offsetY + el.y * scale,
        child: pw.Text(
          el.text,
          style: pw.TextStyle(
            fontSize: el.fontSize * scale,
            color: PdfColor.fromInt(el.color),
            fontWeight:
                el.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            fontStyle:
                el.italic ? pw.FontStyle.italic : pw.FontStyle.normal,
          ),
        ),
      );

  pw.Widget _imageWidget(
    ImageElement el,
    Map<String, Uint8List> images,
    double scale,
    double offsetX,
    double offsetY,
  ) {
    final bytes = images[el.id];
    final w = el.width * scale;
    final h = el.height * scale;
    if (bytes == null) {
      return pw.Positioned(
        left: offsetX + el.x * scale,
        top: offsetY + el.y * scale,
        child: pw.Container(
          width: w,
          height: h,
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.grey),
          ),
          child: pw.Center(
            child: pw.Text(
              'Missing image',
              style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey),
            ),
          ),
        ),
      );
    }
    return pw.Positioned(
      left: offsetX + el.x * scale,
      top: offsetY + el.y * scale,
      child: pw.Image(pw.MemoryImage(bytes), width: w, height: h),
    );
  }

  pw.Widget _svgPlaceholderWidget(
    CustomElement el,
    double scale,
    double offsetX,
    double offsetY,
  ) =>
      pw.Positioned(
        left: offsetX + el.x * scale,
        top: offsetY + el.y * scale,
        child: pw.Container(
          width: el.width * scale,
          height: el.height * scale,
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.blueGrey),
          ),
          child: pw.Center(
            child: pw.Text(
              'SVG: ${el.data['originalName'] ?? 'vector'}',
              style: const pw.TextStyle(
                fontSize: 10,
                color: PdfColors.blueGrey,
              ),
            ),
          ),
        ),
      );

  // --- Vector painting -----------------------------------------------------
  //
  // PdfGraphics uses a bottom-left origin, so board y is flipped:
  // pdfY = boardHeight - y. All coordinates are pre-scaled by [scale].

  void _paintVectorLayer(
    PdfGraphics canvas,
    BoardPage page,
    List<BoardElement> sorted,
    double scale,
    double boardH,
  ) {
    _paintBackgroundPattern(canvas, page.background, scale, boardH);
    for (final el in sorted) {
      if (el is StrokeElement) {
        _paintStroke(canvas, el, scale, boardH);
      } else if (el is ShapeElement) {
        _paintShape(canvas, el, scale, boardH);
      }
    }
  }

  double _py(double y, double scale, double boardH) =>
      (boardH - y) * scale;

  void _paintBackgroundPattern(
    PdfGraphics canvas,
    BackgroundType background,
    double scale,
    double boardH,
  ) {
    final step = switch (background) {
      BackgroundType.grid => 40.0,
      BackgroundType.lines => 40.0,
      BackgroundType.dots => 32.0,
      BackgroundType.engineering => 20.0,
      _ => null,
    };
    if (step == null) return;
    canvas
      ..setStrokeColor(PdfColor.fromInt(0xFFE0E0E0))
      ..setLineWidth(0.5);
    if (background == BackgroundType.dots) {
      canvas.setFillColor(PdfColor.fromInt(0xFFBDBDBD));
      for (var x = step / 2; x < 2400; x += step) {
        for (var y = step / 2; y < 1600; y += step) {
          canvas.drawEllipse(x * scale, _py(y, scale, boardH), 1.5 * scale, 1.5 * scale);
          canvas.fillPath();
        }
      }
      return;
    }
    if (background == BackgroundType.lines) {
      for (var y = step; y < 1600; y += step) {
        canvas.drawLine(0, _py(y, scale, boardH), 2400 * scale, _py(y, scale, boardH));
      }
      return;
    }
    for (var x = step; x < 2400; x += step) {
      canvas.drawLine(x * scale, 0, x * scale, 1600 * scale);
    }
    for (var y = step; y < 1600; y += step) {
      canvas.drawLine(0, _py(y, scale, boardH), 2400 * scale, _py(y, scale, boardH));
    }
    if (background == BackgroundType.engineering) {
      canvas.setStrokeColor(PdfColor.fromInt(0xFFB9B09A));
      for (var x = 100.0; x < 2400; x += 100) {
        canvas.drawLine(x * scale, 0, x * scale, 1600 * scale);
      }
      for (var y = 100.0; y < 1600; y += 100) {
        canvas.drawLine(0, _py(y, scale, boardH), 2400 * scale, _py(y, scale, boardH));
      }
    }
  }

  void _paintStroke(
    PdfGraphics canvas,
    StrokeElement stroke,
    double scale,
    double boardH,
  ) {
    if (stroke.points.isEmpty) return;
    canvas
      ..setStrokeColor(PdfColor.fromInt(stroke.color.toARGB32()))
      ..setLineWidth(stroke.strokeWidth * scale)
      ..setLineCap(PdfLineCap.round)
      ..setLineJoin(PdfLineJoin.round);
    if (stroke.points.length == 1) {
      final p = stroke.points.first;
      canvas.setFillColor(PdfColor.fromInt(stroke.color.toARGB32()));
      canvas.drawEllipse(
        p.dx * scale,
        _py(p.dy, scale, boardH),
        stroke.strokeWidth * scale / 2,
        stroke.strokeWidth * scale / 2,
      );
      canvas.fillPath();
      return;
    }
    final first = stroke.points.first;
    canvas.moveTo(first.dx * scale, _py(first.dy, scale, boardH));
    for (var i = 1; i < stroke.points.length; i++) {
      canvas.lineTo(
        stroke.points[i].dx * scale,
        _py(stroke.points[i].dy, scale, boardH),
      );
    }
    canvas.strokePath();
  }

  void _paintShape(
    PdfGraphics canvas,
    ShapeElement shape,
    double scale,
    double boardH,
  ) {
    final x = shape.x * scale;
    final w = shape.width * scale;
    final h = shape.height * scale;
    // In PDF coords the rect's bottom edge is at boardH - (y + height),
    // and its top edge at boardH - y.
    final yBottom = (boardH - shape.y - shape.height) * scale;
    final yTop = (boardH - shape.y) * scale;
    canvas
      ..setStrokeColor(PdfColor.fromInt(shape.strokeColor))
      ..setFillColor(PdfColor.fromInt(shape.fillColor))
      ..setLineWidth(shape.strokeWidth * scale);
    switch (shape.shapeKind) {
      case 'line':
        canvas.drawLine(x, _py(shape.y, scale, boardH), x + w, _py(shape.y + shape.height, scale, boardH));
      case 'arrow':
      case 'doubleArrow':
        canvas.drawLine(x, _py(shape.y + shape.height / 2, scale, boardH), x + w, _py(shape.y + shape.height / 2, scale, boardH));
        _pdfArrowHead(canvas, x + w, _py(shape.y + shape.height / 2, scale, boardH), scale, pointingLeft: false);
        if (shape.shapeKind == 'doubleArrow') {
          _pdfArrowHead(canvas, x, _py(shape.y + shape.height / 2, scale, boardH), scale, pointingLeft: true);
        }
      case 'circle':
      case 'ellipse':
        canvas.drawEllipse(x + w / 2, yBottom + h / 2, w / 2, h / 2);
        if (shape.filled) {
          canvas.fillAndStrokePath();
        } else {
          canvas.strokePath();
        }
      case 'triangle':
        canvas.moveTo(x + w / 2, yTop);
        canvas.lineTo(x + w, yBottom);
        canvas.lineTo(x, yBottom);
        canvas.closePath();
        if (shape.filled) {
          canvas.fillAndStrokePath(close: true);
        } else {
          canvas.strokePath(close: true);
        }
      case 'polygon':
        _pdfPolygon(canvas, x, yBottom, w, h, shape.sides, shape.filled);
      case 'arc':
        // Bottom half-arc, sampled as a polyline (matches the canvas
        // addArc(rect, 0, pi) in board coordinates).
        final cx = x + w / 2;
        final cy = yBottom + h / 2;
        for (var i = 0; i <= 24; i++) {
          final t = math.pi * i / 24;
          final px = cx + (w / 2) * math.cos(t);
          final py = cy - (h / 2) * math.sin(t);
          if (i == 0) {
            canvas.moveTo(px, py);
          } else {
            canvas.lineTo(px, py);
          }
        }
        canvas.strokePath();
      case 'curve':
        // Quadratic bezier (canvas API) sampled as a polyline — the pdf
        // package only exposes cubic curveTo.
        final p0x = x;
        final p0y = yBottom;
        final cx = x + w / 2;
        final cy = yTop + h;
        final p1x = x + w;
        final p1y = yBottom;
        for (var i = 0; i <= 16; i++) {
          final t = i / 16;
          final mt = 1 - t;
          final px = mt * mt * p0x + 2 * mt * t * cx + t * t * p1x;
          final py = mt * mt * p0y + 2 * mt * t * cy + t * t * p1y;
          if (i == 0) {
            canvas.moveTo(px, py);
          } else {
            canvas.lineTo(px, py);
          }
        }
        canvas.strokePath();
      case 'rect':
      case 'square':
      default:
        canvas.drawRect(x, yBottom, w, h);
        if (shape.filled) {
          canvas.fillAndStrokePath();
        } else {
          canvas.strokePath();
        }
    }
  }

  void _pdfArrowHead(
    PdfGraphics canvas,
    double tipX,
    double tipY,
    double scale, {
    required bool pointingLeft,
  }) {
    final dir = pointingLeft ? -1.0 : 1.0;
    final len = 14.0 * scale;
    final wid = 8.0 * scale;
    canvas
      ..moveTo(tipX, tipY)
      ..lineTo(tipX - dir * len, tipY - wid)
      ..lineTo(tipX - dir * len, tipY + wid)
      ..closePath();
    canvas.fillPath();
  }

  void _pdfPolygon(
    PdfGraphics canvas,
    double x,
    double yBottom,
    double w,
    double h,
    int sides,
    bool filled,
  ) {
    final n = sides < 3 ? 3 : sides;
    final cx = x + w / 2;
    final cy = yBottom + h / 2;
    final r = math.min(w, h) / 2;
    for (var i = 0; i < n; i++) {
      final angle = -math.pi / 2 + (2 * math.pi * i / n);
      final px = cx + r * math.cos(angle);
      final py = cy + r * math.sin(angle);
      if (i == 0) {
        canvas.moveTo(px, py);
      } else {
        canvas.lineTo(px, py);
      }
    }
    canvas.closePath();
    if (filled) {
      canvas.fillAndStrokePath(close: true);
    } else {
      canvas.strokePath(close: true);
    }
  }
}
