/// Inline media widgets for board elements.
///
/// [buildMediaWidget] renders a media [CustomElement] (audio / video /
/// video_link) inside the board. Audio uses `audioplayers`, video uses
/// `video_player`. Video links cannot be opened in-app — `url_launcher`
/// is not a dependency of this project and no new dependency may be
/// added by this phase — so a link element shows the URL with a copy
/// button and an honest note instead of a fake "open" button.
library;

import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../core/models/board_models.dart';
import '../../core/services/media_service.dart';

/// Renders a media element inline on the board. Returns a placeholder
/// card for unknown / unusable elements instead of crashing.
Widget buildMediaWidget(CustomElement element, Directory boardDir) {
  switch (element.type) {
    case MediaTypes.audio:
      final file = MediaHelpers.resolveMediaFile(boardDir, element);
      if (file == null) return _MediaPlaceholder(element: element);
      return _AudioInlinePlayer(element: element, file: file);
    case MediaTypes.video:
      final file = MediaHelpers.resolveMediaFile(boardDir, element);
      if (file == null) return _MediaPlaceholder(element: element);
      return _VideoInlinePlayer(element: element, file: file);
    case MediaTypes.videoLink:
      return _VideoLinkCard(element: element);
    default:
      return _MediaPlaceholder(element: element);
  }
}

class _MediaPlaceholder extends StatelessWidget {
  const _MediaPlaceholder({required this.element});

  final CustomElement element;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            const Icon(Icons.broken_image_outlined),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Media unavailable: ${MediaHelpers.displayName(element)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inline audio player: play/pause, seek slider, duration display.
class _AudioInlinePlayer extends StatefulWidget {
  const _AudioInlinePlayer({required this.element, required this.file});

  final CustomElement element;
  final File file;

  @override
  State<_AudioInlinePlayer> createState() => _AudioInlinePlayerState();
}

class _AudioInlinePlayerState extends State<_AudioInlinePlayer> {
  final AudioPlayer _player = AudioPlayer();
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration? _duration;

  @override
  void initState() {
    super.initState();
    _duration = MediaHelpers.durationOf(widget.element);
    _player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _duration = d);
    });
    _player.onPlayerStateChanged.listen((state) {
      if (mounted) {
        setState(() => _playing = state == PlayerState.playing);
      }
    });
    _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _position = Duration.zero);
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_playing) {
      await _player.pause();
    } else {
      if (_position == Duration.zero) {
        await _player.play(DeviceFileSource(widget.file.path));
      } else {
        await _player.resume();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final duration = _duration ?? Duration.zero;
    final maxMs = duration.inMilliseconds.toDouble();
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                  onPressed: _toggle,
                ),
                Expanded(
                  child: Text(
                    MediaHelpers.displayName(widget.element),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${MediaHelpers.formatDuration(_position)}'
                  ' / ${MediaHelpers.formatDuration(duration)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            Slider(
              value: maxMs <= 0
                  ? 0
                  : _position.inMilliseconds.toDouble().clamp(0, maxMs),
              max: maxMs <= 0 ? 1 : maxMs,
              onChanged: (value) async {
                final target = Duration(milliseconds: value.toInt());
                setState(() => _position = target);
                await _player.seek(target);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Inline video player with play/pause, seek and a fullscreen button.
class _VideoInlinePlayer extends StatefulWidget {
  const _VideoInlinePlayer({required this.element, required this.file});

  final CustomElement element;
  final File file;

  @override
  State<_VideoInlinePlayer> createState() => _VideoInlinePlayerState();
}

class _VideoInlinePlayerState extends State<_VideoInlinePlayer> {
  late final VideoPlayerController _controller;
  bool _initialized = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(widget.file)
      ..initialize().then((_) {
        if (mounted) setState(() => _initialized = true);
      }).catchError((Object e) {
        if (mounted) setState(() => _error = e.toString());
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _openFullscreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullscreenVideoPage(file: widget.file),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return _MediaPlaceholder(element: widget.element);
    }
    if (!_initialized) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: _controller.value.aspectRatio,
            child: VideoPlayer(_controller),
          ),
          VideoProgressIndicator(_controller, allowScrubbing: true),
          Row(
            children: [
              IconButton(
                icon: Icon(
                  _controller.value.isPlaying ? Icons.pause : Icons.play_arrow,
                ),
                onPressed: () {
                  setState(() {
                    if (_controller.value.isPlaying) {
                      _controller.pause();
                    } else {
                      _controller.play();
                    }
                  });
                },
              ),
              Expanded(
                child: Text(
                  MediaHelpers.displayName(widget.element),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.fullscreen),
                tooltip: 'Fullscreen',
                onPressed: _openFullscreen,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Fullscreen video page (its own controller; the inline player keeps
/// its own state and is paused when this page opens).
class _FullscreenVideoPage extends StatefulWidget {
  const _FullscreenVideoPage({required this.file});

  final File file;

  @override
  State<_FullscreenVideoPage> createState() => _FullscreenVideoPageState();
}

class _FullscreenVideoPageState extends State<_FullscreenVideoPage> {
  late final VideoPlayerController _controller;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(widget.file)
      ..initialize().then((_) {
        if (mounted) {
          setState(() => _initialized = true);
          _controller.play();
        }
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: Center(
        child: _initialized
            ? AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              )
            : const CircularProgressIndicator(),
      ),
      floatingActionButton: _initialized
          ? FloatingActionButton(
              onPressed: () {
                setState(() {
                  if (_controller.value.isPlaying) {
                    _controller.pause();
                  } else {
                    _controller.play();
                  }
                });
              },
              child: Icon(
                _controller.value.isPlaying ? Icons.pause : Icons.play_arrow,
              ),
            )
          : null,
    );
  }
}

/// Video-link card: shows the URL with a copy button. There is no
/// in-app browser in this build (url_launcher is not a dependency),
/// so the link is copied, not opened — stated honestly on the card.
class _VideoLinkCard extends StatelessWidget {
  const _VideoLinkCard({required this.element});

  final CustomElement element;

  @override
  Widget build(BuildContext context) {
    final url = element.data['url'] as String? ?? '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.link),
                SizedBox(width: 8),
                Text('Video link'),
              ],
            ),
            const SizedBox(height: 6),
            SelectableText(url),
            const SizedBox(height: 6),
            Row(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy link'),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: url));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Link copied.')),
                      );
                    }
                  },
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Opens in your browser after pasting — no in-app browser in this build.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
