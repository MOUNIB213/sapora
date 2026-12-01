/// Phase 7 tests: session recorder ordering + replay timing math,
/// audio element data round-trip, media helpers, lesson binding.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/core/services/board_store.dart';
import 'package:smartboard_ai/core/services/media_service.dart';
import 'package:smartboard_ai/core/services/session_recorder.dart';
import 'package:smartboard_ai/features/board/board_controller.dart';
import 'package:smartboard_ai/features/media/lesson_recorder_binding.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SessionRecorder event ordering', () {
    test('records add/remove/update in insertion order', () {
      final recorder = SessionRecorder(
        boardId: 'b1',
        pageId: 'p1',
        pageTitle: 'Page 1',
      );
      recorder.start();
      final text = TextElement(id: 't1', text: 'hello', x: 10, y: 10);
      recorder.recordAdd(text);
      recorder.recordUpdate(text.copyWith(text: 'hello!'));
      recorder.recordRemove('t1');
      final session = recorder.stop();
      expect(session.events.length, 3);
      expect(session.events[0].kind, SessionEventKind.elementAdded);
      expect(session.events[1].kind, SessionEventKind.elementUpdated);
      expect(session.events[2].kind, SessionEventKind.elementRemoved);
      expect(session.events[2].elementId, 't1');
      // Offsets are non-decreasing.
      for (var i = 1; i < session.events.length; i++) {
        expect(session.events[i].offsetMs,
            greaterThanOrEqualTo(session.events[i - 1].offsetMs));
      }
    });

    test('stroke points are recorded in draw order', () {
      final recorder = SessionRecorder(boardId: 'b1', pageId: 'p1');
      recorder.start();
      const points = [Offset(0, 0), Offset(10, 5), Offset(20, 10)];
      for (final point in points) {
        recorder.recordStrokePoint('s1', point);
      }
      final session = recorder.stop();
      expect(session.events.length, 3);
      expect(
        session.events.map((e) => e.point),
        points,
      );
    });

    test('events are ignored when not recording', () {
      final recorder = SessionRecorder(boardId: 'b1', pageId: 'p1');
      recorder.recordAdd(TextElement(id: 't1', text: 'x'));
      expect(recorder.events, isEmpty);
    });
  });

  group('ReplayTimeline timing math', () {
    late LessonSession session;

    setUp(() {
      session = LessonSession(
        boardId: 'b1',
        pageId: 'p1',
        pageTitle: 'Page 1',
        startedAt: DateTime(2026, 12, 1),
        durationMs: 4000,
        events: [
          SessionEvent(
            kind: SessionEventKind.elementAdded,
            offsetMs: 0,
            elementId: 't1',
            elementJson:
                TextElement(id: 't1', text: 'hi', x: 0, y: 0).toJson(),
          ),
          SessionEvent(
            kind: SessionEventKind.elementAdded,
            offsetMs: 1000,
            elementId: 's1',
            elementJson: StrokeElement(
              id: 's1',
              points: const [Offset(0, 0)],
            ).toJson(),
          ),
          SessionEvent(
            kind: SessionEventKind.strokePoint,
            offsetMs: 2000,
            elementId: 's1',
            point: const Offset(10, 10),
          ),
          SessionEvent(
            kind: SessionEventKind.elementRemoved,
            offsetMs: 3000,
            elementId: 't1',
          ),
        ],
      );
    });

    test('eventsUpTo respects playback position at 1x', () {
      final timeline = ReplayTimeline(session);
      expect(timeline.eventsUpTo(0, 1.0).length, 1);
      expect(timeline.eventsUpTo(1500, 1.0).length, 2);
      expect(timeline.eventsUpTo(4000, 1.0).length, 4);
    });

    test('eventsUpTo at 2x shows events twice as early', () {
      final timeline = ReplayTimeline(session);
      // At 1000ms playback * 2x = 2000ms recorded: 3 events visible.
      expect(timeline.eventsUpTo(1000, 2.0).length, 3);
      // At 0.5x, 2000ms playback = 1000ms recorded: 2 events.
      expect(timeline.eventsUpTo(2000, 0.5).length, 2);
    });

    test('elementsAt rebuilds strokes progressively', () {
      final timeline = ReplayTimeline(session);
      var elements = timeline.elementsAt(1500, 1.0);
      expect(elements.length, 2);
      final stroke = elements.whereType<StrokeElement>().single;
      expect(stroke.points.length, 1);
      elements = timeline.elementsAt(2500, 1.0);
      final grown = elements.whereType<StrokeElement>().single;
      expect(grown.points.length, 2);
      expect(grown.points.last, const Offset(10, 10));
    });

    test('elementsAt applies removals', () {
      final timeline = ReplayTimeline(session);
      final elements = timeline.elementsAt(3500, 1.0);
      expect(elements.any((e) => e.id == 't1'), isFalse);
      expect(elements.any((e) => e.id == 's1'), isTrue);
    });

    test('progressAt clamps to 0..1', () {
      final timeline = ReplayTimeline(session);
      expect(timeline.progressAt(0), 0);
      expect(timeline.progressAt(2000), 0.5);
      expect(timeline.progressAt(99999), 1);
    });
  });

  group('LessonSession persistence', () {
    test('JSON round-trip preserves events', () {
      final session = LessonSession(
        boardId: 'b1',
        pageId: 'p1',
        pageTitle: 'Page 1',
        startedAt: DateTime(2026, 12, 1, 10, 0),
        durationMs: 1234,
        events: [
          SessionEvent(
            kind: SessionEventKind.elementAdded,
            offsetMs: 10,
            elementId: 't1',
            elementJson:
                TextElement(id: 't1', text: 'hi', x: 1, y: 2).toJson(),
          ),
        ],
      );
      final restored = LessonSession.fromJsonString(session.toJsonString());
      expect(restored.boardId, 'b1');
      expect(restored.durationMs, 1234);
      expect(restored.events.length, 1);
      expect(restored.events.first.elementJson?['text'], 'hi');
    });

    test('save/load from disk works after restart (fresh load)', () async {
      final tmp = await Directory.systemTemp.createTemp('sboard_session_');
      try {
        final boardDir = Directory('${tmp.path}/boards/b1')
          ..createSync(recursive: true);
        final session = LessonSession(
          boardId: 'b1',
          pageId: 'p1',
          pageTitle: 'Page 1',
          startedAt: DateTime(2026, 12, 1),
          durationMs: 500,
          events: [
            SessionEvent(
              kind: SessionEventKind.elementAdded,
              offsetMs: 0,
              elementId: 't1',
              elementJson:
                  TextElement(id: 't1', text: 'hi').toJson(),
            ),
          ],
        );
        final file = await SessionRecorder.saveSession(boardDir, session);
        expect(await file.exists(), isTrue);
        final loaded = await SessionRecorder.loadSession(file);
        expect(loaded.events.length, 1);
        final files = await SessionRecorder.listSessionFiles(boardDir);
        expect(files.length, 1);
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('MediaHelpers', () {
    test('narration file name embeds page id and timestamp', () {
      final name = MediaHelpers.narrationFileName(
        'page-1',
        DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      expect(name, 'narration_page-1_1700000000000.m4a');
    });

    test('audio element data round-trips through BoardElement.fromJson',
        () {
      final element = MediaHelpers.audioElement(
        path: 'assets/narration_p1_123.m4a',
        pageId: 'p1',
        durationMs: 4500,
        originalName: 'narration.m4a',
      );
      final json = element.toJson();
      final restored = BoardElement.fromJson(json);
      expect(restored, isA<CustomElement>());
      final custom = restored as CustomElement;
      expect(custom.type, 'audio');
      expect(custom.data['path'], 'assets/narration_p1_123.m4a');
      expect(custom.data['durationMs'], 4500);
      expect(custom.data['pageId'], 'p1');
      expect(MediaHelpers.durationOf(custom),
          const Duration(milliseconds: 4500));
    });

    test('video link element round-trips', () {
      final element = MediaHelpers.videoLinkElement(
        url: 'https://example.com/video.mp4',
        pageId: 'p1',
      );
      final restored =
          BoardElement.fromJson(element.toJson()) as CustomElement;
      expect(restored.type, 'video_link');
      expect(restored.data['url'], 'https://example.com/video.mp4');
    });

    test('mediaElementsOnPage filters to media types only', () {
      final page = BoardPage(
        id: 'p1',
        title: 'Page 1',
        elements: [
          TextElement(id: 't1', text: 'hi'),
          MediaHelpers.audioElement(path: 'assets/a.m4a', pageId: 'p1'),
          MediaHelpers.videoElement(path: 'assets/v.mp4', pageId: 'p1'),
          CustomElement(id: 'c1', type: 'table', data: const {}),
        ],
      );
      final media = MediaHelpers.mediaElementsOnPage(page);
      expect(media.length, 2);
      expect(media.map((e) => e.type), containsAll(['audio', 'video']));
    });

    test('formatDuration renders mm:ss and h:mm:ss', () {
      expect(MediaHelpers.formatDuration(const Duration(seconds: 5)), '00:05');
      expect(
        MediaHelpers.formatDuration(const Duration(minutes: 3, seconds: 7)),
        '03:07',
      );
      expect(
        MediaHelpers.formatDuration(
            const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
    });

    test('resolveMediaFile joins relative paths to the board dir', () async {
      final tmp = await Directory.systemTemp.createTemp('sboard_media_');
      try {
        final boardDir = Directory('${tmp.path}/b1')
          ..createSync(recursive: true);
        final element = MediaHelpers.audioElement(
          path: 'assets/a.m4a',
          pageId: 'p1',
        );
        final file = MediaHelpers.resolveMediaFile(boardDir, element);
        expect(file?.path, '${boardDir.path}/assets/a.m4a');
        // Delete helper removes the file when present.
        final target = File('${boardDir.path}/assets/a.m4a')
          ..createSync(recursive: true);
        expect(
          await MediaHelpers.deleteMediaFile(boardDir, element),
          isTrue,
        );
        expect(await target.exists(), isFalse);
        expect(
          await MediaHelpers.deleteMediaFile(boardDir, element),
          isFalse,
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('LessonRecorderBinding', () {
    test('diffs controller changes into recorder events', () async {
      final tmp = await Directory.systemTemp.createTemp('sboard_bind_');
      try {
        final store = BoardStore(documentsDir: tmp);
        final controller = BoardController(store: store);
        controller.newBoardDocument('Test board');
        final recorder = SessionRecorder(
          boardId: controller.currentBoard!.id,
          pageId: controller.currentPage.id,
        );
        final binding = LessonRecorderBinding(
          controller: controller,
          recorder: recorder,
        );
        binding.attach();
        recorder.start();

        // Add a text element through the controller.
        final text = TextElement(id: 't1', text: 'hello', x: 10, y: 10);
        controller.addElement(text);
        // Add a stroke, then extend it with one more point.
        final stroke = StrokeElement(
          id: 's1',
          points: const [Offset(0, 0), Offset(5, 5)],
        );
        controller.addElement(stroke);
        controller.updateElement(
          stroke.copyWith(points: const [
            Offset(0, 0),
            Offset(5, 5),
            Offset(10, 10),
          ]),
        );
        // Remove the text element.
        controller.removeElements(['t1']);

        final session = recorder.stop();
        binding.detach();
        final kinds = session.events.map((e) => e.kind).toList();
        expect(kinds, contains(SessionEventKind.elementAdded));
        expect(kinds, contains(SessionEventKind.strokePoint));
        expect(kinds, contains(SessionEventKind.elementRemoved));
        final strokePoints = session.events
            .where((e) => e.kind == SessionEventKind.strokePoint)
            .toList();
        // Only the newly drawn point is recorded as a stroke point
        // (the first two arrived with the elementAdded event).
        expect(strokePoints.length, 1);
        expect(strokePoints.single.point, const Offset(10, 10));
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  test('screen recording is honestly unavailable in this build', () {
    expect(screenRecordingAvailable, isFalse);
  });
}
