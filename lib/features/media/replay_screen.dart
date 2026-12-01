/// "Replay lesson" screen.
///
/// Opens a saved [LessonSession] (JSON in the board dir) and rebuilds
/// the page progressively: strokes appear point by point in recorded
/// order at recorded speed, with play/pause, 0.5x/1x/2x speed and a
/// scrubber. Works after an app restart because the session is loaded
/// from disk, not from memory.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/board_models.dart';
import '../../core/services/session_recorder.dart';

/// Board surface size (same logical size as the editor canvas).
const double kReplayBoardWidth = 2400;
const double kReplayBoardHeight = 1600;

class ReplayLessonScreen extends StatefulWidget {
  const ReplayLessonScreen({
    super.key,
    required this.sessionFile,
    required this.boardDir,
  });

  /// The saved session JSON file.
  final File sessionFile;

  /// Board directory (used to resolve image element paths).
  final Directory boardDir;

  @override
  State<ReplayLessonScreen> createState() => _ReplayLessonScreenState();
}

class _ReplayLessonScreenState extends State<ReplayLessonScreen> {
  LessonSession? _session;
  ReplayPlayer? _player;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final session = await SessionRecorder.loadSession(widget.sessionFile);
      final player = ReplayPlayer(session);
      player.addListener(() {
        if (mounted) setState(() {});
      });
      if (mounted) setState(() => _session = session);
      _player = player;
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final player = _player;
    return Scaffold(
      appBar: AppBar(
        title: Text(session == null
            ? 'Replay lesson'
            : 'Replay: ${session.pageTitle}'),
      ),
      body: _error != null
          ? Center(child: Text('Could not load this lesson: $_error'))
          : session == null || player == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(
                      child: Container(
                        color: Colors.grey.shade200,
                        alignment: Alignment.center,
                        child: AspectRatio(
                          aspectRatio:
                              kReplayBoardWidth / kReplayBoardHeight,
                          child: Container(
                            color: Colors.white,
                            child: _ReplayBoard(
                              elements: player.currentElements,
                              boardDir: widget.boardDir,
                            ),
                          ),
                        ),
                      ),
                    ),
                    _Controls(player: player),
                  ],
                ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.player});

  final ReplayPlayer player;

  @override
  Widget build(BuildContext context) {
    final total = Duration(milliseconds: player.totalMs);
    final position = Duration(milliseconds: player.positionMs);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                icon: Icon(player.isPlaying ? Icons.pause : Icons.play_arrow),
                onPressed: () {
                  if (player.isPlaying) {
                    player.pause();
                  } else {
                    player.play();
                  }
                },
              ),
              Expanded(
                child: Slider(
                  value: player.positionMs.toDouble(),
                  max: player.totalMs.toDouble() <= 0
                      ? 1
                      : player.totalMs.toDouble(),
                  onChanged: (value) => player.seekTo(value.toInt()),
                ),
              ),
              Text(
                '${MediaDurationText.format(position)}'
                ' / ${MediaDurationText.format(total)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [0.5, 1.0, 2.0].map((speed) {
              final selected = player.speed == speed;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  label: Text('${speed}x'),
                  selected: selected,
                  onSelected: (_) => player.setSpeed(speed),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

/// Small duration formatter kept local so the replay screen does not
/// depend on the narration service.
class MediaDurationText {
  static String format(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}'
        ':${seconds.toString().padLeft(2, '0')}';
  }
}

/// Renders the replayed elements on the fixed logical board surface.
class _ReplayBoard extends StatelessWidget {
  const _ReplayBoard({required this.elements, required this.boardDir});

  final List<BoardElement> elements;
  final Directory boardDir;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = constraints.maxWidth / kReplayBoardWidth;
        return Stack(
          children: [
            CustomPaint(
              size: Size(constraints.maxWidth, constraints.maxHeight),
              painter: _ReplayPainter(elements: elements, scale: scale),
            ),
            ...elements.where((e) => e is TextElement || e is ImageElement).map(
              (element) {
                if (element is TextElement) {
                  return Positioned(
                    left: element.x * scale,
                    top: element.y * scale,
                    width: element.width * scale,
                    child: Text(
                      element.text,
                      style: TextStyle(
                        fontSize: element.fontSize * scale,
                        color: Color(element.color),
                        fontWeight:
                            element.bold ? FontWeight.bold : FontWeight.normal,
                        fontStyle: element.italic
                            ? FontStyle.italic
                            : FontStyle.normal,
                      ),
                    ),
                  );
                }
                final image = element as ImageElement;
                final file = File('${boardDir.path}/${image.imagePath}');
                return Positioned(
                  left: element.x * scale,
                  top: element.y * scale,
                  width: element.width * scale,
                  height: element.height * scale,
                  child: Image.file(file, fit: BoxFit.contain),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _ReplayPainter extends CustomPainter {
  _ReplayPainter({required this.elements, required this.scale});

  final List<BoardElement> elements;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    for (final element in elements) {
      if (element is StrokeElement) {
        _paintStroke(canvas, element);
      } else if (element is ShapeElement) {
        _paintShape(canvas, element);
      }
    }
  }

  void _paintStroke(Canvas canvas, StrokeElement stroke) {
    if (stroke.points.length < 2) return;
    final paint = Paint()
      ..color = stroke.color.withValues(alpha: stroke.opacity)
      ..strokeWidth = stroke.strokeWidth * scale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final path = Path();
    path.moveTo(stroke.points.first.dx * scale, stroke.points.first.dy * scale);
    for (final point in stroke.points.skip(1)) {
      path.lineTo(point.dx * scale, point.dy * scale);
    }
    canvas.drawPath(path, paint);
  }

  void _paintShape(Canvas canvas, ShapeElement shape) {
    final rect = Rect.fromLTWH(
      shape.x * scale,
      shape.y * scale,
      shape.width * scale,
      shape.height * scale,
    );
    if (shape.filled) {
      canvas.drawRect(
        rect,
        Paint()..color = Color(shape.fillColor),
      );
    }
    final strokePaint = Paint()
      ..color = Color(shape.strokeColor)
      ..strokeWidth = shape.strokeWidth * scale
      ..style = PaintingStyle.stroke;
    switch (shape.shapeKind) {
      case 'circle':
      case 'ellipse':
        canvas.drawOval(rect, shape.filled
            ? (Paint()..color = Color(shape.fillColor))
            : strokePaint);
        if (!shape.filled) canvas.drawOval(rect, strokePaint);
      case 'triangle':
        final path = Path()
          ..moveTo(rect.center.dx, rect.top)
          ..lineTo(rect.right, rect.bottom)
          ..lineTo(rect.left, rect.bottom)
          ..close();
        canvas.drawPath(path, shape.filled
            ? (Paint()..color = Color(shape.fillColor))
            : strokePaint);
      default:
        canvas.drawRect(rect, strokePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ReplayPainter oldDelegate) =>
      oldDelegate.elements != elements || oldDelegate.scale != scale;
}
