/// Board-context builders for the AI assistant (pure Dart, unit-testable).
///
/// [boardToText] serializes a board into compact text the model can read.
/// [summarizeLocally] is an offline extractive summary — it never calls
/// any API and its output must always be labeled "offline summary".
/// [extractMathExpressions] finds math on the board.
/// [detectShapesLocally] cleans up freehand strokes offline: it simplifies
/// them with Ramer–Douglas–Peucker and snaps near-lines / near-circles /
/// near-rectangles to real [ShapeElement]s.
library;

import 'dart:math' as math;

import 'dart:ui' show Offset;
import 'package:uuid/uuid.dart';

import '../../core/models/board_models.dart';

const _uuid = Uuid();

/// Serializes the current page of [doc] — or all pages when
/// [includeAllPages] is true — into a compact text description for the AI.
///
/// - Text elements appear verbatim.
/// - Shapes appear as `shape: circle at (x,y)` (position rounded).
/// - Strokes are counted per pen type, e.g. `12 pen strokes`.
/// - Equations appear as TeX.
/// - Tables appear as markdown-ish rows.
String boardToText(BoardDocument doc, {bool includeAllPages = false}) {
  final buffer = StringBuffer('Board "${doc.title}"');
  final pages = includeAllPages
      ? doc.pages
      : (doc.pages.isEmpty ? const <BoardPage>[] : [doc.currentPage]);
  if (pages.isEmpty) {
    buffer.writeln('\n(empty board)');
    return buffer.toString();
  }
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    if (includeAllPages) {
      buffer.writeln('\n--- Page ${i + 1}: ${page.title} ---');
    }
    buffer.write(pageToText(page));
  }
  return buffer.toString();
}

/// Serializes one page into compact text.
String pageToText(BoardPage page) {
  final buffer = StringBuffer();
  final strokeCounts = <String, int>{};
  var shapeCount = 0;

  for (final element in page.elements) {
    switch (element) {
      case TextElement(text: final text):
        if (text.trim().isNotEmpty) {
          buffer.writeln('text: $text');
        }
      case ShapeElement(shapeKind: final kind, x: final x, y: final y):
        shapeCount++;
        buffer.writeln(
          'shape: $kind at (${x.round()}, ${y.round()})',
        );
      case StrokeElement(pen: final pen):
        strokeCounts[pen.name] = (strokeCounts[pen.name] ?? 0) + 1;
      case ImageElement(originalName: final name, imagePath: final path):
        buffer.writeln('image: ${name ?? path}');
      case CustomElement(type: final type, data: final data):
        buffer.write(_customElementToText(type, data));
    }
  }

  for (final entry in strokeCounts.entries) {
    buffer.writeln('${entry.value} ${entry.key} strokes');
  }
  if (shapeCount == 0 && strokeCounts.isEmpty) {
    // Keep the shape/stroke lines out when there is nothing to report;
    // text-only pages stay clean.
  }
  return buffer.toString();
}

String _customElementToText(String type, Map<String, dynamic> data) {
  final buffer = StringBuffer();
  switch (type) {
    case 'equation':
      final tex = data['tex'] ?? data['text'] ?? data['latex'] ?? '';
      if (tex is String && tex.trim().isNotEmpty) {
        buffer.writeln('equation: \$$tex\$');
      } else {
        buffer.writeln('equation: (empty)');
      }
    case 'table':
      buffer.writeln('table:');
      final rows = data['rows'];
      if (rows is List) {
        for (final row in rows) {
          if (row is List) {
            buffer.writeln('| ${row.map((c) => '$c').join(' | ')} |');
          } else if (row is Map) {
            buffer.writeln('| ${row.values.map((c) => '$c').join(' | ')} |');
          }
        }
      } else if (data['cells'] is List) {
        // Flat cell list with a column count, if a table phase stored it.
        final cells = (data['cells'] as List).map((c) => '$c').toList();
        final columns = (data['columns'] as num?)?.toInt() ?? 0;
        if (columns > 0) {
          for (var i = 0; i < cells.length; i += columns) {
            final chunk = cells.sublist(
              i,
              math.min(i + columns, cells.length),
            );
            buffer.writeln('| ${chunk.join(' | ')} |');
          }
        } else {
          buffer.writeln('| ${cells.join(' | ')} |');
        }
      }
    case 'mindmap':
      final nodes = data['nodes'];
      if (nodes is List) {
        final texts = nodes
            .whereType<Map>()
            .map((n) => n['text'])
            .whereType<String>()
            .where((t) => t.trim().isNotEmpty)
            .toList();
        if (texts.isNotEmpty) {
          buffer.writeln('mind map: ${texts.join(' > ')}');
        }
      }
    case 'graph':
      buffer.writeln(
        'graph: ${data['title'] ?? data['expression'] ?? ''}'.trim(),
      );
    default:
      final label = data['text'] ?? data['title'] ?? data['label'] ?? '';
      if (label is String && label.trim().isNotEmpty) {
        buffer.writeln('$type: $label');
      } else {
        buffer.writeln('$type element');
      }
  }
  return buffer.toString();
}

/// Offline extractive summary: picks up to [maxSentences] sentences with
/// the highest keyword frequency. Pure local computation — never calls an
/// API. Callers must label the result as an "offline summary".
String summarizeLocally(String text, {int maxSentences = 5}) {
  final sentences = _splitSentences(text);
  if (sentences.isEmpty) return '';
  if (sentences.length <= maxSentences) return sentences.join(' ');

  // Word frequency over content words (skip short/stop words).
  final frequencies = <String, int>{};
  for (final sentence in sentences) {
    for (final word in _words(sentence)) {
      if (_isStopWord(word)) continue;
      frequencies[word] = (frequencies[word] ?? 0) + 1;
    }
  }
  if (frequencies.isEmpty) {
    return sentences.take(maxSentences).join(' ');
  }

  final scored = <({int index, String sentence, double score})>[];
  for (var i = 0; i < sentences.length; i++) {
    final sentence = sentences[i];
    var score = 0.0;
    var hits = 0;
    for (final word in _words(sentence)) {
      final freq = frequencies[word];
      if (freq != null) {
        score += freq;
        hits++;
      }
    }
    // Slight preference for earlier sentences on ties (they usually
    // introduce the topic), and for sentences with several keywords.
    if (hits > 0) {
      score = score / math.sqrt(sentence.length) + (hits * 0.2);
      scored.add((index: i, sentence: sentence, score: score));
    }
  }
  if (scored.isEmpty) return sentences.take(maxSentences).join(' ');
  scored.sort((a, b) => b.score.compareTo(a.score));
  final picked = scored.take(maxSentences).toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  return picked.map((e) => e.sentence).join(' ');
}

List<String> _splitSentences(String text) {
  return text
      .split(RegExp(r'(?<=[.!?؟])\s+|\n+'))
      .map((s) => s.trim())
      .where((s) => s.length > 1)
      .toList();
}

List<String> _words(String sentence) {
  return sentence
      .toLowerCase()
      .split(RegExp(r"[^\p{L}\p{N}']+", unicode: true))
      .where((w) => w.length > 2)
      .toList();
}

bool _isStopWord(String word) {
  // Small multilingual stop-word set (ar/en/fr) for the frequency count.
  const stopWords = {
    'the', 'and', 'for', 'with', 'that', 'this', 'from', 'are', 'was',
    'were', 'has', 'have', 'had', 'but', 'not', 'you', 'your', 'they',
    'their', 'them', 'then', 'than', 'when', 'which', 'what', 'also',
    'into', 'about', 'after', 'before', 'over', 'under', 'between',
    'les', 'des', 'une', 'dans', 'pour', 'avec', 'que', 'qui', 'sur',
    'est', 'sont', 'aux', 'par', 'pas', 'plus', 'comme', 'mais',
    'من', 'في', 'على', 'إلى', 'أن', 'ما', 'هذا', 'هذه', 'كان', 'كانت',
    'مع', 'بعد', 'قبل', 'بين', 'عند', 'غير', 'كل', 'أو',
  };
  return stopWords.contains(word);
}

/// Finds math expressions on the board: TeX from 'equation' custom
/// elements plus `$...$` / `\(...\)` / math-looking text elements
/// (containing `=` with operators, `^`, `√`, `∫`, `π`, …).
List<String> extractMathExpressions(BoardDocument doc) {
  final found = <String>[];
  final pages = doc.pages.isEmpty ? const <BoardPage>[] : [doc.currentPage];
  for (final page in pages) {
    for (final element in page.elements) {
      if (element is CustomElement && element.type == 'equation') {
        final tex = element.data['tex'] ??
            element.data['latex'] ??
            element.data['text'];
        if (tex is String && tex.trim().isNotEmpty) {
          found.add(tex.trim());
        }
      } else if (element is TextElement) {
        found.addAll(_mathInText(element.text));
      }
    }
  }
  return found;
}

List<String> _mathInText(String text) {
  final found = <String>[];
  // $...$ and \(...\) TeX spans.
  for (final match in RegExp(r'\$(.+?)\$').allMatches(text)) {
    final inner = match.group(1)?.trim();
    if (inner != null && inner.isNotEmpty) found.add(inner);
  }
  for (final match in RegExp(r'\\\((.+?)\\\)').allMatches(text)) {
    final inner = match.group(1)?.trim();
    if (inner != null && inner.isNotEmpty) found.add(inner);
  }
  // Bare equations: a line with '=' and a math operator / symbol.
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.contains('=') &&
        RegExp(r'[+\-*/^√∫∑π÷×]').hasMatch(trimmed) &&
        !found.contains(trimmed)) {
      found.add(trimmed);
    }
  }
  return found;
}

// --- Offline shape detection ------------------------------------------------

/// Result of [detectShapesLocally]: the cleaned element list plus counts
/// of what was snapped, for the UI summary line.
class ShapeCleanupResult {
  const ShapeCleanupResult({
    required this.elements,
    required this.linesSnapped,
    required this.circlesSnapped,
    required this.rectsSnapped,
    required this.strokesSimplified,
  });

  final List<BoardElement> elements;
  final int linesSnapped;
  final int circlesSnapped;
  final int rectsSnapped;
  final int strokesSimplified;

  int get totalSnapped => linesSnapped + circlesSnapped + rectsSnapped;
}

/// Offline stroke cleanup: simplifies each stroke with
/// Ramer–Douglas–Peucker (epsilon 4 board units) and snaps strokes that
/// look like a straight line, a circle, or a rectangle to real
/// [ShapeElement]s. Strokes that match nothing stay as (simplified)
/// [StrokeElement]s. No network involved.
ShapeCleanupResult detectShapesLocally(List<StrokeElement> strokes) {
  final out = <BoardElement>[];
  var lines = 0, circles = 0, rects = 0, simplified = 0;

  for (final stroke in strokes) {
    if (stroke.points.length < 2) {
      out.add(stroke);
      continue;
    }
    final points = _ramerDouglasPeucker(stroke.points, 4.0);
    if (points.length < stroke.points.length) simplified++;

    final snapped = _snapToShape(stroke, points);
    if (snapped != null) {
      out.add(snapped);
      switch (snapped.shapeKind) {
        case 'line':
          lines++;
        case 'circle':
          circles++;
        case 'rect':
          rects++;
      }
    } else {
      out.add(
        stroke.copyWith(
          points: points,
          x: points.first.dx,
          y: points.first.dy,
        ),
      );
    }
  }

  return ShapeCleanupResult(
    elements: out,
    linesSnapped: lines,
    circlesSnapped: circles,
    rectsSnapped: rects,
    strokesSimplified: simplified,
  );
}

/// Ramer–Douglas–Peucker polyline simplification.
List<Offset> _ramerDouglasPeucker(List<Offset> points, double epsilon) {
  if (points.length < 3) return List<Offset>.from(points);
  var maxDistance = 0.0;
  var index = 0;
  final start = points.first;
  final end = points.last;
  for (var i = 1; i < points.length - 1; i++) {
    final d = _perpendicularDistance(points[i], start, end);
    if (d > maxDistance) {
      maxDistance = d;
      index = i;
    }
  }
  if (maxDistance > epsilon) {
    final left = _ramerDouglasPeucker(points.sublist(0, index + 1), epsilon);
    final right = _ramerDouglasPeucker(points.sublist(index), epsilon);
    return [...left.sublist(0, left.length - 1), ...right];
  }
  return [start, end];
}

double _perpendicularDistance(Offset p, Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final lengthSq = dx * dx + dy * dy;
  if (lengthSq == 0) return (p - a).distance;
  final t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / lengthSq;
  final closest = Offset(a.dx + t * dx, a.dy + t * dy);
  return (p - closest).distance;
}

ShapeElement? _snapToShape(StrokeElement stroke, List<Offset> points) {
  final minX = points.map((p) => p.dx).reduce(math.min);
  final maxX = points.map((p) => p.dx).reduce(math.max);
  final minY = points.map((p) => p.dy).reduce(math.min);
  final maxY = points.map((p) => p.dy).reduce(math.max);
  final width = maxX - minX;
  final height = maxY - minY;
  if (width < 12 && height < 12) return null; // too small to judge

  // --- Straight line: 2 simplified points and the raw points stay close
  // to the segment (max deviation < 6% of the length, at least 4 units).
  if (points.length == 2) {
    final length = (points.first - points.last).distance;
    var maxDev = 0.0;
    for (final p in stroke.points) {
      maxDev = math.max(
        maxDev,
        _perpendicularDistance(p, points.first, points.last),
      );
    }
    if (maxDev < math.max(4.0, length * 0.06)) {
      return _shape(stroke, 'line', minX, minY, width, height);
    }
    return null;
  }

  // --- Closed shapes: start and end close together relative to size.
  final closedGap = (points.first - points.last).distance;
  final closed = closedGap < math.max(12.0, math.max(width, height) * 0.12);
  if (!closed) return null;

  // Circle: distances from the centroid are nearly constant.
  final cx = points.map((p) => p.dx).reduce((a, b) => a + b) / points.length;
  final cy = points.map((p) => p.dy).reduce((a, b) => a + b) / points.length;
  final radii = points
      .map((p) => math.sqrt(math.pow(p.dx - cx, 2) + math.pow(p.dy - cy, 2)))
      .toList();
  final meanRadius = radii.reduce((a, b) => a + b) / radii.length;
  if (meanRadius > 6) {
    final variance = radii
            .map((r) => math.pow(r - meanRadius, 2))
            .reduce((a, b) => a + b) /
        radii.length;
    final stdDev = math.sqrt(variance);
    final aspect = width == 0 ? 0 : height / width;
    if (stdDev / meanRadius < 0.18 && aspect > 0.7 && aspect < 1.4) {
      return _shape(stroke, 'circle', minX, minY, width, height);
    }
  }

  // Rectangle: simplified outline has 4 (or 5, with the closing point)
  // corners and fills most of its bounding box.
  if (points.length == 4 || points.length == 5) {
    // Check the corners are roughly right-angled.
    final corners = points.length == 5 ? points.sublist(0, 4) : points;
    var rightAngles = 0;
    for (var i = 0; i < 4; i++) {
      final a = corners[i];
      final b = corners[(i + 1) % 4];
      final c = corners[(i + 2) % 4];
      final v1 = a - b;
      final v2 = c - b;
      final dot = (v1.dx * v2.dx + v1.dy * v2.dy) /
          (v1.distance * v2.distance);
      if (dot.abs() < 0.35) rightAngles++;
    }
    if (rightAngles >= 3) {
      return _shape(stroke, 'rect', minX, minY, width, height);
    }
  }

  return null;
}

ShapeElement _shape(
  StrokeElement stroke,
  String kind,
  double x,
  double y,
  double width,
  double height,
) =>
    ShapeElement(
      id: _uuid.v4(),
      x: x,
      y: y,
      width: width,
      height: height,
      shapeKind: kind,
      strokeColor: stroke.color.toARGB32(),
      strokeWidth: stroke.strokeWidth,
      filled: false,
    );
