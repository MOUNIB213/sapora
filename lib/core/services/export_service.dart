/// ExportService: exports boards to PDF, PNG/JPG, SVG, .sboard and PPTX,
/// plus full backup (ZIP) / restore.
///
/// Raster export (PNG/JPG) repaints the page offscreen with
/// [paintBoardPageToCanvas] — a standalone painter that mirrors the live
/// canvas (background pattern, strokes, shapes, text, images) — so it
/// works without the board widget being on screen. [captureViaScreenshot]
/// is the alternative live-widget path (see [ImportService] screenshot
/// wiring).
///
/// PPTX export builds a real .pptx (OOXML zip) with one slide per board
/// page, each slide embedding the page rendered as a PNG. It is a
/// faithful visual export, not editable native shapes.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../models/board_models.dart';
import '../theme/app_theme.dart';
import 'board_store.dart';
import 'pdf_service.dart';

const _uuid = Uuid();

/// Logical board surface, matching `kBoardSize` in board_canvas.dart.
const Size kExportBoardSize = Size(2400, 1600);

enum ExportFormat { pdf, png, jpg, svg, sboard, pptx }

extension ExportFormatX on ExportFormat {
  String get extension => switch (this) {
        ExportFormat.pdf => 'pdf',
        ExportFormat.png => 'png',
        ExportFormat.jpg => 'jpg',
        ExportFormat.svg => 'svg',
        ExportFormat.sboard => 'sboard',
        ExportFormat.pptx => 'pptx',
      };

  String get label => switch (this) {
        ExportFormat.pdf => 'PDF',
        ExportFormat.png => 'PNG image',
        ExportFormat.jpg => 'JPG image',
        ExportFormat.svg => 'SVG vector',
        ExportFormat.sboard => 'SmartBoard file (.sboard)',
        ExportFormat.pptx => 'PowerPoint (.pptx)',
      };
}

enum ExportScope { currentPage, allPages }

/// 1x / 2x / 3x raster scale.
enum ExportQuality { low, medium, high }

extension ExportQualityX on ExportQuality {
  double get pixelRatio => switch (this) {
        ExportQuality.low => 1,
        ExportQuality.medium => 2,
        ExportQuality.high => 3,
      };

  String get label => switch (this) {
        ExportQuality.low => 'Standard (1x)',
        ExportQuality.medium => 'High (2x)',
        ExportQuality.high => 'Ultra (3x)',
      };
}

class ExportOptions {
  const ExportOptions({
    this.format = ExportFormat.pdf,
    this.scope = ExportScope.currentPage,
    this.pageSize = PdfPageSize.a4,
    this.quality = ExportQuality.medium,
    this.includeBackground = true,
  });

  final ExportFormat format;
  final ExportScope scope;
  final PdfPageSize pageSize;
  final ExportQuality quality;

  /// When false, raster/SVG pages use a plain white background instead
  /// of the board background (PDF pages are always white-based).
  final bool includeBackground;
}

class ExportResult {
  ExportResult({
    required this.file,
    required this.format,
    required this.pageCount,
  });

  final File file;
  final ExportFormat format;
  final int pageCount;

  String get path => file.path;
}

class RestoreReport {
  RestoreReport({
    required this.imported,
    required this.skipped,
    required this.errors,
  });

  final List<String> imported;
  final List<String> skipped;
  final List<String> errors;

  String get summary =>
      'Restored ${imported.length} board(s)'
      '${skipped.isEmpty ? '' : ', skipped ${skipped.length}'}'
      '${errors.isEmpty ? '' : ', ${errors.length} error(s)'}';
}

class ExportService {
  ExportService({BoardStore? store, PdfService? pdfService})
      : _store = store ?? BoardStore(),
        _pdfService = pdfService ?? PdfService();

  final BoardStore _store;
  final PdfService _pdfService;

  Future<Directory> get _boardDir async => _store.boardsDir;

  /// Absolute board directory (`boards/<id>`) for resolving image paths.
  Future<String?> boardDirFor(String boardId) async {
    final dir = await _boardDir;
    return '${dir.path}/$boardId';
  }

  String _safeFileName(String title) {
    final cleaned = title.replaceAll(RegExp(r'[^\w\- ]+'), '').trim();
    return cleaned.isEmpty ? 'board' : cleaned.replaceAll(' ', '_');
  }

  Future<Directory> _outputDir(Directory? outputDir) async {
    if (outputDir != null) return outputDir;
    return getTemporaryDirectory();
  }

  List<BoardPage> _pagesInScope(BoardDocument doc, ExportOptions options) {
    if (options.scope == ExportScope.allPages) return doc.pages;
    return doc.pages.isEmpty ? const [] : [doc.currentPage];
  }

  /// Main entry point: exports [doc] per [options] and returns the file.
  Future<ExportResult> exportBoard(
    BoardDocument doc,
    ExportOptions options, {
    Directory? outputDir,
    void Function(double progress)? onProgress,
  }) async {
    final pages = _pagesInScope(doc, options);
    if (pages.isEmpty) {
      throw StateError('This board has no pages to export.');
    }
    final out = await _outputDir(outputDir);
    final boardDir = await boardDirFor(doc.id);
    switch (options.format) {
      case ExportFormat.pdf:
        final file = await _pdfService.savePdf(
          doc,
          pages,
          boardDir,
          PdfExportOptions(
            pageSize: options.pageSize,
            includeBackground: options.includeBackground,
          ),
          out,
          onProgress: onProgress,
        );
        return ExportResult(file: file, format: options.format, pageCount: pages.length);
      case ExportFormat.png:
      case ExportFormat.jpg:
        final files = <File>[];
        for (var i = 0; i < pages.length; i++) {
          final bytes = await renderPageToImageBytes(
            pages[i],
            boardDir,
            format: options.format,
            pixelRatio: options.quality.pixelRatio,
            includeBackground: options.includeBackground,
          );
          final suffix = pages.length > 1 ? '_p${i + 1}' : '';
          final file = File(
            '${out.path}/${_safeFileName(doc.title)}$suffix.${options.format.extension}',
          );
          await file.writeAsBytes(bytes, flush: true);
          files.add(file);
          onProgress?.call((i + 1) / pages.length);
        }
        // Multi-page raster export returns the first file; the rest sit
        // next to it with _p2, _p3 suffixes.
        return ExportResult(
          file: files.first,
          format: options.format,
          pageCount: pages.length,
        );
      case ExportFormat.svg:
        final file = await exportSvg(doc, pages, boardDir, options, out);
        return ExportResult(file: file, format: options.format, pageCount: pages.length);
      case ExportFormat.sboard:
        final file = await _store.exportBoardFile(doc.id);
        return ExportResult(file: file, format: options.format, pageCount: pages.length);
      case ExportFormat.pptx:
        final file = await exportPptx(doc, pages, boardDir, options, out,
            onProgress: onProgress);
        return ExportResult(file: file, format: options.format, pageCount: pages.length);
    }
  }

  /// Shares an exported file with the system share sheet.
  Future<void> shareFile(File file, {String subject = 'SmartBoard export'}) =>
      SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], subject: subject),
      );

  // --- Raster (PNG/JPG) ----------------------------------------------------

  /// Renders one page offscreen to PNG or JPG bytes.
  Future<Uint8List> renderPageToImageBytes(
    BoardPage page,
    String? boardDir, {
    ExportFormat format = ExportFormat.png,
    double pixelRatio = 2,
    bool includeBackground = true,
  }) async {
    final image = await renderPageToImage(
      page,
      boardDir,
      pixelRatio: pixelRatio,
      includeBackground: includeBackground,
    );
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) {
      throw StateError('Failed to encode the page image.');
    }
    final pngBytes = byteData.buffer.asUint8List();
    if (format == ExportFormat.jpg) {
      return pngBytesToJpg(pngBytes, quality: 90);
    }
    return pngBytes;
  }

  /// PNG bytes -> JPG bytes via package:image. Public so tests can call
  /// it directly.
  static Uint8List pngBytesToJpg(Uint8List pngBytes, {int quality = 90}) {
    final decoded = img.decodeImage(pngBytes);
    if (decoded == null) {
      throw StateError('Failed to decode the rendered page for JPG export.');
    }
    return Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
  }

  /// Renders one page offscreen to a [ui.Image] at [pixelRatio].
  Future<ui.Image> renderPageToImage(
    BoardPage page,
    String? boardDir, {
    double pixelRatio = 2,
    bool includeBackground = true,
  }) async {
    final images = <String, ui.Image>{};
    if (boardDir != null) {
      for (final el in page.elements.whereType<ImageElement>()) {
        if (el.imagePath.isEmpty) continue;
        final file = File('$boardDir/${el.imagePath}');
        if (await file.exists()) {
          try {
            images[el.id] =
                await decodeImageFromList(await file.readAsBytes());
          } catch (_) {
            // Missing/unreadable image: painted as a placeholder.
          }
        }
      }
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    paintBoardPageToCanvas(
      canvas,
      page,
      kExportBoardSize,
      images,
      includeBackground: includeBackground,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (kExportBoardSize.width * pixelRatio).round(),
      (kExportBoardSize.height * pixelRatio).round(),
    );
    picture.dispose();
    for (final img in images.values) {
      img.dispose();
    }
    return image;
  }

  // --- SVG -----------------------------------------------------------------

  /// Writes one SVG file per page (first page returned when several).
  /// Strokes become `<path>`, shapes become rect/ellipse/polygon, text
  /// becomes `<text>`, images become `<image>` with base64 data URIs.
  Future<File> exportSvg(
    BoardDocument doc,
    List<BoardPage> pages,
    String? boardDir,
    ExportOptions options,
    Directory outputDir,
  ) async {
    File? first;
    for (var i = 0; i < pages.length; i++) {
      final svg = await buildSvgForPage(
        pages[i],
        boardDir,
        includeBackground: options.includeBackground,
      );
      final suffix = pages.length > 1 ? '_p${i + 1}' : '';
      final file = File(
        '${outputDir.path}/${_safeFileName(doc.title)}$suffix.svg',
      );
      await file.writeAsString(svg, flush: true);
      first ??= file;
    }
    return first!;
  }

  /// Builds the SVG document string for one page.
  Future<String> buildSvgForPage(
    BoardPage page,
    String? boardDir, {
    bool includeBackground = true,
  }) async {
    final buf = StringBuffer()
      ..writeln(
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink" '
        'width="2400" height="1600" viewBox="0 0 2400 1600">',
      );
    final bg = includeBackground
        ? AppTheme.pageBackground(page.background)
        : Colors.white;
    buf.writeln(
      '<rect x="0" y="0" width="2400" height="1600" fill="${_hex(bg)}"/>',
    );
    if (includeBackground) {
      buf.writeln(_backgroundPatternSvg(page.background));
    }
    final sorted = [...page.elements]
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    for (final el in sorted) {
      if (el is StrokeElement) {
        buf.writeln(_strokeSvg(el));
      } else if (el is ShapeElement) {
        buf.writeln(_shapeSvg(el));
      } else if (el is TextElement) {
        buf.writeln(_textSvg(el));
      } else if (el is ImageElement) {
        buf.writeln(await _imageSvg(el, boardDir));
      } else if (el is CustomElement && el.type == 'svg') {
        buf.writeln(
          '<!-- svg element ${el.id}: source ${el.data['originalName'] ?? ''} '
          'not inlined; see board assets -->',
        );
      }
    }
    buf.writeln('</svg>');
    return buf.toString();
  }

  String _hex(Color color) =>
      '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';

  String _backgroundPatternSvg(BackgroundType background) {
    switch (background) {
      case BackgroundType.grid:
        return '<defs><pattern id="grid" width="40" height="40" '
            'patternUnits="userSpaceOnUse"><path d="M 40 0 L 0 0 0 40" '
            'fill="none" stroke="#E0E0E0" stroke-width="1"/></pattern></defs>'
            '<rect width="2400" height="1600" fill="url(#grid)"/>';
      case BackgroundType.lines:
        return '<defs><pattern id="lines" width="40" height="40" '
            'patternUnits="userSpaceOnUse"><line x1="0" y1="0" x2="40" y2="0" '
            'stroke="#E0E0E0" stroke-width="1"/></pattern></defs>'
            '<rect width="2400" height="1600" fill="url(#lines)"/>';
      case BackgroundType.dots:
        return '<defs><pattern id="dots" width="32" height="32" '
            'patternUnits="userSpaceOnUse"><circle cx="16" cy="16" r="1.5" '
            'fill="#BDBDBD"/></pattern></defs>'
            '<rect width="2400" height="1600" fill="url(#dots)"/>';
      case BackgroundType.engineering:
        return '<defs><pattern id="eng" width="100" height="100" '
            'patternUnits="userSpaceOnUse"><path d="M 100 0 L 0 0 0 100" '
            'fill="none" stroke="#B9B09A" stroke-width="1"/>'
            '<path d="M 20 0 L 20 100 M 40 0 L 40 100 M 60 0 L 60 100 '
            'M 80 0 L 80 100 M 0 20 L 100 20 M 0 40 L 100 40 '
            'M 0 60 L 100 60 M 0 80 L 100 80" '
            'stroke="#D8D2C0" stroke-width="1"/></pattern></defs>'
            '<rect width="2400" height="1600" fill="url(#eng)"/>';
      case BackgroundType.white:
      case BackgroundType.black:
        return '';
    }
  }

  String _strokeSvg(StrokeElement stroke) {
    if (stroke.points.isEmpty) return '';
    final color = _hex(Color(stroke.color.toARGB32()));
    final d = StringBuffer();
    d.write('M ${stroke.points.first.dx} ${stroke.points.first.dy}');
    for (var i = 1; i < stroke.points.length; i++) {
      d.write(' L ${stroke.points[i].dx} ${stroke.points[i].dy}');
    }
    return '<path d="$d" fill="none" stroke="$color" '
        'stroke-width="${stroke.strokeWidth}" stroke-linecap="round" '
        'stroke-linejoin="round" opacity="${stroke.opacity}"/>';
  }

  String _shapeSvg(ShapeElement shape) {
    final stroke = _hex(Color(shape.strokeColor));
    final fill = shape.filled
        ? _hex(Color(shape.fillColor))
        : 'none';
    final x = shape.x;
    final y = shape.y;
    final w = shape.width;
    final h = shape.height;
    final common =
        'stroke="$stroke" stroke-width="${shape.strokeWidth}" fill="$fill"';
    switch (shape.shapeKind) {
      case 'circle':
      case 'ellipse':
        return '<ellipse cx="${x + w / 2}" cy="${y + h / 2}" '
            'rx="${w / 2}" ry="${h / 2}" $common/>';
      case 'triangle':
        return '<polygon points="${x + w / 2},$y ${x + w},${y + h} $x,${y + h}" $common/>';
      case 'polygon':
        final n = shape.sides < 3 ? 3 : shape.sides;
        final cx = x + w / 2;
        final cy = y + h / 2;
        final r = math.min(w, h) / 2;
        final points = <String>[];
        for (var i = 0; i < n; i++) {
          final angle = -math.pi / 2 + (2 * math.pi * i / n);
          points.add(
            '${cx + r * math.cos(angle)},${cy + r * math.sin(angle)}',
          );
        }
        return '<polygon points="${points.join(' ')}" $common/>';
      case 'line':
      case 'arrow':
      case 'doubleArrow':
        final marker = shape.shapeKind == 'line'
            ? ''
            : ' marker-end="url(#arrowHead)"';
        return '<line x1="$x" y1="${y + h / 2}" x2="${x + w}" '
            'y2="${y + h / 2}" $common$marker/>';
      default:
        return '<rect x="$x" y="$y" width="$w" height="$h" $common/>';
    }
  }

  String _textSvg(TextElement el) {
    final color = _hex(Color(el.color));
    final anchor = switch (el.align) {
      'center' => 'middle',
      'right' => 'end',
      _ => 'start',
    };
    final x = el.align == 'center'
        ? el.x + el.width / 2
        : el.align == 'right'
            ? el.x + el.width
            : el.x;
    return '<text x="$x" y="${el.y + el.fontSize}" font-size="${el.fontSize}" '
        'fill="$color" text-anchor="$anchor" '
        'font-weight="${el.bold ? 'bold' : 'normal'}" '
        'font-style="${el.italic ? 'italic' : 'normal'}" '
        'text-decoration="${el.underline ? 'underline' : 'none'}">'
        '${_escapeXml(el.text)}</text>';
  }

  Future<String> _imageSvg(ImageElement el, String? boardDir) async {
    if (boardDir == null || el.imagePath.isEmpty) {
      return '<rect x="${el.x}" y="${el.y}" width="${el.width}" '
          'height="${el.height}" fill="#EEEEEE" stroke="#9E9E9E"/>';
    }
    final file = File('$boardDir/${el.imagePath}');
    if (!await file.exists()) {
      return '<rect x="${el.x}" y="${el.y}" width="${el.width}" '
          'height="${el.height}" fill="#EEEEEE" stroke="#9E9E9E"/>';
    }
    final bytes = await file.readAsBytes();
    final ext = el.imagePath.split('.').last.toLowerCase();
    final mime = switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      _ => 'image/png',
    };
    final b64 = base64Encode(bytes);
    return '<image x="${el.x}" y="${el.y}" width="${el.width}" '
        'height="${el.height}" xlink:href="data:$mime;base64,$b64"/>';
  }

  String _escapeXml(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  // --- PPTX ----------------------------------------------------------------

  /// Builds a real .pptx: one slide per board page, each slide showing
  /// the page rendered as a PNG.
  Future<File> exportPptx(
    BoardDocument doc,
    List<BoardPage> pages,
    String? boardDir,
    ExportOptions options,
    Directory outputDir, {
    void Function(double progress)? onProgress,
  }) async {
    final archive = Archive();
    archive.addFile(_textFile(
      '[Content_Types].xml',
      _pptxContentTypes(pages.length),
    ));
    archive.addFile(_textFile('_rels/.rels', _pptxRootRels()));
    archive.addFile(_textFile(
      'ppt/_rels/presentation.xml.rels',
      _pptxPresentationRels(pages.length),
    ));
    archive.addFile(_textFile(
      'ppt/presentation.xml',
      _pptxPresentation(pages.length),
    ));
    for (var i = 0; i < pages.length; i++) {
      final png = await renderPageToImageBytes(
        pages[i],
        boardDir,
        format: ExportFormat.png,
        pixelRatio: options.quality.pixelRatio,
        includeBackground: options.includeBackground,
      );
      archive.addFile(ArchiveFile(
        'ppt/media/image${i + 1}.png',
        png.length,
        png,
      ));
      archive.addFile(_textFile(
        'ppt/slides/slide${i + 1}.xml',
        _pptxSlide(pages[i].title, i + 1),
      ));
      archive.addFile(_textFile(
        'ppt/slides/_rels/slide${i + 1}.xml.rels',
        _pptxSlideRels(),
      ));
      onProgress?.call((i + 1) / pages.length);
    }
    final bytes = ZipEncoder().encode(archive);
    final file = File(
      '${outputDir.path}/${_safeFileName(doc.title)}.pptx',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  ArchiveFile _textFile(String name, String content) {
    final bytes = utf8.encode(content);
    return ArchiveFile(name, bytes.length, bytes);
  }

  String _pptxContentTypes(int slideCount) {
    final slides = StringBuffer();
    for (var i = 1; i <= slideCount; i++) {
      slides.writeln(
        '<Override PartName="/ppt/slides/slide$i.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.'
        'presentationml.slide+xml"/>',
      );
    }
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="xml" ContentType="application/xml"/>
<Default Extension="png" ContentType="image/png"/>
<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
$slides</Types>''';
  }

  String _pptxRootRels() => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
</Relationships>''';

  String _pptxPresentationRels(int slideCount) {
    final rels = StringBuffer();
    for (var i = 1; i <= slideCount; i++) {
      rels.writeln(
        '<Relationship Id="rId$i" Type="http://schemas.openxmlformats.org/'
        'officeDocument/2006/relationships/slide" '
        'Target="slides/slide$i.xml"/>',
      );
    }
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
$rels</Relationships>''';
  }

  String _pptxPresentation(int slideCount) {
    final slides = StringBuffer();
    for (var i = 1; i <= slideCount; i++) {
      slides.writeln('<p:sldId id="${255 + i}" r:id="rId$i"/>');
    }
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
<p:sldIdLst>$slides</p:sldIdLst>
<p:sldSz cx="9144000" cy="6096000"/>
<p:notesSz cx="6858000" cy="9144000"/>
</p:presentation>''';
  }

  String _pptxSlide(String title, int index) {
    final safeTitle = _escapeXml(title);
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
<p:cSld><p:spTree>
<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="9144000" cy="6096000"/><a:chOff x="0" y="0"/><a:chExt cx="9144000" cy="6096000"/></a:xfrm></p:grpSpPr>
<p:pic><p:nvPicPr><p:cNvPr id="2" name="$safeTitle"/><p:cNvPicPr/></p:nvPicPr>
<p:blipFill><a:blip r:embed="rId1"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>
<p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="9144000" cy="6096000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>
</p:pic>
</p:spTree></p:cSld>
<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>
</p:sld>''';
  }

  String _pptxSlideRels() => '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>
</Relationships>''';

  // --- Backup / restore ----------------------------------------------------

  /// Backs up every board (JSON + assets) into one ZIP file.
  /// Returns the ZIP file in the temp directory (or [outputDir]).
  Future<File> backupAll({Directory? outputDir}) async {
    final boards = await _store.listBoards();
    final archive = Archive();
    final manifest = {
      'format': 'smartboard-backup',
      'formatVersion': 1,
      'createdAt': DateTime.now().toIso8601String(),
      'boardCount': boards.length,
      'boards': boards.map((b) => b.id).toList(),
    };
    archive.addFile(_textFile(
      'manifest.json',
      const JsonEncoder.withIndent('  ').convert(manifest),
    ));
    final boardsRoot = await _boardDir;
    for (final board in boards) {
      final jsonFile = File('${boardsRoot.path}/${board.id}.json');
      if (await jsonFile.exists()) {
        final bytes = await jsonFile.readAsBytes();
        archive.addFile(
          ArchiveFile('boards/${board.id}.json', bytes.length, bytes),
        );
      }
      final assets = Directory('${boardsRoot.path}/${board.id}/assets');
      if (await assets.exists()) {
        await for (final entity in assets.list()) {
          if (entity is File) {
            final bytes = await entity.readAsBytes();
            archive.addFile(ArchiveFile(
              'boards/${board.id}/assets/${entity.uri.pathSegments.last}',
              bytes.length,
              bytes,
            ));
          }
        }
      }
    }
    final bytes = ZipEncoder().encode(archive);
    final out = await _outputDir(outputDir);
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final file = File('${out.path}/smartboard-backup-$stamp.zip');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Restores boards from a backup ZIP. Validates the manifest and the
  /// board format version; corrupt entries are skipped and reported,
  /// never aborting the whole restore.
  Future<RestoreReport> restoreBackup(File zipFile) async {
    final imported = <String>[];
    final skipped = <String>[];
    final errors = <String>[];
    if (!await zipFile.exists()) {
      return RestoreReport(
        imported: imported,
        skipped: skipped,
        errors: ['Backup file not found: ${zipFile.path}'],
      );
    }
    late Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(await zipFile.readAsBytes());
    } catch (e) {
      return RestoreReport(
        imported: imported,
        skipped: skipped,
        errors: ['Not a valid backup ZIP: $e'],
      );
    }
    final manifestFile = _findArchiveFile(archive, 'manifest.json');
    if (manifestFile != null) {
      try {
        final manifest = jsonDecode(
          utf8.decode(manifestFile.content as List<int>),
        ) as Map<String, dynamic>;
        if (manifest['format'] != 'smartboard-backup') {
          errors.add('This ZIP is not a SmartBoard backup (bad manifest).');
          return RestoreReport(imported: imported, skipped: skipped, errors: errors);
        }
        if ((manifest['formatVersion'] as num?)?.toInt() != 1) {
          errors.add(
            'Unsupported backup version: ${manifest['formatVersion']}.',
          );
          return RestoreReport(imported: imported, skipped: skipped, errors: errors);
        }
      } catch (e) {
        errors.add('Could not read the backup manifest: $e');
        return RestoreReport(imported: imported, skipped: skipped, errors: errors);
      }
    } else {
      errors.add('No manifest.json in this backup; importing by file scan.');
    }

    final boardsRoot = await _boardDir;
    final boardJsons = archive.files
        .where((f) => f.name.startsWith('boards/') && f.name.endsWith('.json'))
        .toList();
    for (final entry in boardJsons) {
      final id = entry.name.split('/')[1].split('.').first;
      try {
        final doc = BoardDocument.fromJsonString(
          utf8.decode(entry.content as List<int>),
        );
        final targetId = await _store.loadBoard(doc.id) == null ? doc.id : _uuid.v4();
        final restored = BoardDocument(
          id: targetId,
          title: doc.title,
          folderId: doc.folderId,
          pages: doc.pages,
          currentPageIndex: doc.currentPageIndex,
          createdAt: doc.createdAt,
          updatedAt: DateTime.now(),
        );
        await _store.saveBoard(restored);
        // Copy assets for this board.
        final assetPrefix = 'boards/$id/assets/';
        for (final asset in archive.files) {
          if (!asset.name.startsWith(assetPrefix)) continue;
          final name = asset.name.substring(assetPrefix.length);
          if (name.isEmpty) continue;
          final dir = Directory('${boardsRoot.path}/$targetId/assets');
          await dir.create(recursive: true);
          await File('${dir.path}/$name')
              .writeAsBytes(asset.content as List<int>, flush: true);
        }
        imported.add(restored.title);
      } catch (e) {
        skipped.add(id);
        errors.add('Skipped corrupt board $id: $e');
      }
    }
    if (boardJsons.isEmpty) {
      errors.add('No board files found in this backup.');
    }
    return RestoreReport(imported: imported, skipped: skipped, errors: errors);
  }

  ArchiveFile? _findArchiveFile(Archive archive, String name) {
    for (final file in archive.files) {
      if (file.name == name) return file;
    }
    return null;
  }
}

// --- Offscreen raster painting ---------------------------------------------

/// Paints one board page onto [canvas] at [size] (board coordinates).
/// Mirrors the live canvas: background fill + pattern, strokes, shapes,
/// text (via [TextPainter]) and images from [images] (keyed by element
/// id). Used by raster export and by tests.
void paintBoardPageToCanvas(
  Canvas canvas,
  BoardPage page,
  Size size,
  Map<String, ui.Image> images, {
  bool includeBackground = true,
}) {
  final bg = includeBackground
      ? AppTheme.pageBackground(page.background)
      : Colors.white;
  canvas.drawRect(
    Rect.fromLTWH(0, 0, size.width, size.height),
    Paint()..color = bg,
  );
  if (includeBackground) {
    _paintBackgroundPatternCanvas(canvas, page.background, size);
  }
  final sorted = [...page.elements]
    ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
  for (final el in sorted) {
    if (el is StrokeElement) {
      _paintStrokeCanvas(canvas, el);
    } else if (el is ShapeElement) {
      _paintShapeCanvas(canvas, el);
    } else if (el is TextElement) {
      _paintTextCanvas(canvas, el);
    } else if (el is ImageElement) {
      final image = images[el.id];
      final rect = Rect.fromLTWH(el.x, el.y, el.width, el.height);
      if (image != null) {
        canvas.save();
        if (el.rotation != 0) {
          canvas.translate(rect.center.dx, rect.center.dy);
          canvas.rotate(el.rotation);
          canvas.translate(-rect.center.dx, -rect.center.dy);
        }
        paintImage(
          canvas: canvas,
          rect: rect,
          image: image,
          fit: BoxFit.fill,
        );
        canvas.restore();
      } else {
        canvas.drawRect(
          rect,
          Paint()..color = const Color(0xFFEEEEEE),
        );
        canvas.drawRect(
          rect,
          Paint()
            ..color = const Color(0xFF9E9E9E)
            ..style = PaintingStyle.stroke,
        );
      }
    }
  }
}

void _paintBackgroundPatternCanvas(
  Canvas canvas,
  BackgroundType background,
  Size size,
) {
  final step = switch (background) {
    BackgroundType.grid => 40.0,
    BackgroundType.lines => 40.0,
    BackgroundType.dots => 32.0,
    BackgroundType.engineering => 20.0,
    _ => null,
  };
  if (step == null) return;
  if (background == BackgroundType.dots) {
    final paint = Paint()..color = const Color(0xFFBDBDBD);
    for (var x = step / 2; x < size.width; x += step) {
      for (var y = step / 2; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 1.5, paint);
      }
    }
    return;
  }
  final paint = Paint()
    ..color = const Color(0xFFE0E0E0)
    ..strokeWidth = 1;
  if (background == BackgroundType.lines) {
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    return;
  }
  for (var x = step; x < size.width; x += step) {
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
  }
  for (var y = step; y < size.height; y += step) {
    canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
  }
  if (background == BackgroundType.engineering) {
    final major = Paint()
      ..color = const Color(0xFFB9B09A)
      ..strokeWidth = 1;
    for (var x = 100.0; x < size.width; x += 100) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), major);
    }
    for (var y = 100.0; y < size.height; y += 100) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), major);
    }
  }
}

void _paintStrokeCanvas(Canvas canvas, StrokeElement stroke) {
  if (stroke.points.isEmpty) return;
  final paint = Paint()
    ..color = Color(stroke.color.toARGB32()).withValues(alpha: stroke.opacity)
    ..strokeWidth = stroke.strokeWidth
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;
  if (stroke.points.length == 1) {
    canvas.drawPoints(ui.PointMode.points, stroke.points, paint);
    return;
  }
  final path = Path()..moveTo(stroke.points.first.dx, stroke.points.first.dy);
  for (var i = 1; i < stroke.points.length; i++) {
    path.lineTo(stroke.points[i].dx, stroke.points[i].dy);
  }
  canvas.drawPath(path, paint);
}

void _paintShapeCanvas(Canvas canvas, ShapeElement shape) {
  final rect = Rect.fromLTWH(shape.x, shape.y, shape.width, shape.height);
  final strokePaint = Paint()
    ..color = Color(shape.strokeColor)
    ..strokeWidth = shape.strokeWidth
    ..style = PaintingStyle.stroke;
  final fillPaint = Paint()
    ..color = Color(shape.fillColor)
    ..style = PaintingStyle.fill;

  void drawBoth(Path path) {
    if (shape.filled) canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, strokePaint);
  }

  switch (shape.shapeKind) {
    case 'line':
      canvas.drawLine(
        Offset(shape.x, shape.y),
        Offset(shape.x + shape.width, shape.y + shape.height),
        strokePaint,
      );
    case 'arrow':
    case 'doubleArrow':
      final midY = rect.center.dy;
      canvas.drawLine(Offset(rect.left, midY), Offset(rect.right, midY), strokePaint);
      _arrowHeadCanvas(canvas, Offset(rect.right, midY), strokePaint, pointingLeft: false);
      if (shape.shapeKind == 'doubleArrow') {
        _arrowHeadCanvas(canvas, Offset(rect.left, midY), strokePaint, pointingLeft: true);
      }
    case 'rect':
    case 'square':
      drawBoth(Path()..addRect(rect));
    case 'circle':
    case 'ellipse':
      drawBoth(Path()..addOval(rect));
    case 'triangle':
      drawBoth(
        Path()
          ..moveTo(rect.center.dx, rect.top)
          ..lineTo(rect.right, rect.bottom)
          ..lineTo(rect.left, rect.bottom)
          ..close(),
      );
    case 'polygon':
      final n = shape.sides < 3 ? 3 : shape.sides;
      final path = Path();
      for (var i = 0; i < n; i++) {
        final angle = -math.pi / 2 + (2 * math.pi * i / n);
        final point = Offset(
          rect.center.dx + math.min(rect.width, rect.height) / 2 * math.cos(angle),
          rect.center.dy + math.min(rect.width, rect.height) / 2 * math.sin(angle),
        );
        if (i == 0) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      path.close();
      drawBoth(path);
    case 'arc':
      drawBoth(Path()..addArc(rect, 0, math.pi));
    case 'curve':
      canvas.drawPath(
        Path()
          ..moveTo(rect.left, rect.bottom)
          ..quadraticBezierTo(
            rect.center.dx,
            rect.top - rect.height,
            rect.right,
            rect.bottom,
          ),
        strokePaint,
      );
    default:
      drawBoth(Path()..addRect(rect));
  }
}

void _arrowHeadCanvas(
  Canvas canvas,
  Offset tip,
  Paint paint, {
  required bool pointingLeft,
}) {
  const headLength = 14.0;
  const headWidth = 8.0;
  final dir = pointingLeft ? -1.0 : 1.0;
  final path = Path()
    ..moveTo(tip.dx, tip.dy)
    ..lineTo(tip.dx - dir * headLength, tip.dy - headWidth)
    ..lineTo(tip.dx - dir * headLength, tip.dy + headWidth)
    ..close();
  canvas.drawPath(
    path,
    Paint()
      ..color = paint.color
      ..style = PaintingStyle.fill,
  );
}

void _paintTextCanvas(Canvas canvas, TextElement el) {
  final painter = TextPainter(
    text: TextSpan(
      text: el.text,
      style: TextStyle(
        fontSize: el.fontSize,
        color: Color(el.color),
        fontWeight: el.bold ? FontWeight.bold : FontWeight.normal,
        fontStyle: el.italic ? FontStyle.italic : FontStyle.normal,
        decoration:
            el.underline ? TextDecoration.underline : TextDecoration.none,
        fontFamily: el.fontFamily.isEmpty ? null : el.fontFamily,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: switch (el.align) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    },
  )..layout(maxWidth: el.width > 0 ? el.width : 2400);
  painter.paint(canvas, Offset(el.x, el.y));
}
