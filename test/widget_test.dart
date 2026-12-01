import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/core/services/board_store.dart';
import 'package:smartboard_ai/core/services/settings_service.dart';
import 'package:smartboard_ai/core/theme/app_theme.dart';
import 'package:smartboard_ai/features/board/board_screen.dart';
import 'package:smartboard_ai/features/home/home_screen.dart';

/// In-memory BoardStore for widget tests.
///
/// Widget tests run in a fake-async zone where real dart:io async I/O
/// never completes, so the store must answer with plain microtask
/// futures and no file access.
class FakeBoardStore extends BoardStore {
  FakeBoardStore([List<BoardDocument>? docs])
      : _docs = {for (final d in docs ?? []) d.id: d};

  final Map<String, BoardDocument> _docs;

  @override
  Future<List<BoardDocument>> listBoards() async =>
      _docs.values.toList();

  @override
  Future<BoardDocument?> loadBoard(String id) async => _docs[id];

  @override
  Future<Directory> get boardsDir async =>
      Directory('/tmp/smartboard_fake_boards');

  @override
  Future<BoardDocument> createBoard(
    String title, {
    BoardTemplate template = BoardTemplate.blank,
  }) async {
    final doc = BoardDocument(
      id: 'fake-${_docs.length + 1}',
      title: title,
      pages: [BoardPage(id: 'p1', title: 'Page 1')],
    );
    _docs[doc.id] = doc;
    return doc;
  }
}

Widget wrapWithSettings(Widget child) {
  return ChangeNotifierProvider<SettingsService>(
    create: (_) => SettingsService(),
    child: MaterialApp(
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      locale: const Locale('ar'),
      home: child,
    ),
  );
}

void main() {
  testWidgets('HomeScreen renders empty state', (tester) async {
    await tester.pumpWidget(
      wrapWithSettings(HomeScreen(store: FakeBoardStore())),
    );
    await tester.pumpAndSettle();

    expect(find.text('لا توجد لوحات بعد'), findsOneWidget);
    expect(find.text('أنشئ أول لوحة لك وابدأ الرسم والكتابة.'),
        findsOneWidget);
    expect(find.text('لوحة جديدة'), findsWidgets);
  });

  testWidgets('HomeScreen lists an existing board', (tester) async {
    final doc = BoardDocument(
      id: 'b1',
      title: 'لوحة الرياضيات',
      pages: [BoardPage(id: 'p1', title: 'Page 1')],
    );

    await tester.pumpWidget(
      wrapWithSettings(HomeScreen(store: FakeBoardStore([doc]))),
    );
    await tester.pumpAndSettle();

    expect(find.text('لوحة الرياضيات'), findsOneWidget);
    expect(find.text('لا توجد لوحات بعد'), findsNothing);
  });

  testWidgets('BoardScreen renders with a sample board', (tester) async {
    final doc = BoardDocument(
      id: 'b1',
      title: 'لوحة اختبار',
      pages: [
        BoardPage(
          id: 'p1',
          title: 'Page 1',
          background: BackgroundType.grid,
          elements: [
            TextElement(id: 't1', text: 'نص تجريبي', x: 100, y: 100),
            StrokeElement(
              id: 's1',
              points: const [Offset(10, 10), Offset(50, 50)],
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      wrapWithSettings(
        BoardScreen(boardId: 'b1', store: FakeBoardStore([doc])),
      ),
    );
    await tester.pumpAndSettle();

    // Board title in the AppBar, canvas text, and page strip chip.
    expect(find.text('لوحة اختبار'), findsWidgets);
    expect(find.text('نص تجريبي'), findsOneWidget);
    expect(find.text('1 · Page 1'), findsOneWidget);
    // Toolbar tools from the registry.
    expect(find.text('اختيار'), findsOneWidget);
    expect(find.text('قلم'), findsOneWidget);
    // Undo/redo buttons exist (disabled with no history).
    expect(find.byIcon(Icons.undo), findsOneWidget);
    expect(find.byIcon(Icons.redo), findsOneWidget);
  });
}
