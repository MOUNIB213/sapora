/// Phase 8 tests: sharing.json role read/write, LAN IP detection
/// helper, LAN read-only server, PNG/PDF rendering.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/core/services/board_store.dart';
import 'package:smartboard_ai/core/services/sharing_service.dart';
import 'package:smartboard_ai/features/collaboration/lan_sharing.dart';
import 'package:smartboard_ai/features/collaboration/share_service.dart';

/// Minimal raw HTTP GET over a plain TCP socket. Used instead of
/// [HttpClient] because TestWidgetsFlutterBinding intercepts HttpClient
/// and answers 400 to every request.
Future<({int status, String body})> _rawHttpGet(
  String host,
  int port,
  String path,
) async {
  final socket = await Socket.connect(host, port);
  socket.write(
    'GET $path HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n',
  );
  final bytes = await socket.fold<List<int>>(
    <int>[],
    (acc, chunk) => acc..addAll(chunk),
  );
  await socket.close();
  final text = utf8.decode(bytes);
  final status =
      int.parse(text.split(' ').elementAtOrNull(1) ?? '0');
  final body = text.split('\r\n\r\n').skip(1).join('\r\n\r\n');
  return (status: status, body: body);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SharingService (sharing.json)', () {
    late Directory tmp;
    late BoardStore store;
    late SharingService service;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('sboard_sharing_');
      store = BoardStore(documentsDir: tmp);
      service = SharingService(store);
    });

    tearDown(() async {
      await tmp.delete(recursive: true);
    });

    test('defaults to owner with no viewers', () async {
      final sharing = await service.loadSharing('board-1');
      expect(sharing.boardId, 'board-1');
      expect(sharing.myRole, BoardRole.owner);
      expect(sharing.viewers, isEmpty);
    });

    test('setMyRole persists and reads back (viewer)', () async {
      await service.setMyRole('board-1', BoardRole.viewer);
      final reloaded = await service.loadSharing('board-1');
      expect(reloaded.myRole, BoardRole.viewer);
      final file = File('${tmp.path}/boards/board-1/sharing.json');
      expect(await file.exists(), isTrue);
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(raw['myRole'], 'viewer');
      expect(raw['boardId'], 'board-1');
    });

    test('role survives a fresh service instance (restart)', () async {
      await service.setMyRole('board-1', BoardRole.editor);
      final fresh = SharingService(BoardStore(documentsDir: tmp));
      expect((await fresh.loadSharing('board-1')).myRole, BoardRole.editor);
    });

    test('addViewer records viewers without duplicates', () async {
      await service.addViewer('board-1', 'Sara');
      await service.addViewer('board-1', 'Sara');
      await service.addViewer('board-1', 'Omar');
      final sharing = await service.loadSharing('board-1');
      expect(sharing.viewers, ['Sara', 'Omar']);
    });

    test('corrupt sharing.json falls back to defaults', () async {
      final dir = Directory('${tmp.path}/boards/board-1')
        ..createSync(recursive: true);
      await File('${dir.path}/sharing.json')
          .writeAsString('{not json', encoding: utf8);
      final sharing = await service.loadSharing('board-1');
      expect(sharing.myRole, BoardRole.owner);
      expect(sharing.viewers, isEmpty);
    });

    test('BoardSharing JSON round-trip', () {
      final sharing = BoardSharing(
        boardId: 'b1',
        myRole: BoardRole.viewer,
        viewers: ['Sara'],
      );
      final restored = BoardSharing.fromJson(
        jsonDecode(sharing.toJsonString()) as Map<String, dynamic>,
      );
      expect(restored.boardId, 'b1');
      expect(restored.myRole, BoardRole.viewer);
      expect(restored.viewers, ['Sara']);
    });
  });

  group('LAN sharing', () {
    test('lanIpv4Address returns null or a valid IPv4 address', () async {
      final ip = await lanIpv4Address();
      if (ip != null) {
        expect(
          RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(ip),
          isTrue,
          reason: 'LAN IP should look like an IPv4 address, got $ip',
        );
        for (final octet in ip.split('.')) {
          expect(int.parse(octet), inInclusiveRange(0, 255));
        }
      }
    });

    test('server serves board JSON read-only when a LAN IP exists',
        () async {
      final ip = await lanIpv4Address();
      if (ip == null) {
        // No network on this machine: start() must fail honestly.
        final tmp = await Directory.systemTemp.createTemp('sboard_lan_');
        try {
          final service = LanSharingService(BoardStore(documentsDir: tmp));
          expect(await service.start('board-1'), isNull);
          expect(service.isRunning, isFalse);
        } finally {
          await tmp.delete(recursive: true);
        }
        return;
      }
      final tmp = await Directory.systemTemp.createTemp('sboard_lan_');
      final service = LanSharingService(BoardStore(documentsDir: tmp));
      try {
        final store = BoardStore(documentsDir: tmp);
        final doc = await store.createBoard('LAN Test Board');
        final url = await service.start(doc.id);
        expect(url, isNotNull);
        expect(url, startsWith('http://$ip:'));
        expect(service.isRunning, isTrue);

        // NOTE: HttpClient is intercepted by TestWidgetsFlutterBinding
        // (it returns 400 for every request), so the server is probed
        // with a raw TCP socket instead. The socket connects via
        // loopback (the server binds all interfaces, so this reaches
        // the same server); the public URL still carries the LAN IP.
        final uri = Uri.parse(url!);
        final jsonResponse =
            await _rawHttpGet('127.0.0.1', uri.port, '/board.json');
        expect(jsonResponse.status, HttpStatus.ok);
        final parsed =
            jsonDecode(jsonResponse.body) as Map<String, dynamic>;
        expect(parsed['title'], 'LAN Test Board');

        final pageResponse = await _rawHttpGet('127.0.0.1', uri.port, '/');
        expect(pageResponse.status, HttpStatus.ok);
        expect(pageResponse.body, contains('LAN Test Board'));
        expect(pageResponse.body, contains('Read-only'));
      } finally {
        await service.stop();
        expect(service.isRunning, isFalse);
        await tmp.delete(recursive: true);
      }
    });
  });

  group('Page rendering for sharing', () {
    test('renderPagePng produces a valid PNG', () async {
      final tmp = await Directory.systemTemp.createTemp('sboard_png_');
      try {
        final boardDir = Directory('${tmp.path}/b1')
          ..createSync(recursive: true);
        final page = BoardPage(
          id: 'p1',
          title: 'Page 1',
          elements: [
            StrokeElement(
              id: 's1',
              points: const [Offset(10, 10), Offset(100, 100)],
              color: Colors.black,
              strokeWidth: 3,
            ),
            TextElement(id: 't1', text: 'Hello', x: 20, y: 20),
            ShapeElement(
              id: 'sh1',
              shapeKind: 'rect',
              x: 50,
              y: 50,
              width: 100,
              height: 60,
            ),
          ],
        );
        final png = await renderPagePng(page, boardDir, width: 800);
        expect(png.length, greaterThan(100));
        // PNG signature.
        expect(png.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('buildPagePdf produces a valid PDF with a correct xref', () async {
      final tmp = await Directory.systemTemp.createTemp('sboard_pdf_');
      try {
        final boardDir = Directory('${tmp.path}/b1')
          ..createSync(recursive: true);
        final board = BoardDocument(
          id: 'b1',
          title: 'Test Board',
          pages: [
            BoardPage(
              id: 'p1',
              title: 'Page 1',
              elements: [
                TextElement(id: 't1', text: 'Hello', x: 20, y: 20),
              ],
            ),
          ],
        );
        final pdf = await buildPagePdf(board, board.currentPage, boardDir);
        expect(pdf.length, greaterThan(100));
        expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
        final text = latin1.decode(pdf);
        expect(text, contains('/Subtype /Image'));
        expect(text, contains('/FlateDecode'));
        expect(text, contains('Test Board'));
        // Validate the xref table: every entry must point at its object.
        final xrefIndex = text.indexOf('startxref');
        final xrefOffset = int.parse(
          text
              .substring(xrefIndex)
              .split('\n')
              .map((line) => line.trim())
              .firstWhere((line) => RegExp(r'^\d+$').hasMatch(line)),
        );
        expect(text.substring(xrefOffset).startsWith('xref'), isTrue);
        final xrefSection = text.substring(xrefOffset);
        final entries = RegExp(r'(\d{10}) 00000 n ')
            .allMatches(xrefSection)
            .map((m) => int.parse(m.group(1)!))
            .toList();
        expect(entries.length, 6);
        for (var i = 0; i < entries.length; i++) {
          expect(
            text.substring(entries[i]).startsWith('${i + 1} 0 obj'),
            isTrue,
            reason: 'xref entry for object ${i + 1} is wrong',
          );
        }
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });
}
