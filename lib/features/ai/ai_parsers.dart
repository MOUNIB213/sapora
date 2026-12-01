/// Parsers for AI responses + the mind-map element builder (pure Dart).
///
/// The model is asked to answer in JSON for structured results, but models
/// are unreliable — every parser falls back to the raw text so the user
/// always gets something usable. The mind-map node format defined here is
/// the contract the board stores:
///
/// ```json
/// CustomElement(type: 'mindmap', data: {
///   "nodes": [
///     {"id": "n0", "text": "Central idea", "x": 1100, "y": 600,
///      "parentId": null},
///     {"id": "n1", "text": "Branch one", "x": 700, "y": 900,
///      "parentId": "n0"}
///   ],
///   "centralId": "n0"
/// })
/// ```
/// Nodes carry board coordinates (the 2400×1600 board surface) and a
/// parent link; the central node has `parentId: null`.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';

const _uuid = Uuid();

/// One correction from the "correct language" action.
class Correction {
  const Correction({
    required this.original,
    required this.corrected,
    this.index,
  });

  final String original;
  final String corrected;

  /// Index of the source text element (when the model returned one).
  final int? index;
}

/// A parsed mind map: central idea + flat branch list.
class MindMapData {
  const MindMapData({required this.central, required this.branches});

  final String central;
  final List<String> branches;
}

/// Extracts the first JSON object/array from [text] (models often wrap
/// JSON in prose or ```json fences). Returns null when nothing parses.
dynamic _extractJson(String text) {
  var cleaned = text.trim();
  // Strip ```json / ``` fences.
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)\s*```');
  final fenceMatch = fence.firstMatch(cleaned);
  if (fenceMatch != null) cleaned = fenceMatch.group(1) ?? cleaned;
  // Try the whole string, then the first {...} / [...] span.
  for (final candidate in <String>[
    cleaned,
    ...RegExp(r'\{[\s\S]*\}').allMatches(cleaned).map((m) => m.group(0)!),
    ...RegExp(r'\[[\s\S]*\]').allMatches(cleaned).map((m) => m.group(0)!),
  ]) {
    try {
      return jsonDecode(candidate);
    } catch (_) {
      // Try the next candidate.
    }
  }
  return null;
}

/// Parses a mind-map answer: `{"central": "...", "branches": [...]}`.
/// Branches may be strings or `{"text": "..."}` objects. Returns null
/// when the answer has no usable central idea (caller shows raw text).
MindMapData? parseMindMap(String text) {
  final decoded = _extractJson(text);
  if (decoded is! Map) return null;
  final central = decoded['central'];
  if (central is! String || central.trim().isEmpty) return null;
  final branches = <String>[];
  final rawBranches = decoded['branches'];
  if (rawBranches is List) {
    for (final branch in rawBranches) {
      if (branch is String && branch.trim().isNotEmpty) {
        branches.add(branch.trim());
      } else if (branch is Map && branch['text'] is String) {
        final t = (branch['text'] as String).trim();
        if (t.isNotEmpty) branches.add(t);
      }
    }
  }
  return MindMapData(central: central.trim(), branches: branches);
}

/// Lays out [mindMap] as a `CustomElement` of type 'mindmap' on the board:
/// the central node at ([centerX], [centerY]) with branches fanned out
/// in a row below it. Node coordinates are board coordinates.
CustomElement buildMindMapElement(
  MindMapData mindMap, {
  double centerX = 1200,
  double centerY = 500,
}) {
  final nodes = <Map<String, dynamic>>[];
  const centralId = 'n0';
  nodes.add({
    'id': centralId,
    'text': mindMap.central,
    'x': centerX,
    'y': centerY,
    'parentId': null,
  });
  final count = mindMap.branches.length;
  for (var i = 0; i < count; i++) {
    // Spread branches across the board width, centered under the hub.
    final spread = math.min(count, 6);
    final col = i % spread;
    final row = i ~/ spread;
    final rowCount = math.min(count - row * spread, spread);
    final x = centerX +
        (col - (rowCount - 1) / 2) * 320.0 -
        110; // node box is ~220 wide
    final y = centerY + 260.0 + row * 220.0;
    nodes.add({
      'id': 'n${i + 1}',
      'text': mindMap.branches[i],
      'x': x,
      'y': y,
      'parentId': centralId,
    });
  }
  final minX = nodes.map((n) => (n['x'] as num).toDouble()).reduce(math.min);
  final maxX = nodes.map((n) => (n['x'] as num).toDouble()).reduce(math.max);
  final minY = nodes.map((n) => (n['y'] as num).toDouble()).reduce(math.min);
  final maxY = nodes.map((n) => (n['y'] as num).toDouble()).reduce(math.max);
  return CustomElement(
    id: _uuid.v4(),
    type: 'mindmap',
    x: minX,
    y: minY,
    width: (maxX - minX) + 220,
    height: (maxY - minY) + 90,
    data: {'nodes': nodes, 'centralId': centralId},
  );
}

/// Parses a questions answer: a JSON array of strings, or a numbered /
/// bulleted list. Returns the raw lines when nothing structured is found.
List<String> parseQuestions(String text) {
  final decoded = _extractJson(text);
  if (decoded is List) {
    final questions = decoded
        .whereType<String>()
        .map((q) => q.trim())
        .where((q) => q.isNotEmpty)
        .toList();
    if (questions.isNotEmpty) return questions;
  }
  if (decoded is Map && decoded['questions'] is List) {
    final questions = (decoded['questions'] as List)
        .whereType<String>()
        .map((q) => q.trim())
        .where((q) => q.isNotEmpty)
        .toList();
    if (questions.isNotEmpty) return questions;
  }
  final lines = <String>[];
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim().replaceAll(
          RegExp(r'^(\d+[.)]\s*|[-•*]\s*|Q\d*[:.)]\s*)'),
          '',
        );
    if (line.length > 3 && line.endsWith('?')) lines.add(line);
  }
  if (lines.isNotEmpty) return lines;
  // Last resort: non-empty lines, so the user still sees the answer.
  return text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
}

/// Parses a corrections answer: a JSON array of
/// `{"original": "...", "corrected": "...", "index": n?}`.
/// Returns null when the answer is not structured JSON (caller shows the
/// raw text instead of a diff list).
List<Correction>? parseCorrections(String text) {
  final decoded = _extractJson(text);
  final list = decoded is List
      ? decoded
      : (decoded is Map && decoded['corrections'] is List
          ? decoded['corrections'] as List
          : null);
  if (list == null) return null;
  final corrections = <Correction>[];
  for (final item in list) {
    if (item is! Map) continue;
    final original = item['original'];
    final corrected = item['corrected'];
    if (original is String &&
        corrected is String &&
        original.trim().isNotEmpty &&
        corrected.trim().isNotEmpty &&
        original != corrected) {
      corrections.add(
        Correction(
          original: original.trim(),
          corrected: corrected.trim(),
          index: (item['index'] as num?)?.toInt(),
        ),
      );
    }
  }
  return corrections.isEmpty ? null : corrections;
}
