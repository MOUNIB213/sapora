/// Binds a [SessionRecorder] to a [BoardController] without changing
/// the controller.
///
/// The binding listens to the controller and diffs the current page's
/// elements against its last snapshot on every notification:
///   * a new element id → [SessionRecorder.recordAdd]
///   * new points on a known stroke → [SessionRecorder.recordStrokePoint]
///     for each new point, in draw order
///   * any other change to a known element → [SessionRecorder.recordUpdate]
///   * an id that disappeared → [SessionRecorder.recordRemove]
///
/// While the recorder is not running, snapshots are still refreshed so
/// starting a recording later does not replay stale diffs. If the user
/// switches page while recording, [onPageChanged] fires so the panel
/// can stop and save the session for the old page.
library;

import 'dart:convert';

import '../../core/models/board_models.dart';
import '../../core/services/session_recorder.dart';
import '../board/board_controller.dart';

class LessonRecorderBinding {
  LessonRecorderBinding({
    required this.controller,
    required this.recorder,
    this.onPageChanged,
  });

  final BoardController controller;
  final SessionRecorder recorder;

  /// Called when the current page id changes while recording.
  final void Function()? onPageChanged;

  /// element id → last seen element JSON (for change detection).
  final Map<String, String> _snapshotJson = {};

  /// stroke element id → number of points already recorded.
  final Map<String, int> _strokePointCounts = {};

  String? _pageId;
  bool _attached = false;

  void attach() {
    if (_attached) return;
    _attached = true;
    _pageId = controller.currentPage.id;
    _takeSnapshot();
    controller.addListener(_onControllerChanged);
  }

  void detach() {
    if (!_attached) return;
    _attached = false;
    controller.removeListener(_onControllerChanged);
  }

  void _takeSnapshot() {
    _snapshotJson.clear();
    _strokePointCounts.clear();
    for (final element in controller.elements) {
      _snapshotJson[element.id] = jsonEncode(element.toJson());
      if (element is StrokeElement) {
        _strokePointCounts[element.id] = element.points.length;
      }
    }
  }

  void _onControllerChanged() {
    final page = controller.currentPage;
    if (page.id != _pageId) {
      _pageId = page.id;
      _takeSnapshot();
      if (recorder.isRecording) onPageChanged?.call();
      return;
    }
    if (!recorder.isRecording) {
      _takeSnapshot();
      return;
    }
    final seenIds = <String>{};
    for (final element in controller.elements) {
      seenIds.add(element.id);
      final json = jsonEncode(element.toJson());
      final previousJson = _snapshotJson[element.id];
      if (previousJson == null) {
        // New element (a stroke may already carry its first points).
        recorder.recordAdd(element);
        _snapshotJson[element.id] = json;
        if (element is StrokeElement) {
          _strokePointCounts[element.id] = element.points.length;
        }
        continue;
      }
      if (element is StrokeElement) {
        final knownPoints = _strokePointCounts[element.id] ?? 0;
        if (element.points.length > knownPoints) {
          for (var i = knownPoints; i < element.points.length; i++) {
            recorder.recordStrokePoint(element.id, element.points[i]);
          }
          _strokePointCounts[element.id] = element.points.length;
        }
        // Non-point changes (color/width/...) still count as an update.
        if (json != previousJson &&
            element.points.length == knownPoints) {
          recorder.recordUpdate(element);
        }
        _snapshotJson[element.id] = json;
      } else if (json != previousJson) {
        recorder.recordUpdate(element);
        _snapshotJson[element.id] = json;
      }
    }
    for (final id in _snapshotJson.keys.toList()) {
      if (!seenIds.contains(id)) {
        recorder.recordRemove(id);
        _snapshotJson.remove(id);
        _strokePointCounts.remove(id);
      }
    }
  }
}
