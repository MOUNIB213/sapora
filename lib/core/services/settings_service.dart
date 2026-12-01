/// App settings (ChangeNotifier).
///
/// Non-sensitive preferences live in SharedPreferences.
/// AI credentials live ONLY in flutter_secure_storage and are NEVER logged
/// or hardcoded. No API key is ever written to prefs, files, or logs.
library;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/board_models.dart';

class SettingsService extends ChangeNotifier {
  SettingsService({SharedPreferences? prefs, FlutterSecureStorage? secure})
      : _prefsOverride = prefs,
        _secure = secure ?? const FlutterSecureStorage();

  final SharedPreferences? _prefsOverride;
  final FlutterSecureStorage _secure;

  SharedPreferences? _prefs;
  bool _loaded = false;

  bool get loaded => _loaded;

  // --- General -------------------------------------------------------------

  ThemeMode themeMode = ThemeMode.system;
  String locale = 'ar';

  // --- Drawing defaults ----------------------------------------------------

  PenType defaultPen = PenType.pen;
  int defaultColor = 0xFF000000;
  double defaultWidth = 3;
  List<List<int>> savedPalettes = [];
  String toolbarPosition = 'bottom'; // 'bottom' | 'left' | 'right'

  // --- AI config (secure storage only) -------------------------------------

  String? aiApiKey;
  String aiProvider = 'openai'; // 'openai' | 'gemini' | 'custom'
  String aiBaseUrl = 'https://api.openai.com/v1';
  String aiModel = 'gpt-4o-mini';

  static const List<String> supportedLocales = ['ar', 'en', 'fr'];
  static const List<String> aiProviders = ['openai', 'gemini', 'custom'];

  static const Map<String, String> defaultBaseUrls = {
    'openai': 'https://api.openai.com/v1',
    'gemini': 'https://generativelanguage.googleapis.com/v1beta',
    'custom': '',
  };

  static const List<int> defaultPalette = [
    0xFF000000,
    0xFFFFFFFF,
    0xFFE53935,
    0xFF1E88E5,
    0xFF43A047,
    0xFFFFB300,
    0xFF8E24AA,
    0xFF00ACC1,
  ];

  Future<void> load() async {
    _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

    final theme = _prefs!.getString('themeMode') ?? 'system';
    themeMode = switch (theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

    final savedLocale = _prefs!.getString('locale') ?? 'ar';
    locale = supportedLocales.contains(savedLocale) ? savedLocale : 'ar';

    defaultPen = penTypeFromString(_prefs!.getString('defaultPen'));
    defaultColor = _prefs!.getInt('defaultColor') ?? 0xFF000000;
    defaultWidth = _prefs!.getDouble('defaultWidth') ?? 3;
    toolbarPosition = _prefs!.getString('toolbarPosition') ?? 'bottom';

    final palettesJson = _prefs!.getStringList('savedPalettes') ?? [];
    savedPalettes = palettesJson
        .map(
          (entry) => entry
              .split(',')
              .map((v) => int.tryParse(v) ?? 0xFF000000)
              .toList(),
        )
        .toList();

    aiProvider = _prefs!.getString('aiProvider') ?? 'openai';
    if (!aiProviders.contains(aiProvider)) aiProvider = 'openai';
    aiBaseUrl = _prefs!.getString('aiBaseUrl') ??
        (defaultBaseUrls[aiProvider] ?? '');
    aiModel = _prefs!.getString('aiModel') ?? 'gpt-4o-mini';

    aiApiKey = await _secure.read(key: 'aiApiKey');

    _loaded = true;
    notifyListeners();
  }

  Future<void> _savePrefs() async {
    _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();
    await _prefs!.setString('themeMode', themeMode.name);
    await _prefs!.setString('locale', locale);
    await _prefs!.setString('defaultPen', defaultPen.name);
    await _prefs!.setInt('defaultColor', defaultColor);
    await _prefs!.setDouble('defaultWidth', defaultWidth);
    await _prefs!.setString('toolbarPosition', toolbarPosition);
    await _prefs!.setStringList(
      'savedPalettes',
      savedPalettes.map((p) => p.join(',')).toList(),
    );
    await _prefs!.setString('aiProvider', aiProvider);
    await _prefs!.setString('aiBaseUrl', aiBaseUrl);
    await _prefs!.setString('aiModel', aiModel);
  }

  // --- Setters (persist + notify) ------------------------------------------

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    await _savePrefs();
    notifyListeners();
  }

  Future<void> setLocale(String value) async {
    if (!supportedLocales.contains(value)) return;
    locale = value;
    await _savePrefs();
    notifyListeners();
  }

  Future<void> setDefaultPen(PenType pen) async {
    defaultPen = pen;
    await _savePrefs();
    notifyListeners();
  }

  Future<void> setDefaultColor(int color) async {
    defaultColor = color;
    await _savePrefs();
    notifyListeners();
  }

  Future<void> setDefaultWidth(double width) async {
    defaultWidth = width;
    await _savePrefs();
    notifyListeners();
  }

  Future<void> setToolbarPosition(String position) async {
    toolbarPosition = position;
    await _savePrefs();
    notifyListeners();
  }

  Future<void> addSavedPalette(List<int> palette) async {
    savedPalettes = [...savedPalettes, List<int>.from(palette)];
    await _savePrefs();
    notifyListeners();
  }

  Future<void> removeSavedPalette(int index) async {
    if (index < 0 || index >= savedPalettes.length) return;
    savedPalettes = List<List<int>>.from(savedPalettes)..removeAt(index);
    await _savePrefs();
    notifyListeners();
  }

  // --- AI config -----------------------------------------------------------

  Future<void> setAiProvider(String provider) async {
    if (!aiProviders.contains(provider)) return;
    aiProvider = provider;
    // Reset the base URL to the provider default when switching providers.
    if ((defaultBaseUrls[provider] ?? '').isNotEmpty) {
      aiBaseUrl = defaultBaseUrls[provider]!;
    }
    await _savePrefs();
    notifyListeners();
  }

  Future<void> setAiBaseUrl(String url) async {
    aiBaseUrl = url.trim();
    await _savePrefs();
    notifyListeners();
  }

  Future<void> setAiModel(String model) async {
    aiModel = model.trim();
    await _savePrefs();
    notifyListeners();
  }

  /// Stores the key in secure storage only. Never log the value.
  Future<void> setAiApiKey(String key) async {
    aiApiKey = key.trim().isEmpty ? null : key.trim();
    if (aiApiKey == null) {
      await _secure.delete(key: 'aiApiKey');
    } else {
      await _secure.write(key: 'aiApiKey', value: aiApiKey);
    }
    notifyListeners();
  }

  Future<void> clearAiApiKey() => setAiApiKey('');

  bool get aiConfigured =>
      aiApiKey != null && aiApiKey!.isNotEmpty && aiBaseUrl.isNotEmpty;
}
