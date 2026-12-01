import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/core/services/board_store.dart';

void main() {
  // exportBoardFile uses getTemporaryDirectory(), which needs the test
  // binding and a mocked path_provider channel.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BoardStore', () {
    late Directory tempDir;
    late BoardStore store;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('smartboard_test_');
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
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('save/load round-trip', () async {
      final doc = BoardDocument(
        id: 'b1',
        title: 'لوحة اختبار',
        pages: [
          BoardPage(
            id: 'p1',
            title: 'Page 1',
            background: BackgroundType.lines,
            elements: [
              TextElement(id: 't1', text: 'hello'),
            ],
          ),
        ],
      );
      await store.saveBoard(doc);
      final loaded = await store.loadBoard('b1');
      expect(loaded, isNotNull);
      expect(loaded!.title, 'لوحة اختبار');
      expect(loaded.pages.length, 1);
      expect(loaded.pages.first.background, BackgroundType.lines);
      expect(loaded.pages.first.elements.first, isA<TextElement>());

      // On-disk file is pretty JSON.
      final file = File('${tempDir.path}/boards/b1.json');
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), contains('\n  "title"'));
    });

    test('listBoards / createBoard / deleteBoard', () async {
      expect(await store.listBoards(), isEmpty);
      final created = await store.createBoard(
        'My board',
        template: BoardTemplate.grid,
      );
      expect(created.pages.first.background, BackgroundType.grid);
      final listed = await store.listBoards();
      expect(listed.length, 1);
      expect(listed.first.id, created.id);

      await store.deleteBoard(created.id);
      expect(await store.listBoards(), isEmpty);
      expect(await store.loadBoard(created.id), isNull);
    });

    test('duplicateBoard gets a fresh id and copied title', () async {
      final original = await store.createBoard('Original');
      final copy = await store.duplicateBoard(original.id);
      expect(copy.id, isNot(original.id));
      expect(copy.title, contains('Original'));
      expect(copy.title, contains('copy'));
      expect((await store.listBoards()).length, 2);
    });

    test('export/import round-trip', () async {
      final original = await store.createBoard('Export me');
      final exported = await store.exportBoardFile(original.id);
      expect(exported.path.endsWith('.sboard'), isTrue);
      final imported = await store.importBoardFile(exported);
      expect(imported.id, isNot(original.id));
      expect(imported.title, 'Export me');
      expect((await store.listBoards()).length, 2);
    });

    test('debounced save eventually writes', () async {
      final doc = await store.createBoard('Debounced');
      doc.title = 'Changed';
      store.saveBoardDebounced(doc);
      store.saveBoardDebounced(doc);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final loaded = await store.loadBoard(doc.id);
      expect(loaded!.title, 'Changed');
    });
  });
}
