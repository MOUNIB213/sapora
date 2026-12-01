import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/core/services/board_store.dart';
import 'package:smartboard_ai/core/services/export_service.dart';
import 'package:smartboard_ai/core/services/pdf_service.dart';

BoardDocument _sampleDoc() {
  return BoardDocument(
    id: 'b1',
    title: 'Export Test',
    pages: [
      BoardPage(
        id: 'p1',
        title: 'Page 1',
        background: BackgroundType.grid,
        elements: [
          StrokeElement(
            id: 's1',
            points: const [Offset(10, 10), Offset(200, 10), Offset(200, 200)],
            color: const Color(0xFF000000),
            strokeWidth: 3,
          ),
          ShapeElement(
            id: 'sh1',
            x: 300,
            y: 100,
            width: 200,
            height: 150,
            shapeKind: 'rect',
            strokeColor: 0xFF0000FF,
            filled: true,
            fillColor: 0x330000FF,
          ),
          TextElement(
            id: 't1',
            x: 100,
            y: 400,
            width: 600,
            height: 60,
            text: 'Hello export',
            fontSize: 24,
          ),
        ],
      ),
      BoardPage(
        id: 'p2',
        title: 'Page 2',
        elements: [
          TextElement(
            id: 't2',
            x: 50,
            y: 50,
            width: 400,
            height: 40,
            text: 'Second page',
            fontSize: 20,
          ),
        ],
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late BoardStore store;
  late ExportService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('smartboard_export_test_');
    // getTemporaryDirectory() (used by exportBoardFile / backup output).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async {
        switch (call.method) {
          case 'getApplicationDocumentsDirectory':
          case 'getTemporaryDirectory':
            return tempDir.path;
          default:
            return null;
        }
      },
    );
    store = BoardStore(documentsDir: tempDir);
    service = ExportService(store: store);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('PDF export', () {
    test('produces a valid PDF with one page per board page', () async {
      final doc = _sampleDoc();
      final bytes = await PdfService().renderPdf(
        doc,
        doc.pages,
        null,
        const PdfExportOptions(),
      );
      final text = latin1.decode(bytes);
      expect(text.startsWith('%PDF'), isTrue);
      expect(text.trimRight().endsWith('%%EOF'), isTrue);
      // One /Type /Page object per board page (note: /Pages is the tree).
      final pageCount =
          RegExp(r'/Type\s*/Page[^s]').allMatches(text).length;
      expect(pageCount, 2);
      expect(bytes.length, greaterThan(1000));
    });

    test('exportBoard pdf writes a file and reports the page count', () async {
      final doc = _sampleDoc();
      await store.saveBoard(doc);
      final result = await service.exportBoard(
        doc,
        const ExportOptions(format: ExportFormat.pdf),
        outputDir: tempDir,
      );
      expect(result.format, ExportFormat.pdf);
      expect(result.pageCount, 1); // current page scope by default
      expect(await result.file.exists(), isTrue);
      expect(result.file.path.endsWith('.pdf'), isTrue);
    });

    test('all-pages scope exports every page', () async {
      final doc = _sampleDoc();
      final result = await service.exportBoard(
        doc,
        const ExportOptions(
          format: ExportFormat.pdf,
          scope: ExportScope.allPages,
        ),
        outputDir: tempDir,
      );
      expect(result.pageCount, 2);
      final text = latin1.decode(await result.file.readAsBytes());
      expect(RegExp(r'/Type\s*/Page[^s]').allMatches(text).length, 2);
    });
  });

  group('Raster export (offscreen repaint)', () {
    test('PNG bytes start with the PNG signature', () async {
      final doc = _sampleDoc();
      final bytes = await service.renderPageToImageBytes(
        doc.pages[0],
        null,
        format: ExportFormat.png,
        pixelRatio: 1,
      );
      expect(bytes.sublist(0, 8),
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final decoded = img.decodeImage(bytes)!;
      expect(decoded.width, 2400);
      expect(decoded.height, 1600);
    });

    test('JPG bytes start with the JPEG SOI marker', () async {
      final doc = _sampleDoc();
      final bytes = await service.renderPageToImageBytes(
        doc.pages[0],
        null,
        format: ExportFormat.jpg,
        pixelRatio: 1,
      );
      expect(bytes[0], 0xFF);
      expect(bytes[1], 0xD8);
    });

    test('pngBytesToJpg converts a PNG to JPEG', () {
      final png = Uint8List.fromList(
        img.encodePng(img.Image(width: 20, height: 20)),
      );
      final jpg = ExportService.pngBytesToJpg(png);
      expect(jpg[0], 0xFF);
      expect(jpg[1], 0xD8);
    });

    test('exportBoard png writes a file', () async {
      final doc = _sampleDoc();
      final result = await service.exportBoard(
        doc,
        const ExportOptions(format: ExportFormat.png),
        outputDir: tempDir,
      );
      expect(result.file.path.endsWith('.png'), isTrue);
      expect(await result.file.exists(), isTrue);
    });
  });

  group('SVG export', () {
    test('contains <svg>, stroke paths and text', () async {
      final doc = _sampleDoc();
      final svg = await service.buildSvgForPage(doc.pages[0], null);
      expect(svg, contains('<svg'));
      expect(svg, contains('</svg>'));
      expect(svg, contains('<path d="M 10.0 10.0 L 200.0 10.0 L 200.0 200.0"'));
      expect(svg, contains('<text'));
      expect(svg, contains('Hello export'));
      expect(svg, contains('<rect'));
    });

    test('images are embedded as base64 data URIs', () async {
      final boardDir = '${tempDir.path}/boards/b1';
      await Directory('$boardDir/assets').create(recursive: true);
      final png = img.encodePng(img.Image(width: 10, height: 10));
      await File('$boardDir/assets/pic.png').writeAsBytes(png);
      final page = BoardPage(
        id: 'p1',
        title: 'Page 1',
        elements: [
          ImageElement(
            id: 'im1',
            x: 0,
            y: 0,
            width: 100,
            height: 100,
            imagePath: 'assets/pic.png',
          ),
        ],
      );
      final svg = await service.buildSvgForPage(page, boardDir);
      expect(svg, contains('data:image/png;base64,'));
      expect(svg, contains(base64Encode(png)));
    });
  });

  group('PPTX export', () {
    test('builds a real .pptx zip with one slide per page', () async {
      final doc = _sampleDoc();
      final file = await service.exportPptx(
        doc,
        doc.pages,
        null,
        const ExportOptions(),
        tempDir,
      );
      expect(await file.exists(), isTrue);
      final archive =
          ZipDecoder().decodeBytes(await file.readAsBytes());
      final names = archive.files.map((f) => f.name).toList();
      expect(names, contains('[Content_Types].xml'));
      expect(names, contains('ppt/presentation.xml'));
      expect(names, contains('ppt/slides/slide1.xml'));
      expect(names, contains('ppt/slides/slide2.xml'));
      expect(names, contains('ppt/media/image1.png'));
      expect(names, contains('ppt/media/image2.png'));
      // Slide XML references its image.
      final slide1 = archive.files
          .firstWhere((f) => f.name == 'ppt/slides/slide1.xml');
      expect(
        utf8.decode(slide1.content as List<int>),
        contains('r:embed="rId1"'),
      );
      // Embedded media is a real PNG.
      final media = archive.files
          .firstWhere((f) => f.name == 'ppt/media/image1.png');
      final mediaBytes = media.content as List<int>;
      expect(mediaBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });

    test('exportBoard pptx returns the file', () async {
      final doc = _sampleDoc();
      final result = await service.exportBoard(
        doc,
        const ExportOptions(
          format: ExportFormat.pptx,
          scope: ExportScope.allPages,
        ),
        outputDir: tempDir,
      );
      expect(result.pageCount, 2);
      expect(result.file.path.endsWith('.pptx'), isTrue);
    });
  });

  group('.sboard export', () {
    test('exportBoard sboard round-trips through the store', () async {
      final doc = _sampleDoc();
      await store.saveBoard(doc);
      final result = await service.exportBoard(
        doc,
        const ExportOptions(format: ExportFormat.sboard),
      );
      expect(result.file.path.endsWith('.sboard'), isTrue);
      final imported = await store.importBoardFile(result.file);
      expect(imported.title, 'Export Test');
      expect(imported.pages.length, 2);
    });
  });

  group('Backup / restore round-trip', () {
    test('create -> backup -> delete -> restore -> verify', () async {
      final created = await store.createBoard('Backup Me');
      // Add an asset so the round-trip covers assets too.
      final assets = await store.assetsDir(created.id);
      await File('${assets.path}/note.txt')
          .writeAsString('asset content');

      final backup = await service.backupAll(outputDir: tempDir);
      expect(await backup.exists(), isTrue);
      final zip = ZipDecoder().decodeBytes(await backup.readAsBytes());
      final names = zip.files.map((f) => f.name).toList();
      expect(names, contains('manifest.json'));
      expect(names, contains('boards/${created.id}.json'));
      expect(names, contains('boards/${created.id}/assets/note.txt'));

      await store.deleteBoard(created.id);
      expect(await store.loadBoard(created.id), isNull);

      final report = await service.restoreBackup(backup);
      expect(report.imported, contains('Backup Me'));
      expect(report.errors, isEmpty);
      final restored = (await store.listBoards())
          .firstWhere((b) => b.title == 'Backup Me');
      expect(restored.pages.length, 1);
      expect(
        await File(
          '${tempDir.path}/boards/${restored.id}/assets/note.txt',
        ).readAsString(),
        'asset content',
      );
    });

    test('corrupt entries are skipped with a report, not a crash', () async {
      final created = await store.createBoard('Good Board');
      final backup = await service.backupAll(outputDir: tempDir);
      // Corrupt the backup: replace the good board JSON with garbage and
      // add a second garbage board entry.
      final archive = ZipDecoder().decodeBytes(await backup.readAsBytes());
      final rebuilt = Archive();
      for (final file in archive.files) {
        if (file.name == 'boards/${created.id}.json') {
          final garbage = utf8.encode('{ not json');
          rebuilt.addFile(
            ArchiveFile(file.name, garbage.length, garbage),
          );
        } else {
          rebuilt.addFile(file);
        }
      }
      final corruptPath = '${tempDir.path}/corrupt.zip';
      final corruptFile = File(corruptPath)
        ..writeAsBytesSync(ZipEncoder().encode(rebuilt));
      await store.deleteBoard(created.id);

      final report = await service.restoreBackup(corruptFile);
      expect(report.imported, isEmpty);
      expect(report.skipped, contains(created.id));
      expect(report.errors, isNotEmpty);
    });

    test('a non-ZIP file is rejected with a report', () async {
      final file = File('${tempDir.path}/nope.zip')
        ..writeAsStringSync('hello');
      final report = await service.restoreBackup(file);
      expect(report.imported, isEmpty);
      expect(report.errors, isNotEmpty);
    });
  });
}
