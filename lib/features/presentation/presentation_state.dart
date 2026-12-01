/// Presentation state: timer, counter, hidden elements, pointer modes,
/// spotlight / curtain, backgrounds and transitions.
///
/// The countdown logic is deliberately split into a pure [tick] method
/// so unit tests can drive it without a real [Timer].
library;

import 'dart:async';

import 'package:flutter/material.dart';

enum PresentationMode { navigate, laser, spotlight, hide }

enum PresentationTransition { fade, slide, none }

enum PresentationBackground { board, dark, light }

/// One laser-trail point with the time it was drawn (for fading).
class LaserPoint {
  LaserPoint(this.position, this.time);

  final Offset position;
  final DateTime time;
}

class PresentationState extends ChangeNotifier {
  // --- Mode / look ---------------------------------------------------------

  PresentationMode mode = PresentationMode.navigate;
  PresentationTransition transition = PresentationTransition.slide;
  PresentationBackground background = PresentationBackground.board;
  Color pointerColor = Colors.red;

  void setMode(PresentationMode next) {
    mode = next;
    notifyListeners();
  }

  void setTransition(PresentationTransition next) {
    transition = next;
    notifyListeners();
  }

  void setBackground(PresentationBackground next) {
    background = next;
    notifyListeners();
  }

  void setPointerColor(Color color) {
    pointerColor = color;
    notifyListeners();
  }

  // --- Hidden regions ------------------------------------------------------

  final Set<String> _hiddenIds = {};
  Set<String> get hiddenIds => Set.unmodifiable(_hiddenIds);

  bool isHidden(String elementId) => _hiddenIds.contains(elementId);

  void hideElement(String elementId) {
    _hiddenIds.add(elementId);
    notifyListeners();
  }

  void showElement(String elementId) {
    _hiddenIds.remove(elementId);
    notifyListeners();
  }

  void toggleHidden(String elementId) {
    if (_hiddenIds.contains(elementId)) {
      _hiddenIds.remove(elementId);
    } else {
      _hiddenIds.add(elementId);
    }
    notifyListeners();
  }

  void showAll() {
    if (_hiddenIds.isEmpty) return;
    _hiddenIds.clear();
    notifyListeners();
  }

  // --- Countdown timer -----------------------------------------------------

  int totalSeconds = 5 * 60;
  int remainingSeconds = 5 * 60;
  bool timerRunning = false;
  Timer? _timer;

  /// True when under a minute is left (display turns red).
  bool get timerIsLow => remainingSeconds > 0 && remainingSeconds <= 60;

  bool get timerFinished => remainingSeconds <= 0;

  /// One countdown step. Pure: safe to call from tests.
  void tick() {
    if (remainingSeconds > 0) {
      remainingSeconds--;
      if (remainingSeconds == 0) {
        timerRunning = false;
        _timer?.cancel();
      }
      notifyListeners();
    }
  }

  void setTimerMinutes(int minutes) {
    totalSeconds = minutes.clamp(1, 180) * 60;
    remainingSeconds = totalSeconds;
    timerRunning = false;
    _timer?.cancel();
    notifyListeners();
  }

  void startTimer() {
    if (timerRunning || remainingSeconds <= 0) return;
    timerRunning = true;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    notifyListeners();
  }

  void pauseTimer() {
    timerRunning = false;
    _timer?.cancel();
    notifyListeners();
  }

  void resetTimer() {
    timerRunning = false;
    _timer?.cancel();
    remainingSeconds = totalSeconds;
    notifyListeners();
  }

  // --- Counter ---------------------------------------------------------------

  int counter = 0;

  void incrementCounter() {
    counter++;
    notifyListeners();
  }

  void decrementCounter() {
    counter--;
    notifyListeners();
  }

  void resetCounter() {
    counter = 0;
    notifyListeners();
  }

  // --- Laser pointer ---------------------------------------------------------

  final List<LaserPoint> _laserTrail = [];
  List<LaserPoint> get laserTrail => List.unmodifiable(_laserTrail);

  Timer? _laserPruneTimer;

  /// Adds a laser point and starts the auto-fade pruner (points older
  /// than 1 second disappear).
  void addLaserPoint(Offset position) {
    _laserTrail.add(LaserPoint(position, DateTime.now()));
    _laserPruneTimer ??= Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => pruneLaserTrail(),
    );
    notifyListeners();
  }

  /// Drops trail points older than 1 second. Pure w.r.t. [now].
  void pruneLaserTrail([DateTime? now]) {
    final at = now ?? DateTime.now();
    _laserTrail.removeWhere(
      (p) => at.difference(p.time) > const Duration(seconds: 1),
    );
    if (_laserTrail.isEmpty) {
      _laserPruneTimer?.cancel();
      _laserPruneTimer = null;
    }
    notifyListeners();
  }

  void clearLaserTrail() {
    _laserTrail.clear();
    notifyListeners();
  }

  // --- Spotlight ---------------------------------------------------------------

  Offset? spotlightPosition;

  void setSpotlightPosition(Offset? position) {
    spotlightPosition = position;
    notifyListeners();
  }

  // --- Curtain -------------------------------------------------------------------

  /// 0 = fully open, 1 = fully covered.
  double curtainFraction = 0;

  void setCurtainFraction(double fraction) {
    curtainFraction = fraction.clamp(0.0, 1.0);
    notifyListeners();
  }

  // --- On-screen keyboard ---------------------------------------------------------

  bool keyboardVisible = false;

  void toggleKeyboard() {
    keyboardVisible = !keyboardVisible;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _laserPruneTimer?.cancel();
    super.dispose();
  }
}

/// Formats seconds as mm:ss.
String formatCountdown(int totalSeconds) {
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}';
}
