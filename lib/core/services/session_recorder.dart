/// Session recording ("lesson replay") for SmartBoard AI.
///
/// A [SessionRecorder] records timestamped board events while enabled:
/// element added / removed / updated, plus stroke points in order.
/// The session is persisted as JSON in the board directory
/// (`sessions/session_<pageId>_<timestamp>.json`) and can be replayed
/// after an app restart by [ReplayPlayer], which rebuilds the page
/// progressively at the recorded speed.
///
/// Everything time-related is pure Dart so the ordering and replay
/// timing math are unit-testable without a device.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import '../models/board_models.dart';

/// Kinds of events a lesson session can contain.
enum SessionEventKind { elementAdded, elementRemoved, elementUpdated, strokePoint }

SessionEventKind _kindFromString(String value) =>
    SessionEventKind.values.firstWhere(
      (e) => e.name == value,
      orElse: () => SessionEventKind.elementAdded,
    );

/// One timestamped event inside a lesson session.
class SessionEvent {
  SessionEvent({
    required this.kind,
    required this.offsetMs,
    this.elementId,
    this.elementJson,
    this.point,
  });

  /// Milliseconds since the session started.
  final int offsetMs;
  final SessionEventKind kind;

  /// Id of the affected element (all kinds).
  final String? elementId;

  /// Full element JSON for add/update events.
  final Map<String, dynamic>? elementJson;

  /// Board-coordinate point for [SessionEventKind.strokePoint].
  final Offset? point;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'offsetMs': offsetMs,
        if (elementId != null) 'elementId': elementId,
        if (elementJson != null) 'elementJson': elementJson,
        if (point != null) 'point': {'x': point!.dx, 'y': point!.dy},
      };

  factory SessionEvent.fromJson(Map<String, dynamic> json) {
    final rawPoint = json['point'];
    return SessionEvent(
      kind: _kindFromString(json['kind'] as String? ?? ''),
      offsetMs: (json['offsetMs'] as num?)?.toInt() ?? 0,
      elementId: json['elementId'] as String?,
      elementJson: json['elementJson'] is Map
          ? Map<String, dynamic>.from(json['elementJson'] as Map)
          : null,
      point: rawPoint is Map
          ? Offset(
              (rawPoint['x'] as num?)?.toDouble() ?? 0,
              (rawPoint['y'] as num?)?.toDouble() ?? 0,
            )
          : null,
    );
  }
}

/// A recorded lesson session for one page.
class LessonSession {
  LessonSession({
    required this.boardId,
    required this.pageId,
    required this.pageTitle,
    required this.startedAt,
    required this.durationMs,
    required this.events,
    this.id,
  });

  final String? id;
  final String boardId;
  final String pageId;
  final String pageTitle;
  final DateTime startedAt;

  /// Total recorded length in milliseconds.
  final int durationMs;

  /// Events in recording order (offsetMs non-decreasing).
  final List<SessionEvent> events;

  Duration get duration => Duration(milliseconds: durationMs);

  Map<String, dynamic> toJson() => {
        'formatVersion': 1,
        if (id != null) 'id': id,
        'boardId': boardId,
        'pageId': pageId,
        'pageTitle': pageTitle,
        'startedAt': startedAt.toIso8601String(),
        'durationMs': durationMs,
        'events': events.map((e) => e.toJson()).toList(),
      };

  factory LessonSession.fromJson(Map<String, dynamic> json) {
    final rawEvents = (json['events'] as List?) ?? const [];
    return LessonSession(
      id: json['id'] as String?,
      boardId: json['boardId'] as String? ?? '',
      pageId: json['pageId'] as String? ?? '',
      pageTitle: json['pageTitle'] as String? ?? '',
      startedAt: DateTime.tryParse(json['startedAt'] as String? ?? '') ??
          DateTime.now(),
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      events: rawEvents
          .whereType<Map>()
          .map((e) => SessionEvent.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory LessonSession.fromJsonString(String source) =>
      LessonSession.fromJson(jsonDecode(source) as Map<String, dynamic>);
}

/// Records timestamped board events for one page.
///
/// The recorder is driven by the board screen / media panel: call
/// [recordAdd]/[recordRemove]/[recordUpdate] when elements change and
/// [recordStrokePoint] as each stroke point is drawn. Events keep the
/// order they were recorded in; [stop] sorts by offset as a safety net
/// (stable for equal offsets because Dart's sort is stable for the
/// list implementation used here — equal-offset events keep insertion
/// order in practice; see tests).
class SessionRecorder extends ChangeNotifier {
  SessionRecorder({required this.boardId, required this.pageId, this.pageTitle = ''});

  final String boardId;
  final String pageId;
  final String pageTitle;

  bool _recording = false;
  bool get isRecording => _recording;

  DateTime? _startedAt;
  final List<SessionEvent> _events = [];

  List<SessionEvent> get events => List.unmodifiable(_events);

  int get _nowMs =>
      _startedAt == null ? 0 : DateTime.now().difference(_startedAt!).inMilliseconds;

  void start() {
    _events.clear();
    _startedAt = DateTime.now();
    _recording = true;
    notifyListeners();
  }

  void recordAdd(BoardElement element) {
    if (!_recording) return;
    _events.add(SessionEvent(
      kind: SessionEventKind.elementAdded,
      offsetMs: _nowMs,
      elementId: element.id,
      elementJson: element.toJson(),
    ));
  }

  void recordRemove(String elementId) {
    if (!_recording) return;
    _events.add(SessionEvent(
      kind: SessionEventKind.elementRemoved,
      offsetMs: _nowMs,
      elementId: elementId,
    ));
  }

  void recordUpdate(BoardElement element) {
    if (!_recording) return;
    _events.add(SessionEvent(
      kind: SessionEventKind.elementUpdated,
      offsetMs: _nowMs,
      elementId: element.id,
      elementJson: element.toJson(),
    ));
  }

  /// Records one point of an in-progress stroke, in draw order.
  void recordStrokePoint(String elementId, Offset point) {
    if (!_recording) return;
    _events.add(SessionEvent(
      kind: SessionEventKind.strokePoint,
      offsetMs: _nowMs,
      elementId: elementId,
      point: point,
    ));
  }

  /// Stops recording and returns the finished session.
  LessonSession stop() {
    final durationMs = _nowMs;
    _recording = false;
    // Offsets are recorded monotonically; sort defensively by offset
    // while preserving insertion order for equal offsets.
    final indexed = _events.asMap().entries.toList();
    indexed.sort((a, b) {
      final byOffset = a.value.offsetMs.compareTo(b.value.offsetMs);
      if (byOffset != 0) return byOffset;
      return a.key.compareTo(b.key);
    });
    final ordered = indexed.map((e) => e.value).toList();
    final session = LessonSession(
      boardId: boardId,
      pageId: pageId,
      pageTitle: pageTitle,
      startedAt: _startedAt ?? DateTime.now(),
      durationMs: durationMs,
      events: ordered,
    );
    notifyListeners();
    return session;
  }

  /// Persists [session] under `<boardDir>/sessions/` and returns the file.
  static Future<File> saveSession(Directory boardDir, LessonSession session) async {
    final dir = Directory('${boardDir.path}/sessions');
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(
      '${dir.path}/session_${session.pageId}_${session.startedAt.millisecondsSinceEpoch}.json',
    );
    await file.writeAsString(session.toJsonString(), encoding: utf8, flush: true);
    return file;
  }

  /// Loads a session from a file written by [saveSession].
  static Future<LessonSession> loadSession(File file) async {
    final text = await file.readAsString(encoding: utf8);
    return LessonSession.fromJsonString(text);
  }

  /// All saved sessions for the board, newest first.
  static Future<List<File>> listSessionFiles(Directory boardDir) async {
    final dir = Directory('${boardDir.path}/sessions');
    if (!await dir.exists()) return [];
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.json')) files.add(entity);
    }
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }
}

/// Pure replay timing math (no timers, unit-testable).
class ReplayTimeline {
  ReplayTimeline(this.session);

  final LessonSession session;

  /// Session length in milliseconds.
  int get totalMs => session.durationMs;

  /// Events visible at [positionMs] of playback when playing at [speed]
  /// (e.g. 0.5, 1, 2). Playback time runs faster than recorded time, so
  /// an event at recorded offset `o` appears when `positionMs * speed >= o`.
  List<SessionEvent> eventsUpTo(int positionMs, double speed) {
    final recordedMs = (positionMs * speed).round();
    return session.events.where((e) => e.offsetMs <= recordedMs).toList();
  }

  /// Fraction of the session played (0..1) at [positionMs].
  double progressAt(int positionMs) {
    if (totalMs <= 0) return 1;
    return (positionMs / totalMs).clamp(0.0, 1.0);
  }

  /// Rebuilds the page's element list as it looked at [positionMs] of
  /// playback at [speed], applying events in recorded order. Stroke
  /// points appear progressively: a stroke element only contains the
  /// points recorded so far.
  List<BoardElement> elementsAt(int positionMs, double speed) {
    final elements = <BoardElement>[];
    final byId = <String, BoardElement>{};
    for (final event in eventsUpTo(positionMs, speed)) {
      switch (event.kind) {
        case SessionEventKind.elementAdded:
        case SessionEventKind.elementUpdated:
          if (event.elementJson == null) break;
          final element = BoardElement.fromJson(event.elementJson!);
          if (byId.containsKey(element.id)) {
            final index = elements.indexWhere((e) => e.id == element.id);
            if (index >= 0) elements[index] = element;
          } else {
            elements.add(element);
          }
          byId[element.id] = element;
        case SessionEventKind.elementRemoved:
          elements.removeWhere((e) => e.id == event.elementId);
          byId.remove(event.elementId);
        case SessionEventKind.strokePoint:
          final existing = byId[event.elementId];
          if (existing is StrokeElement && event.point != null) {
            final updated = existing.copyWith(
              points: [...existing.points, event.point!],
            );
            final index = elements.indexWhere((e) => e.id == existing.id);
            if (index >= 0) elements[index] = updated;
            byId[existing.id] = updated;
          }
      }
    }
    return elements;
  }
}

/// Drives lesson replay in the UI: play/pause, speed, scrubbing.
class ReplayPlayer extends ChangeNotifier {
  ReplayPlayer(this.session) : _timeline = ReplayTimeline(session);

  final LessonSession session;
  final ReplayTimeline _timeline;

  Timer? _timer;
  int _positionMs = 0;
  double _speed = 1;
  bool _playing = false;

  int get positionMs => _positionMs;
  double get speed => _speed;
  bool get isPlaying => _playing;
  int get totalMs => _timeline.totalMs;
  double get progress => _timeline.progressAt(_positionMs);

  /// Elements as they looked at the current playback position.
  List<BoardElement> get currentElements =>
      _timeline.elementsAt(_positionMs, _speed);

  void play() {
    if (_playing) return;
    if (_positionMs >= totalMs && totalMs > 0) _positionMs = 0;
    _playing = true;
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      _positionMs += (50 * _speed).round();
      if (_positionMs >= totalMs) {
        _positionMs = totalMs;
        pause();
      }
      notifyListeners();
    });
    notifyListeners();
  }

  void pause() {
    _playing = false;
    _timer?.cancel();
    _timer = null;
    notifyListeners();
  }

  void setSpeed(double speed) {
    _speed = speed.clamp(0.5, 2.0);
    notifyListeners();
  }

  /// Jumps to [positionMs] (clamped to the session length).
  void seekTo(int positionMs) {
    _positionMs = positionMs.clamp(0, totalMs);
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
