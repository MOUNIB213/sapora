/// ImportService: brings images, PDFs, Office/text/SVG files and board
/// screenshots onto a board as real, editable elements.
///
/// Imported images become normal [ImageElement]s, so strokes drawn on top
/// are separate [StrokeElement]s — deleting an annotation never touches
/// the image underneath.
///
/// PDF note: `pdfrx` was dropped (see PHASE_NOTES.md — every published
/// 1.2.x/1.3.x version fails to compile under Dart 3.14). PDF import
/// therefore uses a pure-Dart pass: it counts pages, extracts embedded
/// JPEG images, and extracts text from content streams, and reports
/// honestly what it did via [PdfImportResult.rendered] (always false)
/// and [PdfImportResult.note]. Pages are NOT rendered as images.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:screenshot/screenshot.dart';
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../models/board_models.dart';
import 'board_store.dart';

const _uuid = Uuid();

/// The [ScreenshotController] the board screen must attach to the live
/// board widget for screenshot import to work.
///
/// Coordinator wiring (one line in BoardScreen, around BoardCanvas):
/// ```dart
/// Screenshot(controller: importScreenshotController, child: BoardCanvas(...))
/// ```
/// Without that wrapper, [ImportService.importScreenshot] throws an
/// [ImportException] explaining the missing wiring instead of failing
/// silently.
final ScreenshotController importScreenshotController =
    ScreenshotController();

class ImportException implements Exception {
  ImportException(this.message);
  final String message;
  @override
  String toString() => 'ImportException: $message';
}

/// One element produced by an import, with a human-readable label for the
/// import sheet.
class ImportedItem {
  ImportedItem({
    required this.element,
    required this.label,
    this.thumbnailPath,
  });

  final BoardElement element;
  final String label;
  final String? thumbnailPath;
}

/// Result of importing a PDF file.
class PdfImportResult {
  PdfImportResult({
    required this.pageCount,
    required this.pages,
    required this.rendered,
    this.textElements = const [],
    this.note,
  });

  /// Number of pages the file claims to have.
  final int pageCount;

  /// One [ImageElement] per embedded image extracted from the file.
  final List<ImageElement> pages;

  /// True when every page was rendered to an image. Always false for the
  /// pure-Dart fallback (see the file doc comment).
  final bool rendered;

  /// Editable [TextElement]s holding text extracted from the PDF's
  /// content streams (one per page that contained text).
  final List<TextElement> textElements;

  /// Human-readable explanation of what was (and was not) imported.
  final String? note;
}

/// Result of importing a docx / pptx / xlsx file.
class OfficeImportResult {
  OfficeImportResult({
    required this.kind,
    required this.sections,
    required this.textRunCount,
    required this.elements,
    required this.summary,
  });

  /// 'docx', 'pptx' or 'xlsx'.
  final String kind;

  /// Number of sections (slides for pptx, sheets for xlsx, 1 for docx).
  final int sections;

  /// Number of text runs / paragraphs extracted.
  final int textRunCount;

  /// Editable [TextElement]s, one per section (chunked if very long).
  final List<TextElement> elements;

  /// e.g. "3 slides, 42 text runs".
  final String summary;
}

/// What [ImportService.importFile] produced for one picked file.
class ImportOutcome {
  ImportOutcome({
    required this.elements,
    required this.summary,
    this.pdf,
    this.office,
  });

  final List<BoardElement> elements;
  final String summary;
  final PdfImportResult? pdf;
  final OfficeImportResult? office;
}

class ImportService {
  ImportService({BoardStore? store}) : _store = store ?? BoardStore();

  final BoardStore _store;

  static const List<String> supportedExtensions = [
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'bmp',
    'pdf',
    'docx',
    'pptx',
    'xlsx',
    'txt',
    'md',
    'svg',
  ];

  // --- Pickers -------------------------------------------------------------

  /// Picks images from the gallery (multi-select). Returns null when the
  /// user cancels or permission is denied — never throws for those cases.
  Future<List<XFile>?> pickImages() async {
    try {
      final files = await ImagePicker().pickMultiImage();
      if (files.isEmpty) return null;
      return files;
    } on PlatformException catch (e) {
      throw ImportException(_pickerErrorMessage(e));
    }
  }

  /// Picks a single photo from the camera. Null on cancel / denial.
  Future<XFile?> pickImageFromCamera() async {
    try {
      return await ImagePicker().pickImage(source: ImageSource.camera);
    } on PlatformException catch (e) {
      throw ImportException(_pickerErrorMessage(e));
    }
  }

  /// Picks files (images, PDF, Office, text, SVG). Null on cancel.
  Future<List<File>?> pickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.custom,
        allowedExtensions: supportedExtensions,
      );
      if (result == null) return null;
      final files = result.files
          .where((f) => f.path != null)
          .map((f) => File(f.path!))
          .toList();
      return files.isEmpty ? null : files;
    } on PlatformException catch (e) {
      throw ImportException(_pickerErrorMessage(e));
    }
  }

  String _pickerErrorMessage(PlatformException e) {
    final code = e.code.toLowerCase();
    if (code.contains('permission') || code.contains('denied')) {
      return 'Permission denied. Allow access in the system settings '
          'and try again.';
    }
    return 'Could not open the picker: ${e.message ?? e.code}';
  }

  // --- Asset helpers -------------------------------------------------------

  Future<Directory> _assetsDir(String boardId) =>
      _store.assetsDir(boardId);

  Future<String> _uniqueName(Directory dir, String name) async {
    final base = name.replaceAll(RegExp(r'[^\w\-.]+'), '_');
    var candidate = base.isEmpty ? 'import_${_uuid.v4()}.bin' : base;
    var i = 1;
    while (await File('${dir.path}/$candidate').exists()) {
      final dot = base.lastIndexOf('.');
      final stem = dot > 0 ? base.substring(0, dot) : base;
      final ext = dot > 0 ? base.substring(dot) : '';
      candidate = '${stem}_$i$ext';
      i++;
    }
    return candidate;
  }

  String _relativeAssetPath(String fileName) => 'assets/$fileName';

  /// Places elements on a simple diagonal cascade so batch imports do not
  /// all land exactly on top of each other. [index] is the element's
  /// position in the batch.
  static ({double x, double y}) cascadePosition(int index) =>
      (x: 80.0 + (index % 5) * 48.0, y: 80.0 + (index % 5) * 48.0);

  // --- Images --------------------------------------------------------------

  /// Copies [source] into the board's assets dir and returns an
  /// [ImageElement]. Images larger than 4096 px on either side are
  /// downscaled with package:image (quality preserved otherwise — the
  /// original bytes are copied untouched when no resize is needed).
  Future<ImageElement> importImageFile(
    File source,
    String boardId, {
    double x = 80,
    double y = 80,
    double maxBoardWidth = 800,
  }) async {
    if (!await source.exists()) {
      throw ImportException('Image file not found: ${source.path}');
    }
    final bytes = await source.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw ImportException(
        'Not a readable image: ${source.uri.pathSegments.last}',
      );
    }
    final dir = await _assetsDir(boardId);
    final fileName = await _uniqueName(
      dir,
      source.uri.pathSegments.last,
    );
    final outFile = File('${dir.path}/$fileName');
    var width = decoded.width.toDouble();
    var height = decoded.height.toDouble();
    if (decoded.width > 4096 || decoded.height > 4096) {
      final scale = 4096 / math.max(decoded.width, decoded.height);
      final resized = img.copyResize(
        decoded,
        width: (decoded.width * scale).round(),
        height: (decoded.height * scale).round(),
      );
      await outFile.writeAsBytes(img.encodePng(resized), flush: true);
      width = resized.width.toDouble();
      height = resized.height.toDouble();
    } else {
      await outFile.writeAsBytes(bytes, flush: true);
    }
    final boardScale = width > maxBoardWidth ? maxBoardWidth / width : 1.0;
    return ImageElement(
      id: _uuid.v4(),
      x: x,
      y: y,
      width: width * boardScale,
      height: height * boardScale,
      imagePath: _relativeAssetPath(fileName),
      originalName: source.uri.pathSegments.last,
    );
  }

  /// Imports several image files, cascading their positions.
  Future<List<ImageElement>> importImageFiles(
    List<File> sources,
    String boardId,
  ) async {
    final result = <ImageElement>[];
    for (var i = 0; i < sources.length; i++) {
      final pos = cascadePosition(i);
      try {
        result.add(
          await importImageFile(
            sources[i],
            boardId,
            x: pos.x,
            y: pos.y,
          ),
        );
      } on ImportException {
        // One unreadable file must not abort the whole batch; the
        // caller reports the count imported vs picked.
        continue;
      }
    }
    return result;
  }

  // --- PDF -----------------------------------------------------------------

  /// Imports a PDF with the pure-Dart fallback (see the file doc
  /// comment): counts pages, extracts embedded JPEG images as
  /// [ImageElement]s and text from content streams as [TextElement]s.
  /// Pages are NOT rendered to images — [PdfImportResult.rendered] is
  /// always false and [PdfImportResult.note] says so.
  Future<PdfImportResult> importPdf(
    File source,
    String boardId, {
    double dpi = 150,
  }) async {
    if (!await source.exists()) {
      throw ImportException('PDF file not found: ${source.path}');
    }
    return importPdfFallback(source, boardId);
  }

  /// Pure-Dart PDF import: counts pages from the raw file, extracts any
  /// embedded JPEG images and any text from (Flate-decoded) content
  /// streams. Never claims pages were rendered.
  Future<PdfImportResult> importPdfFallback(
    File source,
    String boardId, {
    String? reason,
  }) async {
    final bytes = await source.readAsBytes();
    final pageCount = countPdfPages(bytes);
    final jpegs = extractEmbeddedJpegs(bytes);
    final pageTexts = extractPdfText(bytes);
    final dir = await _assetsDir(boardId);
    final pages = <ImageElement>[];
    for (var i = 0; i < jpegs.length; i++) {
      final fileName = 'pdf_img_${_uuid.v4()}.jpg';
      await File('${dir.path}/$fileName')
          .writeAsBytes(jpegs[i], flush: true);
      final decoded = img.decodeJpg(jpegs[i]);
      final pos = cascadePosition(i);
      final w = (decoded?.width ?? 800).toDouble();
      final h = (decoded?.height ?? 600).toDouble();
      final scale = w > 800 ? 800 / w : 1.0;
      pages.add(
        ImageElement(
          id: _uuid.v4(),
          x: pos.x,
          y: pos.y,
          width: w * scale,
          height: h * scale,
          imagePath: _relativeAssetPath(fileName),
          originalName:
              '${source.uri.pathSegments.last} (embedded image ${i + 1})',
        ),
      );
    }
    final textElements = <TextElement>[];
    var top = 80.0;
    for (final pageText in pageTexts) {
      if (pageText.trim().isEmpty) continue;
      for (final el in importTextContent(pageText, boardId, y: top)) {
        textElements.add(el);
      }
      top += 420;
    }
    final parts = <String>[
      'PDF pages are not rendered to images on this build (no PDF '
          'renderer is available)',
    ];
    if (jpegs.isNotEmpty) {
      parts.add('${jpegs.length} embedded image(s) extracted');
    }
    if (textElements.isNotEmpty) {
      parts.add('text extracted from ${pageTexts.length} page(s)');
    }
    if (jpegs.isEmpty && textElements.isEmpty) {
      parts.add('no embedded images or extractable text were found');
    }
    parts.add('page count detected: $pageCount.');
    if (reason != null) parts.add('($reason)');
    return PdfImportResult(
      pageCount: pageCount,
      pages: pages,
      rendered: false,
      textElements: textElements,
      note: '${parts.join(', ')}.',
    );
  }

  /// Counts `/Type /Page` objects (not `/Pages`) in raw PDF bytes.
  static int countPdfPages(Uint8List bytes) {
    final text = latin1.decode(bytes, allowInvalid: true);
    return RegExp(r'/Type\s*/Page[^s]').allMatches(text).length;
  }

  /// Extracts text from a PDF's content streams: finds `stream…endstream`
  /// blocks, Flate-decodes them when possible, and collects the literal
  /// strings shown by `Tj` / `TJ` operators. Returns one entry per
  /// content stream that contained text (streams are in document order,
  /// which usually matches page order). Text encoded with custom font
  /// encodings may come back garbled or empty — callers must not treat
  /// an empty result as "the PDF has no text".
  static List<String> extractPdfText(Uint8List bytes) {
    final results = <String>[];
    // latin1 is 1 byte per char, so string offsets == byte offsets.
    final raw = latin1.decode(bytes, allowInvalid: true);
    final streamRe = RegExp(r'stream\r?\n(.*?)endstream', dotAll: true);
    for (final match in streamRe.allMatches(raw)) {
      var body = bytes.sublist(
        match.start + 'stream'.length,
        match.end - 'endstream'.length,
      );
      while (body.isNotEmpty && (body.first == 0x0A || body.first == 0x0D)) {
        body = body.sublist(1);
      }
      while (body.isNotEmpty &&
          (body.last == 0x0A || body.last == 0x0D || body.last == 0x20)) {
        body = body.sublist(0, body.length - 1);
      }
      Uint8List decoded;
      try {
        decoded = Uint8List.fromList(const ZLibDecoder().decodeBytes(body));
      } catch (_) {
        decoded = body; // Uncompressed stream: read it as-is.
      }
      final text = latin1.decode(decoded, allowInvalid: true);
      final strings = _pdfLiteralStringsShown(text);
      if (strings.isNotEmpty) {
        results.add(strings.join(' ').replaceAll(RegExp(r' {2,}'), ' '));
      }
    }
    return results;
  }

  /// Scans PDF content-stream text for literal strings `(...)` that are
  /// shown by a `Tj`, `TJ`, `'` or `"` operator, honouring `\(` / `\)` /
  /// `\\` escapes and nested parentheses.
  static List<String> _pdfLiteralStringsShown(String text) {
    final shown = <String>[];
    var i = 0;
    while (i < text.length) {
      if (text[i] != '(') {
        i++;
        continue;
      }
      final buf = StringBuffer();
      var depth = 1;
      i++;
      var closed = false;
      while (i < text.length && depth > 0) {
        final c = text[i];
        if (c == '\\' && i + 1 < text.length) {
          final next = text[i + 1];
          switch (next) {
            case 'n':
              buf.write('\n');
            case 'r':
              buf.write('\r');
            case 't':
              buf.write('\t');
            case '(':
              buf.write('(');
            case ')':
              buf.write(')');
            case '\\':
              buf.write(r'\');
            default:
              buf.write(next);
          }
          i += 2;
          continue;
        }
        if (c == '(') depth++;
        if (c == ')') {
          depth--;
          if (depth == 0) {
            closed = true;
            i++;
            break;
          }
        }
        if (depth > 0) buf.write(c);
        i++;
      }
      if (!closed) break;
      // What follows the string? Only keep it when a show-text operator
      // follows (possibly after whitespace / a closing bracket).
      final rest = text.substring(i);
      if (RegExp("^\\s*(\\]?\\s*(Tj|TJ)|TJ|'|\")").hasMatch(rest)) {
        final s = buf.toString();
        if (s.trim().isNotEmpty) shown.add(s);
      }
    }
    return shown;
  }
  static List<Uint8List> extractEmbeddedJpegs(Uint8List bytes) {
    final result = <Uint8List>[];
    var i = 0;
    while (i < bytes.length - 1) {
      if (bytes[i] == 0xFF && bytes[i + 1] == 0xD8) {
        var j = i + 2;
        var end = -1;
        while (j < bytes.length - 1) {
          if (bytes[j] == 0xFF && bytes[j + 1] == 0xD9) {
            end = j + 2;
            break;
          }
          j++;
        }
        if (end > 0 && end - i > 1024) {
          result.add(bytes.sublist(i, end));
          i = end;
        } else {
          i += 2;
        }
      } else {
        i++;
      }
    }
    return result;
  }

  // --- Text ----------------------------------------------------------------

  /// Imports a .txt / .md file as editable [TextElement]s, chunking long
  /// text across several elements (stacked vertically).
  Future<List<TextElement>> importTextFile(
    File source,
    String boardId, {
    double x = 80,
    double y = 80,
  }) async {
    if (!await source.exists()) {
      throw ImportException('Text file not found: ${source.path}');
    }
    final content = await source.readAsString();
    return importTextContent(content, boardId, x: x, y: y);
  }

  /// Pure chunking logic (also used by Office import): splits [content]
  /// into [TextElement]s of at most [maxChars] characters, breaking at
  /// paragraph boundaries where possible.
  List<TextElement> importTextContent(
    String content,
    String boardId, {
    double x = 80,
    double y = 80,
    int maxChars = 2000,
    double width = 900,
  }) {
    final chunks = chunkText(content, maxChars: maxChars);
    if (chunks.isEmpty) {
      throw ImportException('The text file is empty.');
    }
    final elements = <TextElement>[];
    var top = y;
    for (final chunk in chunks) {
      final lines = '\n'.allMatches(chunk).length + 1;
      final height = (lines * 30.0 + 16).clamp(60.0, 1400.0);
      elements.add(
        TextElement(
          id: _uuid.v4(),
          x: x,
          y: top,
          width: width,
          height: height,
          text: chunk,
          fontSize: 22,
        ),
      );
      top += height + 24;
    }
    return elements;
  }

  /// Splits text into chunks of at most [maxChars], preferring paragraph
  /// boundaries, then line boundaries, then a hard cut.
  static List<String> chunkText(String content, {int maxChars = 2000}) {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return const [];
    if (trimmed.length <= maxChars) return [trimmed];
    final chunks = <String>[];
    var rest = trimmed;
    while (rest.length > maxChars) {
      var cut = rest.lastIndexOf('\n\n', maxChars);
      if (cut < maxChars ~/ 3) cut = rest.lastIndexOf('\n', maxChars);
      if (cut < maxChars ~/ 3) cut = maxChars;
      chunks.add(rest.substring(0, cut).trim());
      rest = rest.substring(cut).trim();
    }
    if (rest.isNotEmpty) chunks.add(rest);
    return chunks;
  }

  // --- Office (docx / pptx / xlsx) -----------------------------------------

  /// Extracts real text from a .docx via archive + XML
  /// (`word/document.xml` paragraphs) and places it as editable text.
  Future<OfficeImportResult> importDocx(File source, String boardId) async {
    final bytes = await source.readAsBytes();
    final paragraphs = extractDocxParagraphs(bytes);
    if (paragraphs.isEmpty) {
      throw ImportException('No text found in this .docx file.');
    }
    final joined = paragraphs.join('\n\n');
    final elements = importTextContent(joined, boardId);
    return OfficeImportResult(
      kind: 'docx',
      sections: 1,
      textRunCount: paragraphs.length,
      elements: elements,
      summary: '1 document, ${paragraphs.length} paragraphs',
    );
  }

  /// Extracts text from a .pptx: one editable [TextElement] per slide.
  Future<OfficeImportResult> importPptx(File source, String boardId) async {
    final bytes = await source.readAsBytes();
    final slides = extractPptxSlides(bytes);
    if (slides.isEmpty) {
      throw ImportException('No slides with text found in this .pptx file.');
    }
    final runCount = slides.fold<int>(0, (sum, s) => sum + s.length);
    final elements = <TextElement>[];
    var top = 80.0;
    for (var i = 0; i < slides.length; i++) {
      final text = slides[i].join('\n');
      if (text.trim().isEmpty) continue;
      for (final el in importTextContent(text, boardId, y: top)) {
        elements.add(el);
      }
      top += 420;
    }
    return OfficeImportResult(
      kind: 'pptx',
      sections: slides.length,
      textRunCount: runCount,
      elements: elements,
      summary: '${slides.length} slides, $runCount text runs',
    );
  }

  /// Extracts text from a .xlsx: one editable [TextElement] per sheet.
  Future<OfficeImportResult> importXlsx(File source, String boardId) async {
    final bytes = await source.readAsBytes();
    final sheets = extractXlsxSheets(bytes);
    if (sheets.isEmpty) {
      throw ImportException('No sheets with text found in this .xlsx file.');
    }
    final cellCount =
        sheets.fold<int>(0, (sum, s) => sum + s.rows.length);
    final elements = <TextElement>[];
    var top = 80.0;
    for (final sheet in sheets) {
      final text = sheet.rows.join('\n');
      if (text.trim().isEmpty) continue;
      for (final el in importTextContent(text, boardId, y: top)) {
        elements.add(el);
      }
      top += 420;
    }
    return OfficeImportResult(
      kind: 'xlsx',
      sections: sheets.length,
      textRunCount: cellCount,
      elements: elements,
      summary: '${sheets.length} sheets, $cellCount rows',
    );
  }

  /// Pure extraction: paragraph texts from a docx byte stream.
  static List<String> extractDocxParagraphs(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final docFile = _findArchiveFile(archive, 'word/document.xml');
    if (docFile == null) return const [];
    final xmlDoc = XmlDocument.parse(utf8.decode(docFile.content as List<int>));
    final paragraphs = <String>[];
    for (final p in xmlDoc.findAllElements('w:p')) {
      final text = p
          .findAllElements('w:t')
          .map((t) => t.innerText)
          .join();
      if (text.trim().isNotEmpty) paragraphs.add(text);
    }
    return paragraphs;
  }

  /// Pure extraction: one list of text runs per slide, in slide order.
  static List<List<String>> extractPptxSlides(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final slideFiles = archive.files
        .where((f) => f.name.startsWith('ppt/slides/slide') && f.name.endsWith('.xml'))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final slides = <List<String>>[];
    for (final file in slideFiles) {
      final xmlDoc = XmlDocument.parse(utf8.decode(file.content as List<int>));
      final runs = xmlDoc
          .findAllElements('a:t')
          .map((t) => t.innerText)
          .where((t) => t.isNotEmpty)
          .toList();
      slides.add(runs);
    }
    return slides;
  }

  /// One sheet's rows (cells joined with tabs).
  static List<({String name, List<String> rows})> extractXlsxSheets(
    Uint8List bytes,
  ) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final sharedStrings = <String>[];
    final ssFile = _findArchiveFile(archive, 'xl/sharedStrings.xml');
    if (ssFile != null) {
      final xmlDoc = XmlDocument.parse(utf8.decode(ssFile.content as List<int>));
      for (final si in xmlDoc.findAllElements('si')) {
        sharedStrings.add(
          si.findAllElements('t').map((t) => t.innerText).join(),
        );
      }
    }
    final sheetFiles = archive.files
        .where((f) => f.name.startsWith('xl/worksheets/sheet') && f.name.endsWith('.xml'))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final sheets = <({String name, List<String> rows})>[];
    for (var s = 0; s < sheetFiles.length; s++) {
      final file = sheetFiles[s];
      final xmlDoc = XmlDocument.parse(utf8.decode(file.content as List<int>));
      final rows = <String>[];
      for (final row in xmlDoc.findAllElements('row')) {
        final cells = <String>[];
        for (final c in row.findAllElements('c')) {
          final type = c.getAttribute('t');
          final v = c.findElements('v').firstOrNull?.innerText ?? '';
          if (v.isEmpty) {
            final inline = c.findAllElements('t').map((t) => t.innerText).join();
            cells.add(inline);
          } else if (type == 's') {
            final index = int.tryParse(v) ?? -1;
            cells.add(
              index >= 0 && index < sharedStrings.length
                  ? sharedStrings[index]
                  : v,
            );
          } else {
            cells.add(v);
          }
        }
        final line = cells.join('\t').trimRight();
        if (line.isNotEmpty) rows.add(line);
      }
      sheets.add((name: 'Sheet ${s + 1}', rows: rows));
    }
    return sheets;
  }

  static ArchiveFile? _findArchiveFile(Archive archive, String name) {
    for (final file in archive.files) {
      if (file.name == name) return file;
    }
    return null;
  }

  // --- SVG -----------------------------------------------------------------

  /// Stores the SVG file in the board assets and returns a [CustomElement]
  /// of type 'svg' with `data: {'path': 'assets/…', 'originalName': …}`.
  /// Rendered on the canvas by `buildImportElementWidget` (see
  /// lib/features/import/import_render.dart).
  Future<CustomElement> importSvg(File source, String boardId) async {
    if (!await source.exists()) {
      throw ImportException('SVG file not found: ${source.path}');
    }
    final content = await source.readAsString();
    if (!content.contains('<svg')) {
      throw ImportException('Not an SVG file: ${source.uri.pathSegments.last}');
    }
    final dir = await _assetsDir(boardId);
    final fileName = await _uniqueName(dir, source.uri.pathSegments.last);
    await File('${dir.path}/$fileName')
        .writeAsString(content, flush: true);
    var width = 400.0;
    var height = 300.0;
    try {
      final xmlDoc = XmlDocument.parse(content);
      final svg = xmlDoc.findAllElements('svg').first;
      final w = double.tryParse(
        (svg.getAttribute('width') ?? '').replaceAll(RegExp(r'[^0-9.]'), ''),
      );
      final h = double.tryParse(
        (svg.getAttribute('height') ?? '').replaceAll(RegExp(r'[^0-9.]'), ''),
      );
      final viewBox = svg.getAttribute('viewBox')?.split(RegExp(r'[\s,]+'));
      if (w != null && h != null && w > 0 && h > 0) {
        width = w;
        height = h;
      } else if (viewBox != null && viewBox.length == 4) {
        final vw = double.tryParse(viewBox[2]) ?? 0;
        final vh = double.tryParse(viewBox[3]) ?? 0;
        if (vw > 0 && vh > 0) {
          width = vw;
          height = vh;
        }
      }
    } catch (_) {
      // Keep the default size; the SVG still renders.
    }
    final scale = width > 800 ? 800 / width : 1.0;
    return CustomElement(
      id: _uuid.v4(),
      type: 'svg',
      x: 80,
      y: 80,
      width: width * scale,
      height: height * scale,
      data: {
        'path': _relativeAssetPath(fileName),
        'originalName': source.uri.pathSegments.last,
      },
    );
  }

  // --- Screenshot ----------------------------------------------------------

  /// Captures the live board (the widget wrapped in
  /// `Screenshot(controller: importScreenshotController)`) as PNG bytes.
  /// Throws [ImportException] when the board is not wrapped yet.
  Future<Uint8List> captureBoardScreenshot({double pixelRatio = 2}) async {
    final bytes = await importScreenshotController.capture(
      pixelRatio: pixelRatio,
    );
    if (bytes == null) {
      throw ImportException(
        'Screenshot capture returned nothing. The board view must be '
        'wrapped in Screenshot(controller: importScreenshotController).',
      );
    }
    return bytes;
  }

  /// Stores screenshot PNG bytes as an [ImageElement] for annotation.
  Future<ImageElement> importScreenshotBytes(
    Uint8List pngBytes,
    String boardId, {
    double x = 80,
    double y = 80,
  }) async {
    final decoded = img.decodeImage(pngBytes);
    final dir = await _assetsDir(boardId);
    final fileName = 'screenshot_${DateTime.now().millisecondsSinceEpoch}.png';
    await File('${dir.path}/$fileName')
        .writeAsBytes(pngBytes, flush: true);
    final w = (decoded?.width ?? 1200).toDouble();
    final h = (decoded?.height ?? 800).toDouble();
    final scale = w > 1000 ? 1000 / w : 1.0;
    return ImageElement(
      id: _uuid.v4(),
      x: x,
      y: y,
      width: w * scale,
      height: h * scale,
      imagePath: _relativeAssetPath(fileName),
      originalName: 'Screenshot',
    );
  }

  /// Captures the live board and stores it as an [ImageElement].
  Future<ImageElement> importScreenshot(
    String boardId, {
    double pixelRatio = 2,
  }) async {
    final bytes = await captureBoardScreenshot(pixelRatio: pixelRatio);
    return importScreenshotBytes(bytes, boardId);
  }

  // --- Dispatcher ----------------------------------------------------------

  /// Imports one picked file by extension. Returns the elements to insert
  /// plus a human-readable summary for the import sheet.
  Future<ImportOutcome> importFile(File file, String boardId) async {
    final ext = file.path.split('.').last.toLowerCase();
    switch (ext) {
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'webp':
      case 'gif':
      case 'bmp':
        final el = await importImageFile(file, boardId);
        return ImportOutcome(
          elements: [el],
          summary: 'Image: ${file.uri.pathSegments.last}',
        );
      case 'pdf':
        final pdf = await importPdf(file, boardId);
        return ImportOutcome(
          elements: [...pdf.pages, ...pdf.textElements],
          pdf: pdf,
          summary: pdf.rendered
              ? 'PDF: ${pdf.pageCount} pages rendered'
              : 'PDF: ${pdf.pageCount} pages detected '
                  '(${pdf.pages.length} embedded image(s), '
                  '${pdf.textElements.length} text block(s)) — pages are '
                  'not rendered to images on this build',
        );
      case 'docx':
        final office = await importDocx(file, boardId);
        return ImportOutcome(
          elements: office.elements,
          office: office,
          summary: 'DOCX: ${office.summary}',
        );
      case 'pptx':
        final office = await importPptx(file, boardId);
        return ImportOutcome(
          elements: office.elements,
          office: office,
          summary: 'PPTX: ${office.summary}',
        );
      case 'xlsx':
        final office = await importXlsx(file, boardId);
        return ImportOutcome(
          elements: office.elements,
          office: office,
          summary: 'XLSX: ${office.summary}',
        );
      case 'txt':
      case 'md':
        final elements = await importTextFile(file, boardId);
        return ImportOutcome(
          elements: elements,
          summary:
              'Text: ${file.uri.pathSegments.last} (${elements.length} blocks)',
        );
      case 'svg':
        final el = await importSvg(file, boardId);
        return ImportOutcome(
          elements: [el],
          summary: 'SVG: ${file.uri.pathSegments.last}',
        );
      default:
        throw ImportException('Unsupported file type: .$ext');
    }
  }
}
