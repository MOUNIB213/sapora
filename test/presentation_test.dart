import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/features/presentation/presentation_state.dart';

void main() {
  group('countdown timer', () {
    test('setTimerMinutes sets total and remaining', () {
      final state = PresentationState();
      state.setTimerMinutes(2);
      expect(state.totalSeconds, 120);
      expect(state.remainingSeconds, 120);
      expect(state.timerRunning, isFalse);
      state.dispose();
    });

    test('tick counts down one second at a time', () {
      final state = PresentationState();
      state.setTimerMinutes(5);
      state.tick();
      state.tick();
      state.tick();
      expect(state.remainingSeconds, 5 * 60 - 3);
      state.dispose();
    });

    test('timer stops at zero and reports finished', () {
      final state = PresentationState();
      state.setTimerMinutes(1);
      for (var i = 0; i < 60; i++) {
        state.tick();
      }
      expect(state.remainingSeconds, 0);
      expect(state.timerFinished, isTrue);
      expect(state.timerRunning, isFalse);
      state.tick(); // must not go negative
      expect(state.remainingSeconds, 0);
      state.dispose();
    });

    test('timer is low under one minute', () {
      final state = PresentationState();
      state.setTimerMinutes(2);
      expect(state.timerIsLow, isFalse);
      state.setTimerMinutes(1);
      expect(state.timerIsLow, isTrue);
      state.dispose();
    });

    test('reset restores the total', () {
      final state = PresentationState();
      state.setTimerMinutes(3);
      state.tick();
      state.tick();
      state.resetTimer();
      expect(state.remainingSeconds, 180);
      expect(state.timerRunning, isFalse);
      state.dispose();
    });

    test('start/pause toggle running', () {
      final state = PresentationState();
      state.setTimerMinutes(5);
      state.startTimer();
      expect(state.timerRunning, isTrue);
      state.pauseTimer();
      expect(state.timerRunning, isFalse);
      state.dispose();
    });

    test('formatCountdown', () {
      expect(formatCountdown(0), '00:00');
      expect(formatCountdown(65), '01:05');
      expect(formatCountdown(600), '10:00');
      expect(formatCountdown(3599), '59:59');
    });
  });

  group('counter', () {
    test('increment / decrement / reset', () {
      final state = PresentationState();
      expect(state.counter, 0);
      state.incrementCounter();
      state.incrementCounter();
      expect(state.counter, 2);
      state.decrementCounter();
      expect(state.counter, 1);
      state.resetCounter();
      expect(state.counter, 0);
      state.dispose();
    });
  });

  group('hide / show regions', () {
    test('toggleHidden and showAll', () {
      final state = PresentationState();
      state.hideElement('a');
      state.hideElement('b');
      expect(state.isHidden('a'), isTrue);
      expect(state.isHidden('b'), isTrue);
      expect(state.isHidden('c'), isFalse);
      state.toggleHidden('a');
      expect(state.isHidden('a'), isFalse);
      state.showAll();
      expect(state.hiddenIds, isEmpty);
      state.dispose();
    });
  });

  group('curtain', () {
    test('fraction is clamped to 0..1', () {
      final state = PresentationState();
      state.setCurtainFraction(1.5);
      expect(state.curtainFraction, 1.0);
      state.setCurtainFraction(-0.5);
      expect(state.curtainFraction, 0.0);
      state.setCurtainFraction(0.4);
      expect(state.curtainFraction, 0.4);
      state.dispose();
    });
  });

  group('laser trail fading', () {
    test('points older than 1s are pruned', () {
      final state = PresentationState();
      state.addLaserPoint(const Offset(10, 10));
      expect(state.laserTrail.length, 1);
      state.pruneLaserTrail(DateTime.now().add(const Duration(seconds: 2)));
      expect(state.laserTrail, isEmpty);
      state.dispose();
    });

    test('recent points survive pruning', () {
      final state = PresentationState();
      state.addLaserPoint(const Offset(10, 10));
      state.pruneLaserTrail(DateTime.now());
      expect(state.laserTrail.length, 1);
      state.clearLaserTrail();
      expect(state.laserTrail, isEmpty);
      state.dispose();
    });
  });

  group('mode / background / transition', () {
    test('setters update state', () {
      final state = PresentationState();
      state.setMode(PresentationMode.laser);
      expect(state.mode, PresentationMode.laser);
      state.setPointerColor(Colors.green);
      expect(state.pointerColor, Colors.green);
      state.setBackground(PresentationBackground.dark);
      expect(state.background, PresentationBackground.dark);
      state.setTransition(PresentationTransition.fade);
      expect(state.transition, PresentationTransition.fade);
      state.setSpotlightPosition(const Offset(100, 200));
      expect(state.spotlightPosition, const Offset(100, 200));
      state.dispose();
    });
  });
}
