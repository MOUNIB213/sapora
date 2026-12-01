/// Phase 6 (AI assistant) tests.
///
/// - boardToText / summarizeLocally / extractMathExpressions /
///   detectShapesLocally: pure-Dart unit tests.
/// - AiService: tested against a local dart:io HttpServer stub returning
///   canned OpenAI-compatible JSON. No real external API is ever called.
/// - Response parsers + mind-map builder: pure-Dart unit tests.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;


import 'package:flutter_test/flutter_test.dart';
import 'package:smartboard_ai/core/models/board_models.dart';
import 'package:smartboard_ai/core/services/ai_service.dart';
import 'package:smartboard_ai/core/services/settings_service.dart';
import 'package:smartboard_ai/core/tools/tool_registry.dart';
import 'package:smartboard_ai/features/ai/ai_parsers.dart';
import 'package:smartboard_ai/features/ai/board_context.dart';
import 'package:smartboard_ai/features/ai/register.dart';

import 'package:smartboard_ai/core/localization/app_strings.dart';

BoardDocument _sampleBoard() {
  final strokes = <StrokeElement>[
    for (var i = 0; i < 12; i++)
      StrokeElement(
        id: 'pen$i',
        points: [Offset(i * 10.0, 0), Offset(i * 10.0 + 5, 5)],
        pen: PenType.pen,
      ),
    for (var i = 0; i < 3; i++)
      StrokeElement(
        id: 'hl$i',
        points: [Offset(i * 10.0, 50), Offset(i * 10.0 + 5, 55)],
        pen: PenType.highlighter,
      ),
  ];
  return BoardDocument(
    id: 'b1',
    title: 'Math notes',
    pages: [
      BoardPage(
        id: 'p1',
        title: 'Page 1',
        elements: [
          TextElement(id: 't1', text: 'Photosynthesis basics'),
          TextElement(id: 't2', text: 'x^2 + 2x = 8'),
          ShapeElement(
            id: 'sh1',
            x: 100,
            y: 200,
            width: 80,
            height: 80,
            shapeKind: 'circle',
          ),
          CustomElement(
            id: 'eq1',
            type: 'equation',
            data: {'tex': r'\frac{a}{b}'},
          ),
          CustomElement(
            id: 'tb1',
            type: 'table',
            data: {
              'rows': [
                ['Name', 'Age'],
                ['Ali', '20'],
              ],
            },
          ),
          ...strokes,
        ],
      ),
    ],
  );
}

void main() {
  group('boardToText', () {
    test('serializes text, shapes, strokes, equations and tables', () {
      final text = boardToText(_sampleBoard());
      expect(text, contains('Photosynthesis basics'));
      expect(text, contains('x^2 + 2x = 8'));
      expect(text, contains('shape: circle at (100, 200)'));
      expect(text, contains('12 pen strokes'));
      expect(text, contains('3 highlighter strokes'));
      expect(text, contains(r'\frac{a}{b}'));
      expect(text, contains('| Name | Age |'));
      expect(text, contains('| Ali | 20 |'));
    });

    test('empty board serializes without crashing', () {
      final doc = BoardDocument(id: 'e', title: 'Empty', pages: [
        BoardPage(id: 'p', title: 'P1'),
      ]);
      expect(boardToText(doc), contains('Empty'));
    });
  });

  group('summarizeLocally', () {
    test('picks the key sentences by keyword frequency', () {
      const text = 'Photosynthesis is how plants make food. '
          'Plants use sunlight in photosynthesis. '
          'The process needs water and carbon dioxide. '
          'Photosynthesis happens in leaves. '
          'Cats sleep all day. '
          'Dogs bark at night.';
      final summary = summarizeLocally(text, maxSentences: 3);
      expect(summary, contains('Photosynthesis'));
      expect(summary, isNot(contains('Cats')));
      expect(summary.split(RegExp(r'(?<=[.!?])\s+')).length,
          lessThanOrEqualTo(3));
    });

    test('short text is returned as-is', () {
      expect(summarizeLocally('One sentence only.'),
          'One sentence only.');
      expect(summarizeLocally(''), '');
    });
  });

  group('extractMathExpressions', () {
    test('finds equation elements and math text', () {
      final found = extractMathExpressions(_sampleBoard());
      expect(found, contains(r'\frac{a}{b}'));
      expect(found, contains('x^2 + 2x = 8'));
    });
  });

  group('detectShapesLocally', () {
    test('snaps a near-straight stroke to a line', () {
      final stroke = StrokeElement(
        id: 's1',
        points: const [
          Offset(0, 0),
          Offset(10, 1),
          Offset(20, 0),
          Offset(30, 1),
          Offset(40, 0),
        ],
      );
      final result = detectShapesLocally([stroke]);
      expect(result.linesSnapped, 1);
      expect(result.elements.single, isA<ShapeElement>());
      expect(
        (result.elements.single as ShapeElement).shapeKind,
        'line',
      );
    });

    test('snaps a near-circle stroke to a circle', () {
      final points = <Offset>[];
      for (var i = 0; i <= 32; i++) {
        final angle = i * 2 * math.pi / 32;
        points.add(Offset(
          100 + 50 * math.cos(angle),
          100 + 50 * math.sin(angle),
        ));
      }
      final stroke = StrokeElement(id: 's1', points: points);
      final result = detectShapesLocally([stroke]);
      expect(result.circlesSnapped, 1);
      expect(
        (result.elements.single as ShapeElement).shapeKind,
        'circle',
      );
    });

    test('snaps a near-rectangle stroke to a rect', () {
      final points = <Offset>[
        const Offset(0, 0),
        const Offset(50, 1),
        const Offset(100, 0),
        const Offset(99, 30),
        const Offset(100, 60),
        const Offset(50, 59),
        const Offset(0, 60),
        const Offset(1, 30),
        const Offset(0, 0),
      ];
      final stroke = StrokeElement(id: 's1', points: points);
      final result = detectShapesLocally([stroke]);
      expect(result.rectsSnapped, 1);
      expect(
        (result.elements.single as ShapeElement).shapeKind,
        'rect',
      );
    });

    test('keeps a wiggly stroke as a simplified stroke', () {
      final stroke = StrokeElement(
        id: 's1',
        points: const [
          Offset(0, 0),
          Offset(10, 30),
          Offset(20, 5),
          Offset(30, 40),
          Offset(40, 10),
          Offset(50, 35),
        ],
      );
      final result = detectShapesLocally([stroke]);
      expect(result.totalSnapped, 0);
      expect(result.elements.single, isA<StrokeElement>());
    });
  });

  group('AI response parsers', () {
    test('parseMindMap handles plain and fenced JSON', () {
      const raw = '{"central": "Plants", "branches": ["Light", "Water"]}';
      final parsed = parseMindMap(raw);
      expect(parsed, isNotNull);
      expect(parsed!.central, 'Plants');
      expect(parsed.branches, ['Light', 'Water']);

      final fenced = parseMindMap(
        'Here is your map:\n```json\n$raw\n```',
      );
      expect(fenced, isNotNull);
      expect(fenced!.branches.length, 2);

      expect(parseMindMap('no json here at all'), isNull);
      expect(parseMindMap('{"branches": ["x"]}'), isNull);
    });

    test('buildMindMapElement uses the node contract', () {
      final element = buildMindMapElement(
        const MindMapData(central: 'Plants', branches: ['Light', 'Water']),
      );
      expect(element.type, 'mindmap');
      final nodes = element.data['nodes'] as List;
      expect(nodes.length, 3);
      expect(element.data['centralId'], 'n0');
      final central = nodes.first as Map;
      expect(central['id'], 'n0');
      expect(central['text'], 'Plants');
      expect(central['parentId'], isNull);
      for (final node in nodes.skip(1)) {
        final map = node as Map;
        expect(map['parentId'], 'n0');
        expect(map['x'], isA<num>());
        expect(map['y'], isA<num>());
        expect(map['text'], isA<String>());
      }
    });

    test('parseQuestions handles JSON arrays and numbered lists', () {
      expect(
        parseQuestions('["What is x?", "Why does it rain?"]'),
        ['What is x?', 'Why does it rain?'],
      );
      expect(
        parseQuestions('1. What is photosynthesis?\n2. Why are leaves green?'),
        ['What is photosynthesis?', 'Why are leaves green?'],
      );
    });

    test('parseCorrections handles JSON and returns null otherwise', () {
      final parsed = parseCorrections(
        '[{"index": 0, "original": "teh cat", "corrected": "the cat"}]',
      );
      expect(parsed, isNotNull);
      expect(parsed!.single.original, 'teh cat');
      expect(parsed.single.corrected, 'the cat');
      expect(parsed.single.index, 0);
      expect(parseCorrections('Just some prose, no JSON.'), isNull);
    });
  });

  group('registerAiTools', () {
    test('registers the AI tool and its strings', () {
      registerAiTools();
      expect(ToolRegistry.byId('ai'), isNotNull);
      expect(ToolRegistry.byId('ai')!.feature, 'ai');
      expect(AppStrings.t('aiExplainBoard', 'en'), 'Explain this board');
      expect(AppStrings.t('aiExplainBoard', 'ar'), 'اشرح هذه اللوحة');
    });
  });

  group('AiService against a local stub server', () {
    late HttpServer server;
    late SettingsService settings;
    late AiService service;

    int modelsStatus = 200;
    int chatStatus = 200;
    String chatBody = jsonEncode({
      'choices': [
        {
          'message': {'role': 'assistant', 'content': 'Hello board'},
        },
      ],
    });
    String lastPath = '';
    String lastMethod = '';
    Map<String, String> lastHeaders = {};
    Map<String, dynamic> lastBody = {};

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        lastPath = request.uri.path;
        lastMethod = request.method;
        lastHeaders = {};
        request.headers.forEach((name, values) {
          lastHeaders[name] = values.join(',');
        });
        final rawBody = await utf8.decoder.bind(request).join();
        lastBody = rawBody.isEmpty
            ? {}
            : jsonDecode(rawBody) as Map<String, dynamic>;
        if (request.uri.path == '/models') {
          request.response.statusCode = modelsStatus;
          request.response.write('{"data": []}');
        } else {
          request.response.statusCode = chatStatus;
          request.response.write(chatBody);
        }
        await request.response.close();
      });
      settings = SettingsService()
        ..aiApiKey = 'test-key'
        ..aiProvider = 'openai'
        ..aiModel = 'test-model'
        ..aiBaseUrl = 'http://127.0.0.1:${server.port}';
      service = AiService(settings: settings);
      modelsStatus = 200;
      chatStatus = 200;
      chatBody = jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'Hello board'},
          },
        ],
      });
    });

    tearDown(() async {
      service.close();
      await server.close(force: true);
    });

    test('testConnection is true only on HTTP 200', () async {
      expect(await service.testConnection(), isTrue);
      expect(lastPath, '/models');
      expect(lastMethod, 'GET');
      expect(lastHeaders['authorization'], 'Bearer test-key');

      modelsStatus = 401;
      expect(await service.testConnection(), isFalse);
    });

    test('chat builds the OpenAI-compatible request and parses content',
        () async {
      final answer = await service.chat(
        [
          {'role': 'user', 'content': 'Explain this'},
        ],
        systemPrompt: 'Be helpful.',
      );
      expect(answer, 'Hello board');
      expect(lastPath, '/chat/completions');
      expect(lastMethod, 'POST');
      expect(lastHeaders['authorization'], 'Bearer test-key');
      expect(lastBody['model'], 'test-model');
      expect(lastBody['temperature'], 0.3);
      final messages = lastBody['messages'] as List;
      expect(messages.length, 2);
      expect(messages[0]['role'], 'system');
      expect(messages[0]['content'], 'Be helpful.');
      expect(messages[1]['role'], 'user');
      expect(messages[1]['content'], 'Explain this');
    });

    test('chat maps 401/404/429 to typed AiExceptions', () async {
      chatStatus = 401;
      chatBody = '{"error": {"message": "Incorrect API key"}}';
      await expectLater(
        service.chat([
          {'role': 'user', 'content': 'hi'},
        ]),
        throwsA(
          isA<AiException>().having(
            (e) => e.kind,
            'kind',
            AiExceptionKind.unauthorized,
          ),
        ),
      );

      chatStatus = 404;
      await expectLater(
        service.chat([
          {'role': 'user', 'content': 'hi'},
        ]),
        throwsA(
          isA<AiException>().having(
            (e) => e.kind,
            'kind',
            AiExceptionKind.notFound,
          ),
        ),
      );

      chatStatus = 429;
      await expectLater(
        service.chat([
          {'role': 'user', 'content': 'hi'},
        ]),
        throwsA(
          isA<AiException>().having(
            (e) => e.kind,
            'kind',
            AiExceptionKind.rateLimited,
          ),
        ),
      );
    });

    test('chat throws emptyResponse when choices carry no text', () async {
      chatBody = '{"choices": []}';
      await expectLater(
        service.chat([
          {'role': 'user', 'content': 'hi'},
        ]),
        throwsA(
          isA<AiException>().having(
            (e) => e.kind,
            'kind',
            AiExceptionKind.emptyResponse,
          ),
        ),
      );
    });

    test('chat maps a refused connection to a network AiException',
        () async {
      // Bind then close a server to get a port nothing listens on.
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = closed.port;
      await closed.close(force: true);
      settings.aiBaseUrl = 'http://127.0.0.1:$deadPort';
      await expectLater(
        service.chat([
          {'role': 'user', 'content': 'hi'},
        ]),
        throwsA(
          isA<AiException>().having(
            (e) => e.kind,
            'kind',
            AiExceptionKind.network,
          ),
        ),
      );
    });

    test('gemini base URL gets the /openai suffix', () {
      settings
        ..aiProvider = 'gemini'
        ..aiBaseUrl = 'https://generativelanguage.googleapis.com/v1beta';
      expect(
        service.effectiveBaseUrl,
        'https://generativelanguage.googleapis.com/v1beta/openai',
      );
      settings.aiBaseUrl =
          'https://generativelanguage.googleapis.com/v1beta/openai';
      expect(
        service.effectiveBaseUrl,
        'https://generativelanguage.googleapis.com/v1beta/openai',
      );
    });
  });
}
