/// Local-network read-only board sharing (dart:io only, no server
/// dependency).
///
/// [LanSharingService] starts a tiny HTTP server on the device that
/// serves the board as JSON (`/board.json`) and a minimal read-only
/// HTML viewer (`/`). Anyone on the same Wi-Fi can open the displayed
/// address in a browser and read the board — they cannot edit it.
/// This is real local-network sharing; it is NOT live multi-user
/// editing and is never presented as such.
library;

import 'dart:convert';
import 'dart:io';

import '../../core/models/board_models.dart';
import '../../core/services/board_store.dart';

/// Finds the device's first non-loopback IPv4 address (the LAN address
/// other devices on the same Wi-Fi use). Returns null when none exists
/// (e.g. no Wi-Fi / no network).
Future<String?> lanIpv4Address() async {
  try {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (!address.isLoopback) return address.address;
      }
    }
  } catch (_) {
    return null;
  }
  return null;
}

class LanSharingService {
  LanSharingService(this._store);

  final BoardStore _store;
  HttpServer? _server;
  String? _boardId;
  String? _address;

  bool get isRunning => _server != null;

  /// Public URL others on the same Wi-Fi open, e.g.
  /// `http://192.168.1.5:54321`.
  String? get url => isRunning && _address != null
      ? 'http://$_address:${_server!.port}'
      : null;

  /// Starts serving [boardId] read-only. Returns the public URL, or
  /// null when the device has no LAN address or the server could not
  /// start.
  Future<String?> start(String boardId) async {
    if (isRunning) return url;
    final address = await lanIpv4Address();
    if (address == null) return null;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    } catch (_) {
      return null;
    }
    _boardId = boardId;
    _address = address;
    _server!.listen(_handleRequest);
    return url;
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _boardId = null;
    _address = null;
    await server?.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      if (_boardId == null) {
        response
          ..statusCode = HttpStatus.serviceUnavailable
          ..write('Sharing is not running.');
        await response.close();
        return;
      }
      if (request.uri.path == '/board.json') {
        final doc = await _store.loadBoard(_boardId!);
        if (doc == null) {
          response
            ..statusCode = HttpStatus.notFound
            ..write('Board not found.');
        } else {
          final bytes = utf8.encode(doc.toJsonString());
          response.headers.contentType = ContentType.json;
          response.contentLength = bytes.length;
          response.add(bytes);
        }
        await response.close();
        return;
      }
      // Default: minimal read-only HTML viewer.
      final doc = await _store.loadBoard(_boardId!);
      final bytes = utf8.encode(_viewerHtml(doc));
      response.headers.contentType = ContentType.html;
      response.contentLength = bytes.length;
      response.add(bytes);
      await response.close();
    } catch (e) {
      try {
        response
          ..statusCode = HttpStatus.internalServerError
          ..write('Error: $e');
        await response.close();
      } catch (_) {}
    }
  }

  String _viewerHtml(BoardDocument? doc) {
    final title = doc?.title ?? 'SmartBoard AI';
    final escapedTitle = const HtmlEscape().convert(title);
    final buffer = StringBuffer()
      ..writeln('<!doctype html><html><head><meta charset="utf-8">')
      ..writeln('<title>$escapedTitle — SmartBoard AI (read-only)</title>')
      ..writeln('</head><body>')
      ..writeln('<h1>$escapedTitle</h1>')
      ..writeln(
          '<p>Read-only view shared over the local network. Editing is not available here.</p>');
    if (doc == null) {
      buffer.writeln('<p>Board not found.</p>');
    } else {
      for (final page in doc.pages) {
        buffer.writeln('<h2>${const HtmlEscape().convert(page.title)}</h2>');
        buffer.writeln('<ul>');
        for (final element in page.elements) {
          final label = element is TextElement
              ? 'Text: ${const HtmlEscape().convert(element.text)}'
              : element.type;
          buffer.writeln('<li>$label</li>');
        }
        buffer.writeln('</ul>');
      }
      buffer.writeln(
          '<p><a href="/board.json">Download board JSON</a></p>');
    }
    buffer.writeln('</body></html>');
    return buffer.toString();
  }
}
