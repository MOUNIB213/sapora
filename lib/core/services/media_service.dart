/// Media helpers + voice-narration recording for SmartBoard AI.
///
/// Media lives on a page as [CustomElement]s:
///   * type `'audio'` — a narration or an imported audio file.
///     `data`: `{path, durationMs, pageId, originalName?}`
///     `path` is relative to the board directory, e.g.
///     `assets/narration_<pageId>_<timestamp>.m4a`.
///   * type `'video'` — an imported video file, same `data` shape.
///   * type `'video_link'` — a pasted video URL, `data`: `{url}`.
///
/// Screen recording is intentionally NOT implemented here: real
/// MediaProjection capture needs a foreground service, a
/// MediaProjection permission flow in MainActivity and manifest entries,
/// and this build cannot be verified end-to-end by the phase worker
/// (no full build is run in this phase). The media panel therefore shows
/// an honest "not available" card instead of a fake record button.
/// See [MediaPanel] / `screenRecordingAvailable`.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../models/board_models.dart';
import 'board_store.dart';

const _uuid = Uuid();

/// Set to true only if a real MediaProjection implementation lands
/// (foreground service + MainActivity channel). Until then the media
/// panel shows an honest unavailable card and no record button.
const bool screenRecordingAvailable = false;

/// Media element types used by this feature.
class MediaTypes {
  static const String audio = 'audio';
  static const String video = 'video';
  static const String videoLink = 'video_link';

  static const List<String> all = [audio, video, videoLink];

  static bool isMediaElement(BoardElement element) =>
      element is CustomElement && all.contains(element.type);
}

/// Pure helpers for media elements and files.
class MediaHelpers {
  /// File name for a narration recorded on [pageId] at [timestamp].
  static String narrationFileName(String pageId, DateTime timestamp) =>
      'narration_${pageId}_${timestamp.millisecondsSinceEpoch}.m4a';

  /// Builds an audio [CustomElement] (narration or imported file).
  static CustomElement audioElement({
    String? id,
    required String path,
    required String pageId,
    int? durationMs,
    String? originalName,
    double x = 40,
    double y = 40,
  }) =>
      CustomElement(
        id: id ?? _uuid.v4(),
        type: MediaTypes.audio,
        x: x,
        y: y,
        width: 320,
        height: 72,
        data: {
          'path': path,
          'pageId': pageId,
          if (durationMs != null) 'durationMs': durationMs,
          if (originalName != null) 'originalName': originalName,
        },
      );

  /// Builds a video [CustomElement] for an imported video file.
  static CustomElement videoElement({
    String? id,
    required String path,
    required String pageId,
    int? durationMs,
    String? originalName,
    double x = 40,
    double y = 40,
  }) =>
      CustomElement(
        id: id ?? _uuid.v4(),
        type: MediaTypes.video,
        x: x,
        y: y,
        width: 480,
        height: 300,
        data: {
          'path': path,
          'pageId': pageId,
          if (durationMs != null) 'durationMs': durationMs,
          if (originalName != null) 'originalName': originalName,
        },
      );

  /// Builds a video-link [CustomElement] for a pasted URL.
  static CustomElement videoLinkElement({
    String? id,
    required String url,
    required String pageId,
    double x = 40,
    double y = 40,
  }) =>
      CustomElement(
        id: id ?? _uuid.v4(),
        type: MediaTypes.videoLink,
        x: x,
        y: y,
        width: 480,
        height: 72,
        data: {'url': url, 'pageId': pageId},
      );

  /// All media elements on [page], in page order.
  static List<CustomElement> mediaElementsOnPage(BoardPage page) => page
      .elements
      .whereType<CustomElement>()
      .where((e) => MediaTypes.all.contains(e.type))
      .toList();

  /// Narrations (type 'audio' whose file name starts with 'narration_').
  static List<CustomElement> narrationsOnPage(BoardPage page) =>
      mediaElementsOnPage(page).where((e) {
        final path = e.data['path'] as String? ?? '';
        return e.type == MediaTypes.audio &&
            path.split('/').last.startsWith('narration_');
      }).toList();

  /// Resolves a media element's stored relative path against [boardDir].
  /// Returns null when the element has no usable path.
  static File? resolveMediaFile(Directory boardDir, CustomElement element) {
    final path = element.data['path'] as String?;
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    if (file.isAbsolute) return file;
    return File('${boardDir.path}/$path');
  }

  /// Deletes the media file behind [element] if it exists. Returns true
  /// when a file was actually deleted.
  static Future<bool> deleteMediaFile(
      Directory boardDir, CustomElement element) async {
    final file = resolveMediaFile(boardDir, element);
    if (file == null) return false;
    if (await file.exists()) {
      await file.delete();
      return true;
    }
    return false;
  }

  /// `mm:ss` (or `h:mm:ss` for long media).
  static String formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) return '$hours:$mm:$ss';
    return '$mm:$ss';
  }

  /// Duration stored in an element's data, or null.
  static Duration? durationOf(CustomElement element) {
    final ms = element.data['durationMs'];
    if (ms is num) return Duration(milliseconds: ms.toInt());
    return null;
  }

  /// Display name for a media element (original file name, else file name).
  static String displayName(CustomElement element) {
    final original = element.data['originalName'] as String?;
    if (original != null && original.isNotEmpty) return original;
    final path = element.data['path'] as String?;
    if (path != null && path.isNotEmpty) return path.split('/').last;
    final url = element.data['url'] as String?;
    if (url != null && url.isNotEmpty) return url;
    return element.type;
  }
}

/// Outcome of a microphone-permission request.
enum MicPermission { granted, denied, permanentlyDenied }

/// Voice narration recorder.
///
/// One cached instance per board id ([forBoard]) so the recording state
/// survives panel rebuilds and device rotation: the Android manifest
/// lists `orientation|screenSize` in `configChanges`, so Flutter does
/// not destroy the widget tree on rotation, and the cached service
/// keeps the recorder alive even if the panel is rebuilt.
///
/// The recorder writes `.m4a` (AAC) into the board's assets dir and, on
/// [stop], returns the [CustomElement] the caller adds to the page via
/// `BoardController.addElement`.
class VoiceNarrationService extends ChangeNotifier {
  VoiceNarrationService._(this.boardId, this._store);

  static final Map<String, VoiceNarrationService> _instances = {};

  /// Returns the shared instance for [boardId], creating it if needed.
  static VoiceNarrationService forBoard(String boardId, BoardStore store) =>
      _instances.putIfAbsent(
          boardId, () => VoiceNarrationService._(boardId, store));

  final String boardId;
  final BoardStore _store;
  final AudioRecorder _recorder = AudioRecorder();

  bool _isRecording = false;
  bool _isPaused = false;
  bool _permissionDenied = false;
  bool _permissionPermanentlyDenied = false;
  String? _error;
  String? _currentPageId;
  String? _currentPath;
  DateTime? _startedAt;
  Duration _pausedTotal = Duration.zero;
  DateTime? _pausedAt;

  bool get isRecording => _isRecording;
  bool get isPaused => _isPaused;

  /// True when the last permission request was denied (not permanently).
  bool get permissionDenied => _permissionDenied;

  /// True when the user permanently denied the microphone permission
  /// (must be re-enabled from system settings).
  bool get permissionPermanentlyDenied => _permissionPermanentlyDenied;

  String? get error => _error;

  /// Relative path (from the board dir) of the file being recorded.
  String? get currentRelativePath =>
      _currentPath == null ? null : 'assets/${_currentPath!.split('/').last}';

  /// Elapsed recording time excluding paused stretches.
  Duration get elapsed {
    if (_startedAt == null) return Duration.zero;
    var total = DateTime.now().difference(_startedAt!) - _pausedTotal;
    if (_isPaused && _pausedAt != null) {
      total -= DateTime.now().difference(_pausedAt!);
    }
    return total.isNegative ? Duration.zero : total;
  }

  /// Requests the microphone permission via permission_handler.
  Future<MicPermission> requestPermission() async {
    final status = await Permission.microphone.request();
    _permissionDenied = status.isDenied;
    _permissionPermanentlyDenied = status.isPermanentlyDenied;
    notifyListeners();
    if (status.isGranted) return MicPermission.granted;
    if (status.isPermanentlyDenied) return MicPermission.permanentlyDenied;
    return MicPermission.denied;
  }

  /// Starts recording a narration for [pageId]. Returns false when the
  /// microphone permission was not granted (see [permissionDenied] /
  /// [permissionPermanentlyDenied]) or recording could not start.
  Future<bool> start(String pageId) async {
    if (_isRecording) return false;
    _error = null;
    final permission = await requestPermission();
    if (permission != MicPermission.granted) return false;
    final hasPermission = await _recorder.hasPermission();
    if (!hasPermission) {
      _permissionDenied = true;
      notifyListeners();
      return false;
    }
    final assets = await _store.assetsDir(boardId);
    final fileName = MediaHelpers.narrationFileName(pageId, DateTime.now());
    final path = '${assets.path}/$fileName';
    try {
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
    _isRecording = true;
    _isPaused = false;
    _currentPageId = pageId;
    _currentPath = path;
    _startedAt = DateTime.now();
    _pausedTotal = Duration.zero;
    _pausedAt = null;
    notifyListeners();
    return true;
  }

  Future<void> pause() async {
    if (!_isRecording || _isPaused) return;
    await _recorder.pause();
    _isPaused = true;
    _pausedAt = DateTime.now();
    notifyListeners();
  }

  Future<void> resume() async {
    if (!_isRecording || !_isPaused) return;
    await _recorder.resume();
    if (_pausedAt != null) {
      _pausedTotal += DateTime.now().difference(_pausedAt!);
      _pausedAt = null;
    }
    _isPaused = false;
    notifyListeners();
  }

  /// Stops recording and returns the audio element to attach to the
  /// page, or null when nothing was recorded. The file stays in the
  /// board's assets dir.
  Future<CustomElement?> stop() async {
    if (!_isRecording) return null;
    final duration = elapsed;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (e) {
      _error = e.toString();
    }
    final pageId = _currentPageId;
    _isRecording = false;
    _isPaused = false;
    _currentPageId = null;
    _currentPath = null;
    _startedAt = null;
    notifyListeners();
    if (path == null || pageId == null) return null;
    final fileName = path.split('/').last;
    return MediaHelpers.audioElement(
      path: 'assets/$fileName',
      pageId: pageId,
      durationMs: duration.inMilliseconds,
    );
  }

  /// Discards an in-progress recording (stops and deletes the file).
  Future<void> discard() async {
    if (!_isRecording) return;
    final path = _currentPath;
    try {
      await _recorder.stop();
    } catch (_) {}
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    _isRecording = false;
    _isPaused = false;
    _currentPageId = null;
    _currentPath = null;
    _startedAt = null;
    notifyListeners();
  }

  @override
  void dispose() {
    // The instance is cached per board; do not dispose the recorder
    // while a recording is in progress.
    if (!_isRecording) {
      _recorder.dispose();
    }
    super.dispose();
  }
}
