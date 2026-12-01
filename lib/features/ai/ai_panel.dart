/// AI assistant panel: a full [AiAssistantScreen] opened from the board
/// (via [AiAssistantScreen.open] or the [AiPanelLauncher] used as the
/// ToolRegistry panel for the "AI Assistant" tool).
///
/// Every AI action is a real [AiService.chat] call with a built prompt +
/// the serialized board text. Each call shows loading, the model +
/// provider that answered, and the exact error reason on failure.
/// Without a configured key ([SettingsService.aiConfigured] == false)
/// the AI actions are disabled and a "not configured" card links to
/// Settings — but the offline helpers (local summary, shape cleanup)
/// stay available and are labeled offline.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/localization/app_strings.dart';
import '../../core/models/board_models.dart';
import '../../core/services/ai_service.dart';
import '../../core/services/settings_service.dart';
import '../board/board_controller.dart';
import 'ai_parsers.dart';
import 'board_context.dart';

const _uuid = Uuid();

enum _ResultKind { text, questions, corrections, mindmap }

/// Launcher widget used as the ToolRegistry panel for the AI tool: when
/// the host renders the active tool's panel, the assistant screen opens.
/// (BoardScreen currently renders toolbar chips only; the overflow menu's
/// "AI Assistant" entry should call [AiAssistantScreen.open] directly.)
class AiPanelLauncher extends StatefulWidget {
  const AiPanelLauncher({super.key, required this.controller});

  final BoardController controller;

  @override
  State<AiPanelLauncher> createState() => _AiPanelLauncherState();
}

class _AiPanelLauncherState extends State<AiPanelLauncher> {
  var _opened = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_opened && mounted) {
        _opened = true;
        AiAssistantScreen.open(context, widget.controller);
      }
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class AiAssistantScreen extends StatefulWidget {
  const AiAssistantScreen({super.key, required this.controller});

  final BoardController controller;

  /// Opens the assistant as a full screen.
  static Future<void> open(
    BuildContext context,
    BoardController controller,
  ) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AiAssistantScreen(controller: controller),
        ),
      );

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends State<AiAssistantScreen> {
  late final AiService _service;
  String _locale = 'ar';
  String _level = 'student';
  bool _allPages = false;

  bool _busy = false;
  String? _modelLine;
  String? _error;
  String? _result;
  String? _resultTitle;
  _ResultKind _kind = _ResultKind.text;
  List<String> _questions = [];
  List<Correction> _corrections = [];
  MindMapData? _mindMap;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    _service = AiService(settings: context.read<SettingsService>());
  }

  String _t(String key) => AppStrings.t(key, _locale);

  String get _answerLanguage => switch (_locale) {
        'ar' => 'Arabic',
        'fr' => 'French',
        _ => 'English',
      };

  BoardDocument? get _doc => widget.controller.currentBoard;

  String get _boardText {
    final doc = _doc;
    if (doc == null || doc.pages.isEmpty) return '';
    return boardToText(doc, includeAllPages: _allPages);
  }

  bool get _boardHasContent {
    final doc = _doc;
    if (doc == null) return false;
    return doc.pages.any((p) => p.elements.isNotEmpty);
  }

  String _localizedError(AiException e) {
    final key = switch (e.kind) {
      AiExceptionKind.unauthorized => 'aiErrUnauthorized',
      AiExceptionKind.notFound => 'aiErrNotFound',
      AiExceptionKind.rateLimited => 'aiErrRateLimited',
      AiExceptionKind.httpError => 'aiErrHttp',
      AiExceptionKind.network => 'aiErrNetwork',
      AiExceptionKind.timeout => 'aiErrTimeout',
      AiExceptionKind.emptyResponse => 'aiErrEmpty',
      AiExceptionKind.badResponse => 'aiErrBadResponse',
    };
    final base = _t(key);
    return e.detail.isEmpty ? base : '$base\n${e.detail}';
  }

  void _setRunning() {
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
      _resultTitle = null;
      _questions = [];
      _corrections = [];
      _mindMap = null;
      _offline = false;
      _modelLine = null;
    });
  }

  void _setModelLine() {
    _modelLine = '${_t('aiAnsweredBy')} ${_service.model} · '
        '${_service.provider}';
  }

  /// Runs one AI call and parses the answer according to [kind].
  /// On failure the exact reason is shown; nothing fails silently.
  Future<void> _runAi({
    required String systemPrompt,
    required String userPrompt,
    required _ResultKind kind,
    String? resultTitleKey,
  }) async {
    if (_busy) return;
    _setRunning();
    try {
      final answer = await _service.chat(
        [
          {'role': 'user', 'content': userPrompt},
        ],
        systemPrompt: systemPrompt,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _kind = kind;
        _resultTitleKey(resultTitleKey);
        _setModelLine();
        switch (kind) {
          case _ResultKind.text:
            _result = answer;
          case _ResultKind.questions:
            _questions = parseQuestions(answer);
            _result = answer;
          case _ResultKind.corrections:
            _corrections = parseCorrections(answer) ?? [];
            _result = answer;
          case _ResultKind.mindmap:
            _mindMap = parseMindMap(answer);
            _result = answer;
        }
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _localizedError(e);
        _modelLine = '${_service.model} · ${_service.provider}';
      });
    }
  }

  void _resultTitleKey(String? key) {
    _resultTitle = key == null ? _t('aiResult') : _t(key);
  }

  // --- AI actions ----------------------------------------------------------

  Future<void> _explainBoard() async {
    final text = _boardText;
    if (text.trim().isEmpty || !_boardHasContent) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    await _runAi(
      systemPrompt: 'You are a patient tutor. Explain whiteboard content '
          'in plain, clear language. Answer in $_answerLanguage.',
      userPrompt: 'Explain this whiteboard in plain language:\n\n$text',
      kind: _ResultKind.text,
      resultTitleKey: 'aiExplainBoard',
    );
  }

  Future<void> _solveStepByStep() async {
    final doc = _doc;
    if (doc == null || !_boardHasContent) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    final math = extractMathExpressions(doc);
    if (math.isEmpty) {
      setState(() => _error = _t('aiNoMathFound'));
      return;
    }
    await _runAi(
      systemPrompt: 'You are a math tutor. Solve step by step, showing '
          'each step clearly. Answer in $_answerLanguage.',
      userPrompt: 'Solve these step by step:\n'
          '${math.map((m) => '- $m').join('\n')}\n\n'
          'Board context:\n$_boardText',
      kind: _ResultKind.text,
      resultTitleKey: 'aiSolveSteps',
    );
  }

  Future<void> _summarizeNotes() async {
    final text = _boardText;
    if (text.trim().isEmpty || !_boardHasContent) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    await _runAi(
      systemPrompt: 'You summarize notes concisely, keeping the key '
          'ideas. Answer in $_answerLanguage.',
      userPrompt: 'Summarize these notes:\n\n$text',
      kind: _ResultKind.text,
      resultTitleKey: 'aiSummarizeNotes',
    );
  }

  Future<void> _makeMindMap() async {
    final text = _boardText;
    if (text.trim().isEmpty || !_boardHasContent) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    await _runAi(
      systemPrompt: 'You turn notes into a mind map. Reply with ONLY a '
          'JSON object, no prose: {"central": "<central idea>", '
          '"branches": ["<branch>", ...]} with 4 to 8 branches. '
          'Answer in $_answerLanguage.',
      userPrompt: 'Turn these notes into a mind map:\n\n$text',
      kind: _ResultKind.mindmap,
      resultTitleKey: 'aiMindMap',
    );
  }

  Future<void> _generateQuestions() async {
    final text = _boardText;
    if (text.trim().isEmpty || !_boardHasContent) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    await _runAi(
      systemPrompt: 'You write quiz questions from notes. Reply with a '
          'JSON array of exactly 5 question strings, nothing else. '
          'Questions in $_answerLanguage.',
      userPrompt: 'Write 5 questions about these notes:\n\n$text',
      kind: _ResultKind.questions,
      resultTitleKey: 'aiQuestionsTitle',
    );
  }

  Future<void> _correctLanguage() async {
    final texts = _targetTextElements();
    if (texts.isEmpty) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    final listed = texts
        .asMap()
        .entries
        .map((e) => '${e.key}. ${e.value.text}')
        .join('\n');
    await _runAi(
      systemPrompt: 'You correct spelling and grammar. Reply with ONLY a '
          'JSON array, no prose: [{"index": 0, "original": "<exact text>", '
          '"corrected": "<fixed text>"}]. Only include items that need '
          'fixing. Keep the language $_answerLanguage.',
      userPrompt: 'Correct the language of these texts:\n$listed',
      kind: _ResultKind.corrections,
      resultTitleKey: 'aiCorrectionsTitle',
    );
  }

  Future<void> _explainAtLevel() async {
    final text = _boardText;
    if (text.trim().isEmpty || !_boardHasContent) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    final levelHint = switch (_level) {
      'child' => 'Explain as if to a 10-year-old child: very simple '
          'words, short sentences, everyday examples.',
      'expert' => 'Explain as if to an expert: precise terminology, '
          'depth, and nuance.',
      _ => 'Explain as if to a student: clear definitions and '
          'examples, no assumed prior knowledge.',
    };
    await _runAi(
      systemPrompt: 'You are a tutor who adapts to the listener. '
          '$levelHint Answer in $_answerLanguage.',
      userPrompt: 'Explain this whiteboard:\n\n$text',
      kind: _ResultKind.text,
      resultTitleKey: 'aiExplainLevel',
    );
  }

  List<TextElement> _targetTextElements() {
    final elements = widget.controller.elements;
    final selected = widget.controller.selectedIds;
    final texts = elements.whereType<TextElement>().toList();
    if (selected.isEmpty) return texts;
    final selectedTexts =
        texts.where((e) => selected.contains(e.id)).toList();
    return selectedTexts.isEmpty ? texts : selectedTexts;
  }

  // --- Offline helpers -----------------------------------------------------

  void _localSummary() {
    final doc = _doc;
    if (doc == null || !_boardHasContent) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    final text = doc.pages
        .expand((p) => p.elements)
        .whereType<TextElement>()
        .map((e) => e.text)
        .where((t) => t.trim().isNotEmpty)
        .join('\n');
    final summary = summarizeLocally(text);
    setState(() {
      _busy = false;
      _error = null;
      _kind = _ResultKind.text;
      _resultTitle = _t('aiOfflineSummaryLabel');
      _result = summary.isEmpty ? _t('aiEmptyBoard') : summary;
      _questions = [];
      _corrections = [];
      _mindMap = null;
      _offline = true;
      _modelLine = null;
    });
  }

  void _cleanupShapes() {
    final page = widget.controller.currentPage;
    final strokes = page.elements.whereType<StrokeElement>().toList();
    if (strokes.isEmpty) {
      setState(() => _error = _t('aiNoContent'));
      return;
    }
    final result = detectShapesLocally(strokes);
    final strokeIds = strokes.map((s) => s.id).toList();
    widget.controller.removeElements(strokeIds);
    for (final element in result.elements) {
      widget.controller.addElement(element);
    }
    setState(() {
      _busy = false;
      _error = null;
      _kind = _ResultKind.text;
      _resultTitle = _t('aiCleanupDone');
      _result = '${_t('aiCleanupDone')}: '
          '${result.totalSnapped} shapes snapped '
          '(${result.linesSnapped} lines, '
          '${result.circlesSnapped} circles, '
          '${result.rectsSnapped} rectangles), '
          '${result.strokesSimplified} strokes simplified.';
      _questions = [];
      _corrections = [];
      _mindMap = null;
      _offline = true;
      _modelLine = null;
    });
  }

  // --- Insert / apply ------------------------------------------------------

  double _nextInsertY() {
    var maxY = 0.0;
    for (final e in widget.controller.elements) {
      final bottom = e.y + (e.height > 0 ? e.height : 60);
      if (bottom > maxY) maxY = bottom;
    }
    return maxY + 60;
  }

  void _insertAsText(String text) {
    final lines = text.split('\n').length;
    widget.controller.addElement(
      TextElement(
        id: _uuid.v4(),
        x: 120,
        y: _nextInsertY(),
        width: 700,
        height: (lines * 30 + 48).toDouble().clamp(60, 1200),
        text: text,
        fontSize: 24,
      ),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('aiInserted'))),
    );
  }

  void _insertMindMap() {
    final mindMap = _mindMap;
    if (mindMap == null) return;
    widget.controller.addElement(buildMindMapElement(mindMap));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('aiInserted'))),
    );
  }

  void _applyCorrections() {
    final texts = _targetTextElements();
    var applied = 0;
    for (final correction in _corrections) {
      TextElement? target;
      if (correction.index != null &&
          correction.index! >= 0 &&
          correction.index! < texts.length) {
        target = texts[correction.index!];
      } else {
        for (final element in texts) {
          if (element.text.trim() == correction.original.trim()) {
            target = element;
            break;
          }
        }
      }
      if (target != null) {
        widget.controller.updateElementWithHistory(
          target.copyWith(text: correction.corrected),
        );
        applied++;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          applied > 0 ? _t('aiApplied') : _t('aiNoCorrections'),
        ),
      ),
    );
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('aiCopied'))),
    );
  }

  // --- UI ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    _locale = settings.locale;
    final configured = settings.aiConfigured;

    return Scaffold(
      appBar: AppBar(title: Text(_t('aiAssistant'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!configured) _notConfiguredCard(),
          _sectionTitle(_t('aiAssistant')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _actionButton(
                icon: Icons.lightbulb_outline,
                label: _t('aiExplainBoard'),
                enabled: configured && !_busy,
                onPressed: _explainBoard,
              ),
              _actionButton(
                icon: Icons.calculate_outlined,
                label: _t('aiSolveSteps'),
                enabled: configured && !_busy,
                onPressed: _solveStepByStep,
              ),
              _actionButton(
                icon: Icons.summarize_outlined,
                label: _t('aiSummarizeNotes'),
                enabled: configured && !_busy,
                onPressed: _summarizeNotes,
              ),
              _actionButton(
                icon: Icons.account_tree_outlined,
                label: _t('aiMindMap'),
                enabled: configured && !_busy,
                onPressed: _makeMindMap,
              ),
              _actionButton(
                icon: Icons.quiz_outlined,
                label: _t('aiGenerateQuestions'),
                enabled: configured && !_busy,
                onPressed: _generateQuestions,
              ),
              _actionButton(
                icon: Icons.spellcheck_outlined,
                label: _t('aiCorrectLanguage'),
                enabled: configured && !_busy,
                onPressed: _correctLanguage,
              ),
              _actionButton(
                icon: Icons.school_outlined,
                label: _t('aiExplainLevel'),
                enabled: configured && !_busy,
                onPressed: _explainAtLevel,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(_t('aiSelectLevel'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in const {
                'child': 'aiLevelChild',
                'student': 'aiLevelStudent',
                'expert': 'aiLevelExpert',
              }.entries)
                ChoiceChip(
                  label: Text(_t(entry.value)),
                  selected: _level == entry.key,
                  onSelected: (_) => setState(() => _level = entry.key),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text(_t('aiCurrentPage')),
                selected: !_allPages,
                onSelected: (_) => setState(() => _allPages = false),
              ),
              ChoiceChip(
                label: Text(_t('aiAllPages')),
                selected: _allPages,
                onSelected: (_) => setState(() => _allPages = true),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _offlineCard(),
          const SizedBox(height: 16),
          if (_busy) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(_t('aiLoading')),
            const SizedBox(height: 16),
          ],
          if (_modelLine != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _modelLine!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (_error != null) _errorCard(),
          if (_result != null || _questions.isNotEmpty || _mindMap != null)
            _resultCard(),
        ],
      ),
    );
  }

  Widget _notConfiguredCard() {
    return Card(
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.warning_amber_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppStrings.t('aiNotConfigured', _locale),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () =>
                  Navigator.of(context).pushNamed('/settings'),
              icon: const Icon(Icons.settings_outlined),
              label: Text(_t('aiOpenSettings')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _offlineCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.wifi_off_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _t('aiOfflineNote'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _localSummary,
                  icon: const Icon(Icons.summarize_outlined),
                  label: Text(_t('aiLocalSummary')),
                ),
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _cleanupShapes,
                  icon: const Icon(Icons.auto_fix_high_outlined),
                  label: Text(_t('aiShapeCleanup')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorCard() {
    return Card(
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline),
            const SizedBox(width: 8),
            Expanded(child: Text(_error!)),
          ],
        ),
      ),
    );
  }

  Widget _resultCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _resultTitle ?? _t('aiResult'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (_offline)
                  Chip(
                    label: Text(_t('aiOfflineSummaryLabel')),
                    avatar: const Icon(Icons.wifi_off, size: 16),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _resultBody(),
            const SizedBox(height: 12),
            _resultActions(),
          ],
        ),
      ),
    );
  }

  Widget _resultBody() {
    switch (_kind) {
      case _ResultKind.questions:
        if (_questions.isEmpty) {
          return SelectableText(_result ?? _t('aiNoQuestions'));
        }
        return Column(
          children: [
            for (var i = 0; i < _questions.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: Text(_questions[i]),
                trailing: IconButton(
                  icon: const Icon(Icons.copy_outlined),
                  tooltip: AppStrings.t('copy', _locale),
                  onPressed: () => _copy(_questions[i]),
                ),
              ),
          ],
        );
      case _ResultKind.corrections:
        if (_corrections.isEmpty) {
          return SelectableText(_result ?? _t('aiNoCorrections'));
        }
        return Column(
          children: [
            for (final correction in _corrections)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  correction.original,
                  style: const TextStyle(
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
                subtitle: Text(correction.corrected),
              ),
          ],
        );
      case _ResultKind.mindmap:
        final mindMap = _mindMap;
        if (mindMap == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_t('aiMindMapFallback')),
              const SizedBox(height: 8),
              SelectableText(_result ?? ''),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.circle),
              title: Text(
                mindMap.central,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final branch in mindMap.branches)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 24),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.subdirectory_arrow_right),
                  title: Text(branch),
                ),
              ),
          ],
        );
      case _ResultKind.text:
        return SelectableText(_result ?? '');
    }
  }

  Widget _resultActions() {
    final actions = <Widget>[];
    switch (_kind) {
      case _ResultKind.text:
        actions.add(
          FilledButton.tonalIcon(
            onPressed: _result == null ? null : () => _copy(_result!),
            icon: const Icon(Icons.copy_outlined),
            label: Text(AppStrings.t('copy', _locale)),
          ),
        );
        if (!_offline) {
          actions.add(
            FilledButton.icon(
              onPressed: _result == null
                  ? null
                  : () => _insertAsText(_result!),
              icon: const Icon(Icons.text_fields_outlined),
              label: Text(_t('aiInsertAsText')),
            ),
          );
        }
      case _ResultKind.questions:
        actions.add(
          FilledButton.icon(
            onPressed: _questions.isEmpty
                ? null
                : () => _insertAsText(
                      _questions
                          .asMap()
                          .entries
                          .map((e) => '${e.key + 1}. ${e.value}')
                          .join('\n'),
                    ),
            icon: const Icon(Icons.text_fields_outlined),
            label: Text(_t('aiInsertAsText')),
          ),
        );
      case _ResultKind.corrections:
        actions.add(
          FilledButton.icon(
            onPressed:
                _corrections.isEmpty ? null : _applyCorrections,
            icon: const Icon(Icons.check_outlined),
            label: Text(_t('aiApply')),
          ),
        );
      case _ResultKind.mindmap:
        if (_mindMap != null) {
          actions.add(
            FilledButton.icon(
              onPressed: _insertMindMap,
              icon: const Icon(Icons.account_tree_outlined),
              label: Text(_t('aiInsertMindMap')),
            ),
          );
        }
        actions.add(
          FilledButton.tonalIcon(
            onPressed: _result == null ? null : () => _copy(_result!),
            icon: const Icon(Icons.copy_outlined),
            label: Text(AppStrings.t('copy', _locale)),
          ),
        );
    }
    return Wrap(spacing: 8, runSpacing: 8, children: actions);
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(title, style: Theme.of(context).textTheme.titleMedium),
    );
  }

  Widget _actionButton({
    required IconData icon,
    required String label,
    required bool enabled,
    required VoidCallback onPressed,
  }) {
    return FilledButton.tonalIcon(
      onPressed: enabled ? onPressed : null,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}
