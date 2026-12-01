import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/localization/app_strings.dart';

void main() {
  group('AppStrings', () {
    test('Arabic is complete for required keys', () {
      const requiredKeys = [
        'appTitle', 'homeTitle', 'newBoard', 'myBoards', 'searchBoards',
        'settings', 'board', 'pages', 'tools', 'undo', 'redo', 'save',
        'delete', 'rename', 'duplicate', 'share', 'export', 'cancel', 'ok',
        'yes', 'no', 'aiAssistant', 'aiNotConfigured', 'presentation',
        'fullscreen', 'import', 'addImage', 'addText', 'addShape', 'pen',
        'eraser', 'highlighter', 'color', 'thickness', 'opacity',
        'background', 'grid', 'lines', 'dots', 'white', 'black',
        'engineering', 'lock', 'unlock', 'copy', 'paste', 'group',
        'ungroup', 'selectAll', 'timer', 'laser', 'spotlight', 'curtain',
        'language', 'theme', 'darkMode', 'lightMode', 'systemTheme',
        'about', 'noBoardsYet', 'createFirstBoard',
      ];
      for (final key in requiredKeys) {
        expect(AppStrings.t(key, 'ar'), isNot(key),
            reason: 'missing Arabic string for $key');
        expect(AppStrings.t(key, 'en'), isNot(key),
            reason: 'missing English string for $key');
        expect(AppStrings.t(key, 'fr'), isNot(key),
            reason: 'missing French string for $key');
      }
    });

    test('fallback: missing locale key falls back to Arabic', () {
      expect(AppStrings.t('save', 'xx'), 'حفظ');
    });

    test('fallback: unknown key returns fallback, then the key itself', () {
      expect(AppStrings.t('noSuchKey', 'ar', fallback: 'fb'), 'fb');
      expect(AppStrings.t('noSuchKey', 'ar'), 'noSuchKey');
    });

    test('register merges feature strings', () {
      AppStrings.register({
        'ar': {'drawingFeature': 'ميزة الرسم'},
        'en': {'drawingFeature': 'Drawing feature'},
      });
      expect(AppStrings.t('drawingFeature', 'ar'), 'ميزة الرسم');
      expect(AppStrings.t('drawingFeature', 'en'), 'Drawing feature');
      // French has no such key: falls back to Arabic.
      expect(AppStrings.t('drawingFeature', 'fr'), 'ميزة الرسم');
    });
  });
}
