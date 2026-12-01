import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/core/services/board_store.dart';
import 'package:smartboard_ai/core/services/import_service.dart';
import 'package:smartboard_ai/features/board/board_controller.dart';
import 'package:smartboard_ai/features/import/image_tools.dart';

// --- Synthetic Office files (built in-test with archive + XML) -----------

Uint8List _buildDocx(List<String> paragraphs) {
  final body = paragraphs
      .map((p) => '<w:p><w:r><w:t>$p</w:t></w:r></w:p>')
      .join();
  const ns = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  final xml = '<w:document xmlns:w="$ns"><w:body>$body</w:body></w:document>';
  final archive = Archive()
    ..addFile(
      ArchiveFile('word/document.xml', xml.length, utf8.encode(xml)),
    );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _buildPptx(List<List<String>> slides) {
  const aNs = 'http://schemas.openxmlformats.org/drawingml/2006/main';
  const pNs = 'http://schemas.openxmlformats.org/presentationml/2006/main';
  final archive = Archive();
  for (var i = 0; i < slides.length; i++) {
    final runs = slides[i]
        .map((t) => '<a:p><a:r><a:t>$t</a:t></a:r></a:p>')
        .join();
    final xml =
        '<p:sld xmlns:a="$aNs" xmlns:p="$pNs"><p:cSld><p:spTree>'
        '<p:sp><p:txBody>$runs</p:txBody></p:sp>'
        '</p:spTree></p:cSld></p:sld>';
    archive.addFile(
      ArchiveFile('ppt/slides/slide${i + 1}.xml', xml.length, utf8.encode(xml)),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _buildXlsx(List<String> shared, List<List<String>> rows) {
  const ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  final ss = '<sst xmlns="$ns" count="${shared.length}" uniqueCount="${shared.length}">'
      '${shared.map((s) => '<si><t>$s</t></si>').join()}</sst>';
  final rowsXml = rows
      .map((row) => '<row>${row.map((c) => '<c t="s"><v>$c</v></c>').join()}</row>')
      .join();
  final sheet = '<worksheet xmlns="$ns"><sheetData>$rowsXml</sheetData></worksheet>';
  final archive = Archive()
    ..addFile(
      ArchiveFile('xl/sharedStrings.xml', ss.length, utf8.encode(ss)),
    )
    ..addFile(
      ArchiveFile('xl/worksheets/sheet1.xml', sheet.length, utf8.encode(sheet)),
    );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<Uint8List> _buildPdfBytes() async {
  final pdf = pw.Document();
  pdf.addPage(pw.Page(build: (context) => pw.Center(child: pw.Text('Hello PDF'))));
  pdf.addPage(pw.Page(build: (context) => pw.Center(child: pw.Text('Page two'))));
  return pdf.save();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late BoardStore store;
  late ImportService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('smartboard_import_test_');
    store = BoardStore(documentsDir: tempDir);
    service = ImportService(store: store);
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<File> writeSource(String name, List<int> bytes) async {
    final dir = Directory('${tempDir.path}/sources')..createSync(recursive: true);
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  group('Office text extraction (synthetic files)', () {
    test('docx: paragraphs from word/document.xml', () {
      final bytes = _buildDocx(['First paragraph', 'Second paragraph']);
      final paras = ImportService.extractDocxParagraphs(bytes);
      expect(paras, ['First paragraph', 'Second paragraph']);
    });

    test('docx: empty paragraphs are skipped', () {
      final bytes = _buildDocx(['Hello', '', 'World']);
      expect(ImportService.extractDocxParagraphs(bytes), ['Hello', 'World']);
    });

    test('pptx: one run list per slide, in order', () {
      final bytes = _buildPptx([
        ['Slide one title', 'body text'],
        ['Slide two title'],
      ]);
      final slides = ImportService.extractPptxSlides(bytes);
      expect(slides.length, 2);
      expect(slides[0], ['Slide one title', 'body text']);
      expect(slides[1], ['Slide two title']);
    });

    test('xlsx: shared strings resolved per row', () {
      final bytes = _buildXlsx(
        ['Name', 'Age', 'Mounib', '30'],
        [
          ['0', '1'],
          ['2', '3'],
        ],
      );
      final sheets = ImportService.extractXlsxSheets(bytes);
      expect(sheets.length, 1);
      expect(sheets[0].rows, ['Name\tAge', 'Mounib\t30']);
    });
  });

  group('Office import into board elements', () {
    test('importDocx reports counts and returns editable text', () async {
      final file = await writeSource(
        'doc.docx',
        _buildDocx(['Alpha', 'Beta', 'Gamma']),
      );
      final result = await service.importDocx(file, 'b1');
      expect(result.kind, 'docx');
      expect(result.sections, 1);
      expect(result.textRunCount, 3);
      expect(result.summary, contains('3 paragraphs'));
      expect(result.elements, isNotEmpty);
      expect(result.elements.first, isA<TextElement>());
      expect(result.elements.first.text, contains('Alpha'));
    });

    test('importPptx: one text element per slide', () async {
      final file = await writeSource(
        'deck.pptx',
        _buildPptx([
          ['Title A', 'Body A'],
          ['Title B'],
        ]),
      );
      final result = await service.importPptx(file, 'b1');
      expect(result.kind, 'pptx');
      expect(result.sections, 2);
      expect(result.textRunCount, 3);
      expect(result.summary, '2 slides, 3 text runs');
      expect(result.elements.length, 2);
      expect(result.elements[1].text, contains('Title B'));
    });

    test('importXlsx: one text element per sheet', () async {
      final file = await writeSource(
        'data.xlsx',
        _buildXlsx(['A', 'B'], [
          ['0', '1'],
        ]),
      );
      final result = await service.importXlsx(file, 'b1');
      expect(result.kind, 'xlsx');
      expect(result.sections, 1);
      expect(result.summary, contains('1 sheets'));
      expect(result.elements.first.text, contains('A'));
    });

    test('importDocx throws honestly on a docx with no text', () async {
      final file = await writeSource('empty.docx', _buildDocx([]));
      expect(
        () => service.importDocx(file, 'b1'),
        throwsA(isA<ImportException>()),
      );
    });
  });

  group('Text chunking', () {
    test('short text stays one element', () {
      final els = service.importTextContent('Hello world', 'b1');
      expect(els.length, 1);
      expect(els.first.text, 'Hello world');
    });

    test('long text chunks at paragraph boundaries', () {
      final content = List.generate(
        30,
        (i) => 'Paragraph $i. ' * 20,
      ).join('\n\n');
      final chunks = ImportService.chunkText(content, maxChars: 500);
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(500));
      }
      expect(chunks.join('\n\n'), contains('Paragraph 29'));
      final els = service.importTextContent(content, 'b1', maxChars: 500);
      expect(els.length, chunks.length);
      // Stacked vertically, no overlap.
      for (var i = 1; i < els.length; i++) {
        expect(els[i].y, greaterThan(els[i - 1].y));
      }
    });

    test('empty text throws', () {
      expect(
        () => service.importTextContent('   ', 'b1'),
        throwsA(isA<ImportException>()),
      );
    });
  });

  group('Image import', () {
    test('copies into assets and preserves small images byte-for-byte', () async {
      final image = img.Image(width: 100, height: 50);
      final bytes = img.encodePng(image);
      final file = await writeSource('pic.png', bytes);
      final el = await service.importImageFile(file, 'b1');
      expect(el, isA<ImageElement>());
      expect(el.width, 100);
      expect(el.height, 50);
      final stored = File('${tempDir.path}/boards/b1/${el.imagePath}');
      expect(await stored.exists(), isTrue);
      expect(await stored.readAsBytes(), bytes);
    });

    test('downscales images larger than 4096px', () async {
      final image = img.Image(width: 5000, height: 100);
      final file = await writeSource('wide.png', img.encodePng(image));
      final el = await service.importImageFile(file, 'b1');
      final stored = File('${tempDir.path}/boards/b1/${el.imagePath}');
      final decoded = img.decodeImage(await stored.readAsBytes())!;
      expect(decoded.width, 4096);
      expect(el.width, lessThanOrEqualTo(800));
    });

    test('batch import cascades positions', () async {
      final files = <File>[];
      for (var i = 0; i < 3; i++) {
        files.add(await writeSource(
          'img$i.png',
          img.encodePng(img.Image(width: 10, height: 10)),
        ));
      }
      final els = await service.importImageFiles(files, 'b1');
      expect(els.length, 3);
      expect(els[1].x, greaterThan(els[0].x));
      expect(els[2].x, greaterThan(els[1].x));
    });

    test('unreadable image throws ImportException', () async {
      final file = await writeSource('bad.png', utf8.encode('not an image'));
      expect(
        () => service.importImageFile(file, 'b1'),
        throwsA(isA<ImportException>()),
      );
    });
  });

  group('SVG import', () {
    test('stores the file and returns a svg CustomElement', () async {
      const svg =
          '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100"><rect width="200" height="100" fill="red"/></svg>';
      final file = await writeSource('shape.svg', utf8.encode(svg));
      final el = await service.importSvg(file, 'b1');
      expect(el.type, 'svg');
      expect(el.width, 200);
      expect(el.height, 100);
      expect(el.data['path'], 'assets/shape.svg');
      expect(
        await File('${tempDir.path}/boards/b1/${el.data['path']}').exists(),
        isTrue,
      );
    });

    test('non-SVG content throws', () async {
      final file = await writeSource('fake.svg', utf8.encode('<html></html>'));
      expect(
        () => service.importSvg(file, 'b1'),
        throwsA(isA<ImportException>()),
      );
    });
  });

  group('PDF fallback (pure Dart, no native renderer)', () {
    test('counts pages in a real generated PDF', () async {
      final bytes = await _buildPdfBytes();
      expect(ImportService.countPdfPages(bytes), 2);
    });

    test('importPdf fallback reports rendered=false with page count', () async {
      final file = await writeSource('doc.pdf', await _buildPdfBytes());
      final result = await service.importPdf(file, 'b1');
      expect(result.rendered, isFalse);
      expect(result.pageCount, 2);
      expect(result.note, isNotNull);
      expect(result.note, contains('2'));
      // Text is extracted from the content streams as editable text.
      expect(result.textElements, isNotEmpty);
      expect(
        result.textElements.map((e) => e.text).join(' '),
        contains('Hello PDF'),
      );
    });

    test('extractPdfText reads Tj strings from a generated PDF', () async {
      final bytes = await _buildPdfBytes();
      final texts = ImportService.extractPdfText(bytes);
      expect(texts.join(' '), contains('Hello PDF'));
      expect(texts.join(' '), contains('Page two'));
    });

    test('embedded JPEG extraction finds SOI..EOI ranges', () {
      final jpeg = Uint8List.fromList([
        0xFF, 0xD8, ...List.filled(2000, 0x41), 0xFF, 0xD9,
      ]);
      final found = ImportService.extractEmbeddedJpegs(jpeg);
      expect(found.length, 1);
      expect(found.first.length, jpeg.length);
    });
  });

  group('Non-destructive annotation', () {
    test('deleting strokes drawn on an imported image leaves the image', () {
      final controller = BoardController();
      final doc = BoardDocument(
        id: 'b1',
        title: 'Test',
        pages: [BoardPage(id: 'p1', title: 'Page 1')],
      );
      controller.openBoard(doc);
      final image = ImageElement(
        id: 'img1',
        x: 0,
        y: 0,
        width: 400,
        height: 300,
        imagePath: 'assets/pic.png',
      );
      final stroke = StrokeElement(
        id: 'stroke1',
        points: const [Offset(10, 10), Offset(100, 100)],
        color: const Color(0xFFFF0000),
      );
      controller.addElement(image);
      controller.addElement(stroke);
      expect(controller.elements.length, 2);
      // Erase only the annotation.
      controller.removeElements(['stroke1']);
      expect(controller.elements.length, 1);
      expect(controller.elements.first, isA<ImageElement>());
      expect((controller.elements.first as ImageElement).imagePath,
          'assets/pic.png');
    });
  });

  group('Image crop', () {
    test('centre-crops to 1:1 and rewrites the file', () async {
      final file = await writeSource(
        'crop.png',
        img.encodePng(img.Image(width: 200, height: 100)),
      );
      final result = await cropImageFile(file, aspectRatio: 1);
      expect(result, isNotNull);
      expect(result!.width, 100);
      expect(result.height, 100);
      final decoded = img.decodeImage(await file.readAsBytes())!;
      expect(decoded.width, 100);
      expect(decoded.height, 100);
    });
  });
}
