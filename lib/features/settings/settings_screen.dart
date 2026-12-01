/// SettingsScreen: theme, language, drawing defaults, saved palettes,
/// AI provider config (key in secure storage), storage info, about.
///
/// Every control works: theme/locale apply immediately via
/// [SettingsService]; the AI "test connection" button does a real HTTP GET
/// to `<baseUrl>/models` with the key and reports success/failure honestly.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../../core/localization/app_strings.dart';
import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';
import '../../core/services/settings_service.dart';
import '../export/export_panel.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _baseUrlController;
  late final TextEditingController _modelController;
  late final TextEditingController _apiKeyController;
  bool _showKey = false;
  bool _testing = false;
  String? _testResult;
  int _boardsCount = 0;

  @override
  void initState() {
    super.initState();
    final settings = context.read<SettingsService>();
    _baseUrlController = TextEditingController(text: settings.aiBaseUrl);
    _modelController = TextEditingController(text: settings.aiModel);
    _apiKeyController = TextEditingController(text: settings.aiApiKey ?? '');
    _loadStorageInfo();
  }

  Future<void> _loadStorageInfo() async {
    final boards = await BoardStore().listBoards();
    if (!mounted) return;
    setState(() => _boardsCount = boards.length);
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _modelController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  String _t(String key, String locale) => AppStrings.t(key, locale);

  Future<void> _testConnection() async {
    final settings = context.read<SettingsService>();
    final locale = settings.locale;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final baseUrl = settings.aiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
      if (baseUrl.isEmpty) throw const FormatException('empty base URL');
      final uri = Uri.parse('$baseUrl/models');
      final response = await http.get(
        uri,
        headers: {
          if (settings.aiApiKey != null && settings.aiApiKey!.isNotEmpty)
            'Authorization': 'Bearer ${settings.aiApiKey}',
        },
      ).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() {
        _testResult = response.statusCode >= 200 && response.statusCode < 300
            ? _t('connectionOk', locale)
            : '${_t('connectionFailed', locale)} (HTTP ${response.statusCode})';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testResult = '${_t('connectionFailed', locale)} ($e)';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _clearCache() async {
    final tmp = await Directory.systemTemp.list().toList();
    var removed = 0;
    for (final entity in tmp) {
      if (entity.path.contains('smartboard') || entity.path.endsWith('.sboard')) {
        try {
          await entity.delete(recursive: true);
          removed++;
        } catch (_) {}
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${AppStrings.t('cacheCleared', context.read<SettingsService>().locale)} ($removed)',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final locale = settings.locale;

    return Scaffold(
      appBar: AppBar(title: Text(_t('settings', locale))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _sectionTitle(_t('theme', locale)),
          RadioListTile<ThemeMode>(
            title: Text(_t('lightMode', locale)),
            value: ThemeMode.light,
            groupValue: settings.themeMode,
            onChanged: (v) => v != null ? settings.setThemeMode(v) : null,
          ),
          RadioListTile<ThemeMode>(
            title: Text(_t('darkMode', locale)),
            value: ThemeMode.dark,
            groupValue: settings.themeMode,
            onChanged: (v) => v != null ? settings.setThemeMode(v) : null,
          ),
          RadioListTile<ThemeMode>(
            title: Text(_t('systemTheme', locale)),
            value: ThemeMode.system,
            groupValue: settings.themeMode,
            onChanged: (v) => v != null ? settings.setThemeMode(v) : null,
          ),
          const Divider(),
          _sectionTitle(_t('language', locale)),
          for (final entry in const [
            ('ar', 'العربية'),
            ('en', 'English'),
            ('fr', 'Français'),
          ])
            RadioListTile<String>(
              title: Text(entry.$2),
              value: entry.$1,
              groupValue: settings.locale,
              onChanged: (v) => v != null ? settings.setLocale(v) : null,
            ),
          const Divider(),
          _sectionTitle(_t('defaultPen', locale)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DropdownButtonFormField<PenType>(
              value: settings.defaultPen,
              decoration: InputDecoration(labelText: _t('pen', locale)),
              items: PenType.values
                  .map(
                    (pen) => DropdownMenuItem(
                      value: pen,
                      child: Text(_t(pen.name, locale)),
                    ),
                  )
                  .toList(),
              onChanged: (v) => v != null ? settings.setDefaultPen(v) : null,
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            title: Text(_t('defaultColor', locale)),
            trailing: CircleAvatar(
              backgroundColor: Color(settings.defaultColor),
            ),
            onTap: () => _showColorPicker(settings),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: Text(_t('defaultWidth', locale))),
                Expanded(
                  child: Slider(
                    value: settings.defaultWidth,
                    min: 1,
                    max: 24,
                    divisions: 23,
                    label: settings.defaultWidth.toStringAsFixed(0),
                    onChanged: settings.setDefaultWidth,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: Text(_t('toolbarPosition', locale))),
                DropdownButton<String>(
                  value: settings.toolbarPosition,
                  items: const [
                    DropdownMenuItem(value: 'bottom', child: Text('Bottom')),
                    DropdownMenuItem(value: 'left', child: Text('Left')),
                    DropdownMenuItem(value: 'right', child: Text('Right')),
                  ],
                  onChanged: (v) =>
                      v != null ? settings.setToolbarPosition(v) : null,
                ),
              ],
            ),
          ),
          _sectionTitle(_t('savedPalettes', locale)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < settings.savedPalettes.length; i++)
                  _paletteChip(settings.savedPalettes[i], () {
                    settings.removeSavedPalette(i);
                  }),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: Text(_t('addCurrentColor', locale)),
                  onPressed: () {
                    settings.addSavedPalette([
                      settings.defaultColor,
                      0xFFE53935,
                      0xFF1E88E5,
                      0xFF43A047,
                    ]);
                  },
                ),
              ],
            ),
          ),
          const Divider(),
          _sectionTitle(_t('aiAssistant', locale)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DropdownButtonFormField<String>(
              value: settings.aiProvider,
              decoration:
                  InputDecoration(labelText: _t('aiProvider', locale)),
              items: SettingsService.aiProviders
                  .map(
                    (p) => DropdownMenuItem(value: p, child: Text(p)),
                  )
                  .toList(),
              onChanged: (v) {
                if (v == null) return;
                settings.setAiProvider(v).then((_) {
                  _baseUrlController.text = settings.aiBaseUrl;
                });
              },
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _baseUrlController,
              decoration: InputDecoration(
                labelText: _t('aiBaseUrl', locale),
                border: const OutlineInputBorder(),
              ),
              onChanged: settings.setAiBaseUrl,
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _modelController,
              decoration: InputDecoration(
                labelText: _t('aiModel', locale),
                border: const OutlineInputBorder(),
              ),
              onChanged: settings.setAiModel,
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _apiKeyController,
              obscureText: !_showKey,
              decoration: InputDecoration(
                labelText: _t('aiApiKey', locale),
                border: const OutlineInputBorder(),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: Icon(
                        _showKey ? Icons.visibility_off : Icons.visibility,
                      ),
                      onPressed: () => setState(() => _showKey = !_showKey),
                    ),
                    IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: _t('clearKey', locale),
                      onPressed: () {
                        _apiKeyController.clear();
                        settings.clearAiApiKey();
                      },
                    ),
                  ],
                ),
              ),
              onChanged: settings.setAiApiKey,
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                FilledButton.icon(
                  onPressed: _testing ? null : _testConnection,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_outlined),
                  label: Text(_t('testConnection', locale)),
                ),
                const SizedBox(width: 12),
                if (_testResult != null)
                  Expanded(
                    child: Text(
                      _testResult!,
                      style: TextStyle(
                        color: _testResult == _t('connectionOk', locale)
                            ? Colors.green
                            : Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (!settings.aiConfigured)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                _t('aiNotConfigured', locale),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.secondary,
                ),
              ),
            ),
          const Divider(),
          _sectionTitle(_t('storage', locale)),
          ListTile(
            title: Text(_t('boardsCount', locale)),
            trailing: Text('$_boardsCount'),
          ),
          ListTile(
            title: Text(_t('clearCache', locale)),
            trailing: const Icon(Icons.cleaning_services_outlined),
            onTap: _clearCache,
          ),
          const Divider(),
          buildBackupSection(),
          const Divider(),
          _sectionTitle(_t('about', locale)),
          ListTile(
            title: Text(_t('appTitle', locale)),
            subtitle: Text('${_t('version', locale)} 1.0.0'),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      );

  Widget _paletteChip(List<int> palette, VoidCallback onDelete) => Chip(
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final colorValue in palette)
              Container(
                width: 16,
                height: 16,
                margin: const EdgeInsets.only(right: 2),
                decoration: BoxDecoration(
                  color: Color(colorValue),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.grey),
                ),
              ),
          ],
        ),
        deleteIcon: const Icon(Icons.close, size: 16),
        onDeleted: onDelete,
      );

  void _showColorPicker(SettingsService settings) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final colorValue in SettingsService.defaultPalette)
                GestureDetector(
                  onTap: () {
                    settings.setDefaultColor(colorValue);
                    Navigator.of(context).pop();
                  },
                  child: CircleAvatar(
                    backgroundColor: Color(colorValue),
                    radius: 20,
                    child: settings.defaultColor == colorValue
                        ? Icon(
                            Icons.check,
                            color: colorValue == 0xFFFFFFFF
                                ? Colors.black
                                : Colors.white,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
