/// Media panel (toolbar tool "Media").
///
/// Lists the current page's media (narrations, audio, video, video
/// links) with inline playback and delete (element + file), records
/// voice narrations, imports audio/video files, adds video links,
/// records lesson sessions for replay, and shows the honest screen
/// recording status (not available in this build — see
/// [screenRecordingAvailable] in media_service.dart).
library;

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';
import '../../core/services/media_service.dart';
import '../../core/services/session_recorder.dart';
import '../board/board_controller.dart';
import 'lesson_recorder_binding.dart';
import 'media_widgets.dart';
import 'replay_screen.dart';

class MediaPanel extends StatefulWidget {
  const MediaPanel({super.key, required this.controller});

  final BoardController controller;

  @override
  State<MediaPanel> createState() => _MediaPanelState();
}

class _MediaPanelState extends State<MediaPanel> {
  BoardStore get _store {
    try {
      return context.read<BoardStore>();
    } catch (_) {
      return BoardStore();
    }
  }

  VoiceNarrationService? _narration;
  Timer? _elapsedTimer;
  SessionRecorder? _sessionRecorder;
  LessonRecorderBinding? _binding;
  List<File> _sessions = [];
  bool _loadingSessions = false;

  BoardController get _controller => widget.controller;
  String? get _boardId => _controller.currentBoard?.id;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
    _refreshSessions();
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _elapsedTimer?.cancel();
    _binding?.detach();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  Future<Directory> _boardDir() async {
    final boards = await _store.boardsDir;
    return Directory('${boards.path}/${_boardId ?? 'unknown'}');
  }

  Future<void> _refreshSessions() async {
    if (_boardId == null) return;
    setState(() => _loadingSessions = true);
    try {
      final files = await SessionRecorder.listSessionFiles(await _boardDir());
      if (mounted) setState(() => _sessions = files);
    } finally {
      if (mounted) setState(() => _loadingSessions = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  // --- Voice narration ----------------------------------------------------

  VoiceNarrationService _narrationService() {
    final boardId = _boardId;
    if (boardId == null) throw StateError('No board is open.');
    return _narration ??= VoiceNarrationService.forBoard(boardId, _store);
  }

  Future<void> _startNarration() async {
    final service = _narrationService();
    final pageId = _controller.currentPage.id;
    final started = await service.start(pageId);
    if (!mounted) return;
    if (!started) {
      if (service.permissionPermanentlyDenied) {
        _showMessage(
          'Microphone permission is permanently denied. '
          'Enable it in the system settings to record narration.',
        );
      } else if (service.permissionDenied) {
        _showMessage(
          'Microphone permission was denied. Narration was not recorded.',
        );
      } else if (service.error != null) {
        _showMessage('Could not start recording: ${service.error}');
      }
      return;
    }
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    setState(() {});
  }

  Future<void> _stopNarration() async {
    final service = _narrationService();
    _elapsedTimer?.cancel();
    final element = await service.stop();
    if (element != null) {
      _controller.addElement(element);
      _showMessage('Narration saved to this page.');
    }
    if (mounted) setState(() {});
  }

  Future<void> _discardNarration() async {
    await _narrationService().discard();
    _elapsedTimer?.cancel();
    if (mounted) setState(() {});
  }

  // --- Import audio / video -----------------------------------------------

  Future<void> _importMedia({required bool isVideo}) async {
    final boardId = _boardId;
    if (boardId == null) return;
    final result = await FilePicker.platform.pickFiles(
      type: isVideo ? FileType.video : FileType.audio,
      allowMultiple: false,
    );
    final path = result?.files.single.path;
    if (path == null) return;
    final source = File(path);
    final assets = await _store.assetsDir(boardId);
    final ext = path.split('.').last;
    final fileName =
        '${isVideo ? 'video' : 'audio'}_${DateTime.now().millisecondsSinceEpoch}.$ext';
    final copied = await source.copy('${assets.path}/$fileName');
    final pageId = _controller.currentPage.id;
    final element = isVideo
        ? MediaHelpers.videoElement(
            path: 'assets/$fileName',
            pageId: pageId,
            originalName: result!.files.single.name,
          )
        : MediaHelpers.audioElement(
            path: 'assets/$fileName',
            pageId: pageId,
            originalName: result!.files.single.name,
          );
    _controller.addElement(element);
    _showMessage('Added ${copied.uri.pathSegments.last} to this page.');
  }

  Future<void> _addVideoLink() async {
    final boardId = _boardId;
    if (boardId == null) return;
    final textController = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add video link'),
        content: TextField(
          controller: textController,
          decoration: const InputDecoration(
            hintText: 'https://… (YouTube or mp4 link)',
            labelText: 'Video URL',
          ),
          keyboardType: TextInputType.url,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(textController.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      _showMessage('Enter a valid http(s) video URL.');
      return;
    }
    final element = MediaHelpers.videoLinkElement(
      url: url,
      pageId: _controller.currentPage.id,
    );
    _controller.addElement(element);
    _showMessage('Video link added to this page.');
  }

  // --- Lesson sessions ------------------------------------------------------

  Future<void> _toggleSessionRecording() async {
    final boardId = _boardId;
    if (boardId == null) return;
    if (_sessionRecorder?.isRecording ?? false) {
      await _stopSessionRecording();
      return;
    }
    final page = _controller.currentPage;
    final recorder = SessionRecorder(
      boardId: boardId,
      pageId: page.id,
      pageTitle: page.title,
    );
    final binding = LessonRecorderBinding(
      controller: _controller,
      recorder: recorder,
      onPageChanged: () async {
        // Page switched mid-lesson: save what was recorded so far.
        await _stopSessionRecording();
        _showMessage('Page changed — the lesson recording was saved.');
      },
    );
    recorder.start();
    binding.attach();
    setState(() {
      _sessionRecorder = recorder;
      _binding = binding;
    });
    _showMessage('Lesson recording started.');
  }

  Future<void> _stopSessionRecording() async {
    final recorder = _sessionRecorder;
    if (recorder == null) return;
    _binding?.detach();
    _binding = null;
    final session = recorder.stop();
    _sessionRecorder = null;
    if (session.events.isEmpty) {
      _showMessage('Lesson recording stopped — nothing happened on the page.');
    } else {
      await SessionRecorder.saveSession(await _boardDir(), session);
      _showMessage('Lesson saved (${session.events.length} events).');
      await _refreshSessions();
      if (!mounted) return;
    }
    if (mounted) setState(() {});
  }

  Future<void> _openReplay(File file) async {
    final boardId = _boardId;
    if (boardId == null) return;
    final boardDir = await _boardDir();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReplayLessonScreen(
          sessionFile: file,
          boardDir: boardDir,
        ),
      ),
    );
  }

  // --- Delete media ---------------------------------------------------------

  Future<void> _deleteMedia(CustomElement element) async {
    final boardId = _boardId;
    if (boardId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete media?'),
        content: Text(
          'Remove “${MediaHelpers.displayName(element)}” from this page '
          'and delete its file?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    _controller.removeElements([element.id]);
    await MediaHelpers.deleteMediaFile(await _boardDir(), element);
    _showMessage('Media deleted.');
  }

  // --- Build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final boardId = _boardId;
    if (boardId == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('Open a board to use media.'),
      );
    }
    final page = _controller.currentPage;
    final media = MediaHelpers.mediaElementsOnPage(page);
    final narration = _narrationService();
    final sessionRecording = _sessionRecorder?.isRecording ?? false;
    return FutureBuilder<Directory>(
      future: _boardDir(),
      builder: (context, snapshot) {
        final boardDir = snapshot.data;
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _SectionTitle('Voice narration'),
            _NarrationControls(
              service: narration,
              onStart: _startNarration,
              onPause: () async {
                await narration.pause();
                if (mounted) setState(() {});
              },
              onResume: () async {
                await narration.resume();
                if (mounted) setState(() {});
              },
              onStop: _stopNarration,
              onDiscard: _discardNarration,
            ),
            const SizedBox(height: 8),
            _SectionTitle('Lesson recording (replay)'),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: Icon(sessionRecording ? Icons.stop : Icons.fiber_manual_record),
                    label: Text(sessionRecording
                        ? 'Stop lesson recording'
                        : 'Record lesson'),
                    onPressed: _toggleSessionRecording,
                  ),
                ),
              ],
            ),
            if (sessionRecording)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Recording board events on this page — draw, add or move elements.',
                ),
              ),
            if (_sessions.isNotEmpty || _loadingSessions) ...[
              const SizedBox(height: 8),
              ..._sessions.map((file) {
                final name = file.uri.pathSegments.last;
                return ListTile(
                  leading: const Icon(Icons.play_circle_outline),
                  title: Text(name),
                  subtitle: const Text('Tap to replay this lesson'),
                  onTap: () => _openReplay(file),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'Delete lesson',
                    onPressed: () async {
                      await file.delete();
                      await _refreshSessions();
                    },
                  ),
                );
              }),
            ],
            const SizedBox(height: 8),
            _SectionTitle('Screen recording'),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.videocam_off_outlined),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Screen recording is not available in this build',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 6),
                    Text(
                      'It needs a system permission flow (MediaProjection + '
                      'foreground service) that is not wired in this build. '
                      'Voice narration and lesson replay work offline.',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            _SectionTitle('Add media'),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.audio_file_outlined),
                  label: const Text('Audio file'),
                  onPressed: () => _importMedia(isVideo: false),
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.video_file_outlined),
                  label: const Text('Video file'),
                  onPressed: () => _importMedia(isVideo: true),
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.link),
                  label: const Text('Video link'),
                  onPressed: _addVideoLink,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _SectionTitle('Media on this page (${media.length})'),
            if (media.isEmpty)
              const Text('No media on this page yet.')
            else if (boardDir == null)
              const Center(child: CircularProgressIndicator())
            else
              ...media.map((element) {
                return Card(
                  child: ExpansionTile(
                    leading: Icon(
                      element.type == MediaTypes.video
                          ? Icons.video_file_outlined
                          : element.type == MediaTypes.videoLink
                              ? Icons.link
                              : Icons.audio_file_outlined,
                    ),
                    title: Text(MediaHelpers.displayName(element)),
                    subtitle: Text(
                      MediaHelpers.durationOf(element) == null
                          ? element.type
                          : '${element.type} • ${MediaHelpers.formatDuration(MediaHelpers.durationOf(element)!)}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Delete media',
                      onPressed: () => _deleteMedia(element),
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: buildMediaWidget(element, boardDir),
                      ),
                    ],
                  ),
                );
              }),
          ],
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }
}

class _NarrationControls extends StatelessWidget {
  const _NarrationControls({
    required this.service,
    required this.onStart,
    required this.onPause,
    required this.onResume,
    required this.onStop,
    required this.onDiscard,
  });

  final VoiceNarrationService service;
  final VoidCallback onStart;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onStop;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    if (service.isRecording) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.fiber_manual_record,
                    color: service.isPaused ? Colors.orange : Colors.red,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    service.isPaused
                        ? 'Paused — ${MediaHelpers.formatDuration(service.elapsed)}'
                        : 'Recording — ${MediaHelpers.formatDuration(service.elapsed)}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  if (service.isPaused)
                    FilledButton.icon(
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Resume'),
                      onPressed: onResume,
                    )
                  else
                    FilledButton.icon(
                      icon: const Icon(Icons.pause),
                      label: const Text('Pause'),
                      onPressed: onPause,
                    ),
                  FilledButton.icon(
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop & save'),
                    onPressed: onStop,
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Discard'),
                    onPressed: onDiscard,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          icon: const Icon(Icons.mic),
          label: const Text('Record narration'),
          onPressed: onStart,
        ),
        if (service.permissionDenied)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Microphone permission was denied. Allow it to record narration.',
            ),
          ),
        if (service.permissionPermanentlyDenied)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Microphone permission is permanently denied. '
              'Enable it in the system settings.',
            ),
          ),
        if (service.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Recording error: ${service.error}'),
          ),
      ],
    );
  }
}
