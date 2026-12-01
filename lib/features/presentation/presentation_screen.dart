/// Presentation mode: fullscreen page display with navigation, laser
/// pointer, spotlight, curtain, hide/show regions, timer/clock/counter,
/// backgrounds and an on-screen keyboard.
///
/// Opened from the `present` tool (see tools/register.dart) with
/// `Navigator.push(... PresentationScreen(controller: controller))`.
/// Restores the system UI on exit.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/models/board_models.dart';
import '../../core/theme/app_theme.dart';
import '../board/board_canvas.dart' show kBoardSize;
import '../board/board_controller.dart';
import '../tools/custom_widgets.dart';
import '../tools/shape_painter.dart';
import 'presentation_state.dart';

class PresentationScreen extends StatefulWidget {
  const PresentationScreen({
    super.key,
    required this.controller,
    this.boardDir,
  });

  final BoardController controller;
  final String? boardDir;

  @override
  State<PresentationScreen> createState() => _PresentationScreenState();
}

class _PresentationScreenState extends State<PresentationScreen> {
  final _state = PresentationState();
  final _pageKey = GlobalKey();
  double _pageScale = 1;
  String _scratch = '';
  bool _shift = false;

  BoardController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _state.dispose();
    super.dispose();
  }

  void _nextPage() {
    final board = _controller.currentBoard;
    if (board == null) return;
    final next = board.currentPageIndex + 1;
    if (next < board.pages.length) _controller.goToPage(next);
  }

  void _prevPage() {
    final board = _controller.currentBoard;
    if (board == null) return;
    final prev = board.currentPageIndex - 1;
    if (prev >= 0) _controller.goToPage(prev);
  }

  Offset _toBoardCoords(Offset globalPosition) {
    final box = _pageKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return globalPosition;
    return box.globalToLocal(globalPosition) / _pageScale;
  }

  void _handleTapUp(TapUpDetails details) {
    switch (_state.mode) {
      case PresentationMode.navigate:
        final size = MediaQuery.of(context).size;
        if (details.globalPosition.dx < size.width / 3) {
          _prevPage();
        } else if (details.globalPosition.dx > size.width * 2 / 3) {
          _nextPage();
        }
      case PresentationMode.hide:
        final boardPoint = _toBoardCoords(details.globalPosition);
        final hit = _hitTest(boardPoint);
        if (hit != null) _state.toggleHidden(hit.id);
      case PresentationMode.laser:
        // A tap without dragging still drops a laser dot.
        _state.addLaserPoint(details.localPosition);
      case PresentationMode.spotlight:
        break;
    }
  }

  BoardElement? _hitTest(Offset boardPoint) {
    final sorted = [..._controller.elements]
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    for (final element in sorted.reversed) {
      final bounds = _elementBounds(element);
      if (bounds != null && bounds.contains(boardPoint)) return element;
    }
    return null;
  }

  Rect? _elementBounds(BoardElement element) {
    if (element is StrokeElement) {
      if (element.points.isEmpty) return null;
      var minX = double.infinity;
      var minY = double.infinity;
      var maxX = double.negativeInfinity;
      var maxY = double.negativeInfinity;
      for (final p in element.points) {
        minX = math.min(minX, p.dx);
        minY = math.min(minY, p.dy);
        maxX = math.max(maxX, p.dx);
        maxY = math.max(maxY, p.dy);
      }
      return Rect.fromLTRB(minX, minY, maxX, maxY).inflate(8);
    }
    if (element.width <= 0 || element.height <= 0) return null;
    return Rect.fromLTWH(element.x, element.y, element.width, element.height);
  }

  void _typeKey(String key) {
    final selected = _controller.selectedIds.length == 1
        ? _controller.elements
            .where((e) => e.id == _controller.selectedIds.first)
            .firstOrNull
        : null;
    if (selected is TextElement) {
      final current = selected.text;
      final next = key == '⌫'
          ? (current.isEmpty
              ? ''
              : current.substring(0, current.length - 1))
          : current + key;
      _controller.updateElement(selected.copyWith(text: next));
    } else {
      setState(() {
        if (key == '⌫') {
          _scratch = _scratch.isEmpty
              ? ''
              : _scratch.substring(0, _scratch.length - 1);
        } else {
          _scratch += key;
        }
      });
    }
  }

  Future<void> _setTimer() async {
    final input = TextEditingController(
      text: (_state.totalSeconds ~/ 60).toString(),
    );
    final minutes = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Countdown (minutes)'),
        content: TextField(
          controller: input,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(border: OutlineInputBorder()),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(
              int.tryParse(input.text) ?? 5,
            ),
            child: const Text('Set'),
          ),
        ],
      ),
    );
    if (minutes != null) _state.setTimerMinutes(minutes);
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<BoardController>.value(
      value: _controller,
      child: ListenableBuilder(
        listenable: Listenable.merge([_controller, _state]),
        builder: (context, _) {
          final board = _controller.currentBoard;
          final pageCount = board?.pages.length ?? 0;
          final pageIndex = board?.currentPageIndex ?? 0;
          return Scaffold(
            backgroundColor: Colors.black,
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(child: _buildStage(context)),
                  if (_state.keyboardVisible) _buildKeyboard(),
                  _buildToolbar(context, pageIndex, pageCount),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStage(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _pageScale = math.min(
          constraints.maxWidth / kBoardSize.width,
          constraints.maxHeight / kBoardSize.height,
        );
        final pageWidth = kBoardSize.width * _pageScale;
        final pageHeight = kBoardSize.height * _pageScale;
        return Stack(
          children: [
            Center(
              child: SizedBox(
                key: _pageKey,
                width: pageWidth,
                height: pageHeight,
                child: Transform.scale(
                  scale: _pageScale,
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: kBoardSize.width,
                    height: kBoardSize.height,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      transitionBuilder: (child, animation) {
                        return switch (_state.transition) {
                          PresentationTransition.fade =>
                            FadeTransition(opacity: animation, child: child),
                          PresentationTransition.slide => SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(1, 0),
                                end: Offset.zero,
                              ).animate(animation),
                              child: child,
                            ),
                          PresentationTransition.none => child,
                        };
                      },
                      child: _PresentationPageView(
                        key: ValueKey(_controller.currentPage.id),
                        controller: _controller,
                        state: _state,
                        boardDir: widget.boardDir,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Laser trail.
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _LaserPainter(
                    points: _state.laserTrail,
                    color: _state.pointerColor,
                  ),
                ),
              ),
            ),
            // Spotlight dimming.
            if (_state.mode == PresentationMode.spotlight &&
                _state.spotlightPosition != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _SpotlightPainter(
                      _state.spotlightPosition!,
                    ),
                  ),
                ),
              ),
            // Curtain.
            if (_state.curtainFraction > 0)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: constraints.maxHeight * _state.curtainFraction,
                child: Container(
                  color: const Color(0xFF1A237E),
                  alignment: Alignment.bottomCenter,
                  child: const Padding(
                    padding: EdgeInsets.only(bottom: 4),
                    child: Text(
                      'Curtain — drag the handle below to reveal',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                ),
              ),
            // Stage gestures.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapUp: _handleTapUp,
                onHorizontalDragEnd: (details) {
                  if (_state.mode != PresentationMode.navigate) return;
                  final velocity = details.primaryVelocity ?? 0;
                  if (velocity < -300) {
                    _nextPage();
                  } else if (velocity > 300) {
                    _prevPage();
                  }
                },
                onPanStart: (details) =>
                    _handlePointer(details.localPosition),
                onPanUpdate: (details) =>
                    _handlePointer(details.localPosition),
                child: const SizedBox.expand(),
              ),
            ),
            // Curtain drag handle.
            if (_state.curtainFraction > 0)
              Positioned(
                top: constraints.maxHeight * _state.curtainFraction - 16,
                left: 0,
                right: 0,
                child: Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: (details) {
                      final delta =
                          details.delta.dy / constraints.maxHeight;
                      _state.setCurtainFraction(
                        _state.curtainFraction + delta,
                      );
                    },
                    child: Container(
                      width: 120,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.blue, width: 2),
                      ),
                      child: const Icon(
                        Icons.drag_handle,
                        color: Colors.blue,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  void _handlePointer(Offset localPosition) {
    switch (_state.mode) {
      case PresentationMode.laser:
        _state.addLaserPoint(localPosition);
      case PresentationMode.spotlight:
        _state.setSpotlightPosition(localPosition);
      case PresentationMode.navigate:
      case PresentationMode.hide:
        break;
    }
  }

  Widget _buildKeyboard() {
    const rows = [
      ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
      ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
      ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
      ['z', 'x', 'c', 'v', 'b', 'n', 'm'],
    ];
    return Container(
      color: Colors.grey.shade900,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_scratch.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(_scratch, style: const TextStyle(fontSize: 18)),
            ),
          for (final row in rows)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final key in row)
                  _KeyButton(
                    label: _shift ? key.toUpperCase() : key,
                    onPressed: () =>
                        _typeKey(_shift ? key.toUpperCase() : key),
                  ),
              ],
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _KeyButton(
                label: 'Shift',
                wide: true,
                selected: _shift,
                onPressed: () => setState(() => _shift = !_shift),
              ),
              _KeyButton(
                label: 'Space',
                wide: true,
                onPressed: () => _typeKey(' '),
              ),
              _KeyButton(
                label: '⌫',
                wide: true,
                onPressed: () => _typeKey('⌫'),
              ),
              _KeyButton(
                label: 'Hide',
                wide: true,
                onPressed: () => _state.toggleKeyboard(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(
    BuildContext context,
    int pageIndex,
    int pageCount,
  ) {
    final timerColor = _state.timerIsLow || _state.timerFinished
        ? Colors.red
        : Colors.white;
    return Container(
      color: Colors.grey.shade900,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left, color: Colors.white),
              onPressed: pageIndex > 0 ? _prevPage : null,
              tooltip: 'Previous page',
            ),
            Text(
              pageCount == 0
                  ? '– / –'
                  : '${pageIndex + 1} / $pageCount',
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right, color: Colors.white),
              onPressed:
                  pageIndex < pageCount - 1 ? _nextPage : null,
              tooltip: 'Next page',
            ),
            const VerticalDivider(color: Colors.white24),
            // Countdown timer.
            TextButton(
              onPressed: _setTimer,
              child: Text(
                formatCountdown(_state.remainingSeconds),
                style: TextStyle(
                  color: timerColor,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            IconButton(
              icon: Icon(
                _state.timerRunning ? Icons.pause : Icons.play_arrow,
                color: Colors.white,
              ),
              onPressed: _state.timerRunning
                  ? _state.pauseTimer
                  : _state.startTimer,
              tooltip: 'Start / pause timer',
            ),
            IconButton(
              icon: const Icon(Icons.restart_alt, color: Colors.white),
              onPressed: _state.resetTimer,
              tooltip: 'Reset timer',
            ),
            const VerticalDivider(color: Colors.white24),
            // Digital clock.
            StreamBuilder<DateTime>(
              stream: Stream.periodic(
                const Duration(seconds: 1),
                (_) => DateTime.now(),
              ),
              initialData: DateTime.now(),
              builder: (context, snapshot) {
                final now = snapshot.data ?? DateTime.now();
                final hh = now.hour.toString().padLeft(2, '0');
                final mm = now.minute.toString().padLeft(2, '0');
                final ss = now.second.toString().padLeft(2, '0');
                return Text(
                  '$hh:$mm:$ss',
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                );
              },
            ),
            const VerticalDivider(color: Colors.white24),
            // Counter.
            IconButton(
              icon: const Icon(Icons.remove, color: Colors.white),
              onPressed: _state.decrementCounter,
              tooltip: 'Counter -1',
            ),
            Text(
              '${_state.counter}',
              style: const TextStyle(color: Colors.white, fontSize: 18),
            ),
            IconButton(
              icon: const Icon(Icons.add, color: Colors.white),
              onPressed: _state.incrementCounter,
              tooltip: 'Counter +1',
            ),
            IconButton(
              icon: const Icon(Icons.refresh, color: Colors.white),
              onPressed: _state.resetCounter,
              tooltip: 'Reset counter',
            ),
            const VerticalDivider(color: Colors.white24),
            // Modes.
            _ModeButton(
              icon: Icons.near_me_outlined,
              label: 'Navigate',
              selected: _state.mode == PresentationMode.navigate,
              onPressed: () => _state.setMode(PresentationMode.navigate),
            ),
            _ModeButton(
              icon: Icons.flashlight_on,
              label: 'Laser',
              selected: _state.mode == PresentationMode.laser,
              onPressed: () => _state.setMode(PresentationMode.laser),
            ),
            _ModeButton(
              icon: Icons.highlight,
              label: 'Spotlight',
              selected: _state.mode == PresentationMode.spotlight,
              onPressed: () => _state.setMode(PresentationMode.spotlight),
            ),
            _ModeButton(
              icon: Icons.visibility_off_outlined,
              label: 'Hide',
              selected: _state.mode == PresentationMode.hide,
              onPressed: () => _state.setMode(PresentationMode.hide),
            ),
            if (_state.mode == PresentationMode.laser)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final color in [Colors.red, Colors.green, Colors.blue])
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: GestureDetector(
                        onTap: () => _state.setPointerColor(color),
                        child: CircleAvatar(
                          radius: 12,
                          backgroundColor: color,
                          child: _state.pointerColor == color
                              ? const Icon(
                                  Icons.check,
                                  size: 12,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            const VerticalDivider(color: Colors.white24),
            // Curtain toggle.
            _ModeButton(
              icon: Icons.vertical_align_top,
              label: 'Curtain',
              selected: _state.curtainFraction > 0,
              onPressed: () => _state.setCurtainFraction(
                _state.curtainFraction > 0 ? 0 : 1,
              ),
            ),
            // Background menu.
            PopupMenuButton<PresentationBackground>(
              icon: const Icon(Icons.wallpaper, color: Colors.white),
              tooltip: 'Background',
              onSelected: _state.setBackground,
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: PresentationBackground.board,
                  child: Text('Board background'),
                ),
                PopupMenuItem(
                  value: PresentationBackground.dark,
                  child: Text('Dark'),
                ),
                PopupMenuItem(
                  value: PresentationBackground.light,
                  child: Text('Light'),
                ),
              ],
            ),
            // Transition menu.
            PopupMenuButton<PresentationTransition>(
              icon: const Icon(Icons.animation, color: Colors.white),
              tooltip: 'Transition',
              onSelected: _state.setTransition,
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: PresentationTransition.slide,
                  child: Text('Slide'),
                ),
                PopupMenuItem(
                  value: PresentationTransition.fade,
                  child: Text('Fade'),
                ),
                PopupMenuItem(
                  value: PresentationTransition.none,
                  child: Text('None'),
                ),
              ],
            ),
            IconButton(
              icon: const Icon(Icons.keyboard, color: Colors.white),
              onPressed: _state.toggleKeyboard,
              tooltip: 'On-screen keyboard',
            ),
            TextButton.icon(
              onPressed: _state.showAll,
              icon: const Icon(Icons.visibility, color: Colors.white),
              label: const Text(
                'Show all',
                style: TextStyle(color: Colors.white),
              ),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
              label: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: ChoiceChip(
        label: Text(label),
        avatar: Icon(icon, size: 16),
        selected: selected,
        onSelected: (_) => onPressed(),
        selectedColor: Colors.blue,
        labelStyle: TextStyle(
          color: selected ? Colors.white : Colors.white70,
        ),
      ),
    );
  }
}

class _KeyButton extends StatelessWidget {
  const _KeyButton({
    required this.label,
    required this.onPressed,
    this.wide = false,
    this.selected = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool wide;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(3),
      child: FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: Size(wide ? 72 : 44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          backgroundColor:
              selected ? Colors.blue : Colors.grey.shade800,
        ),
        onPressed: onPressed,
        child: Text(label, style: const TextStyle(fontSize: 16)),
      ),
    );
  }
}

/// Renders one board page for presentation, honouring hidden ids and the
/// presentation background. Strokes/shapes are painted; text, images and
/// custom elements are positioned widgets.
class _PresentationPageView extends StatelessWidget {
  const _PresentationPageView({
    super.key,
    required this.controller,
    required this.state,
    this.boardDir,
  });

  final BoardController controller;
  final PresentationState state;
  final String? boardDir;

  @override
  Widget build(BuildContext context) {
    final page = controller.currentPage;
    final visible = controller.elements
        .where((e) => !state.isHidden(e.id))
        .toList()
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    final backgroundColor = switch (state.background) {
      PresentationBackground.board =>
        AppTheme.pageBackground(page.background),
      PresentationBackground.dark => const Color(0xFF111111),
      PresentationBackground.light => Colors.white,
    };
    return Container(
      width: kBoardSize.width,
      height: kBoardSize.height,
      color: backgroundColor,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: ElementsPainter(
                strokes: visible.whereType<StrokeElement>().toList(),
                shapes: visible.whereType<ShapeElement>().toList(),
              ),
            ),
          ),
          for (final element in visible)
            if (element is TextElement)
              Positioned(
                left: element.x,
                top: element.y,
                width: element.width > 0 ? element.width : null,
                child: Text(
                  element.text,
                  style: TextStyle(
                    fontSize: element.fontSize,
                    color: Color(element.color),
                    fontWeight: element.bold
                        ? FontWeight.bold
                        : FontWeight.normal,
                    fontStyle: element.italic
                        ? FontStyle.italic
                        : FontStyle.normal,
                    decoration: element.underline
                        ? TextDecoration.underline
                        : TextDecoration.none,
                    fontFamily:
                        element.fontFamily.isEmpty ? null : element.fontFamily,
                  ),
                  textAlign: switch (element.align) {
                    'center' => TextAlign.center,
                    'right' => TextAlign.right,
                    _ => TextAlign.left,
                  },
                ),
              )
            else if (element is ImageElement)
              Positioned(
                left: element.x,
                top: element.y,
                width: element.width > 0 ? element.width : 200,
                height: element.height > 0 ? element.height : 200,
                child: _presentationImage(element),
              )
            else if (element is CustomElement)
              Positioned(
                left: element.x,
                top: element.y,
                width: element.width > 0 ? element.width : 200,
                height: element.height > 0 ? element.height : 120,
                child: buildToolsCustomWidget(
                      context,
                      element,
                      boardDir ?? '',
                    ) ??
                    Container(
                      color: Colors.blueGrey.shade50,
                      alignment: Alignment.center,
                      child: Text(element.type),
                    ),
              ),
        ],
      ),
    );
  }

  Widget _presentationImage(ImageElement element) {
    final boardDir = this.boardDir;
    if (boardDir != null && element.imagePath.isNotEmpty) {
      final file = File('$boardDir/${element.imagePath}');
      if (file.existsSync()) {
        return Image.file(file, fit: BoxFit.fill);
      }
    }
    return Container(
      color: Colors.grey.shade200,
      alignment: Alignment.center,
      child: const Icon(Icons.image_outlined, color: Colors.grey),
    );
  }
}

/// Glowing laser dot + fading trail.
class _LaserPainter extends CustomPainter {
  _LaserPainter({required this.points, required this.color});

  final List<LaserPoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final now = DateTime.now();
    for (final point in points) {
      final age = now.difference(point.time).inMilliseconds / 1000;
      final alpha = (1 - age).clamp(0.0, 1.0);
      if (alpha <= 0) continue;
      final glow = Paint()
        ..color = color.withValues(alpha: alpha * 0.25)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(point.position, 26, glow);
      canvas.drawCircle(
        point.position,
        10,
        Paint()..color = color.withValues(alpha: alpha),
      );
      canvas.drawCircle(
        point.position,
        4,
        Paint()..color = Colors.white.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LaserPainter old) =>
      old.points != points || old.color != color;
}

/// Dims everything except a circular hole around [position].
class _SpotlightPainter extends CustomPainter {
  _SpotlightPainter(this.position);

  final Offset position;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRect(Offset.zero & size)
      ..addOval(Rect.fromCircle(center: position, radius: 160))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(path, Paint()..color = Colors.black.withValues(alpha: 0.75));
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter old) =>
      old.position != position;
}
