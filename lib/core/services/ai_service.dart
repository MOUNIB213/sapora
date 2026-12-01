/// AiService: OpenAI-compatible chat client for the AI assistant.
///
/// Talks to whatever provider the user configured in [SettingsService]
/// (openai / gemini via its OpenAI-compatible endpoint / custom base URL).
/// No API key is ever logged or hardcoded — the key comes only from
/// [SettingsService.aiApiKey] (flutter_secure_storage) and is sent solely
/// as an `Authorization: Bearer` header to the configured base URL.
///
/// All failures surface as [AiException] with a user-readable [kind];
/// the UI maps the kind to a localized message. Never returns a silent
/// empty string on failure.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'settings_service.dart';

/// What went wrong with an AI call, in UI-mappable form.
enum AiExceptionKind {
  /// HTTP 401 — the key is missing, wrong, or revoked.
  unauthorized,

  /// HTTP 404 — the model or the endpoint does not exist at this base URL.
  notFound,

  /// HTTP 429 — rate limited / out of quota.
  rateLimited,

  /// Any other HTTP error status.
  httpError,

  /// No network / DNS / connection refused / TLS failure.
  network,

  /// The request timed out.
  timeout,

  /// The provider answered 200 but with no usable text.
  emptyResponse,

  /// The provider answered 200 but with unparseable JSON.
  badResponse,
}

/// Typed AI failure. [detail] is technical context (status code, host,
/// raw error) shown next to the localized message; it never contains the
/// API key.
class AiException implements Exception {
  const AiException(this.kind, [this.detail = '']);

  final AiExceptionKind kind;

  /// Extra context, e.g. "HTTP 401" or the underlying error string.
  final String detail;

  /// English fallback message (the panel localizes by [kind]).
  String get message {
    switch (kind) {
      case AiExceptionKind.unauthorized:
        return 'Unauthorized (401): the API key is invalid or expired.';
      case AiExceptionKind.notFound:
        return 'Not found (404): the model or endpoint does not exist at '
            'this base URL.';
      case AiExceptionKind.rateLimited:
        return 'Rate limited (429): too many requests or out of quota.';
      case AiExceptionKind.httpError:
        return 'The AI provider returned an error'
            '${detail.isEmpty ? '.' : ' ($detail).'}';
      case AiExceptionKind.network:
        return 'Network error: could not reach the AI provider'
            '${detail.isEmpty ? '.' : ' ($detail).'}';
      case AiExceptionKind.timeout:
        return 'The AI request timed out.';
      case AiExceptionKind.emptyResponse:
        return 'The AI provider returned an empty answer.';
      case AiExceptionKind.badResponse:
        return 'The AI provider returned a response that could not be read.';
    }
  }

  @override
  String toString() => 'AiException($kind): $message';
}

/// Provider presets for the OpenAI-compatible chat API.
class AiProviderPreset {
  const AiProviderPreset({required this.baseUrl, required this.model});

  final String baseUrl;
  final String model;
}

class AiService {
  AiService({required SettingsService settings, http.Client? client})
      : _settings = settings,
        _client = client ?? http.Client();

  final SettingsService _settings;
  final http.Client _client;

  static const Duration connectionTimeout = Duration(seconds: 10);
  static const Duration chatTimeout = Duration(seconds: 60);

  /// OpenAI-compatible presets. Gemini is reached through its
  /// OpenAI-compatible endpoint (`.../v1beta/openai`).
  static const Map<String, AiProviderPreset> presets = {
    'openai': AiProviderPreset(
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
    ),
    'gemini': AiProviderPreset(
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      model: 'gemini-2.0-flash',
    ),
  };

  String get provider => _settings.aiProvider;
  String get model => _settings.aiModel;

  /// The base URL actually used for requests. For Gemini, the
  /// OpenAI-compatible `/openai` suffix is appended when the stored URL
  /// lacks it (older settings stored the plain `.../v1beta` URL).
  String get effectiveBaseUrl {
    var url = _settings.aiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (provider == 'gemini' && !url.endsWith('/openai')) {
      url = '$url/openai';
    }
    return url;
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_settings.aiApiKey != null && _settings.aiApiKey!.isNotEmpty)
          'Authorization': 'Bearer ${_settings.aiApiKey}',
      };

  /// Returns true only when `GET {baseUrl}/models` answers HTTP 200
  /// within [connectionTimeout]. Any error or non-200 status is false —
  /// this method never throws.
  Future<bool> testConnection() async {
    final baseUrl = effectiveBaseUrl;
    if (baseUrl.isEmpty) return false;
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl/models'), headers: _headers)
          .timeout(connectionTimeout);
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Sends one chat-completions request and returns the assistant's text.
  ///
  /// Request shape (OpenAI-compatible):
  /// ```json
  /// POST {baseUrl}/chat/completions
  /// { "model": "<model>", "messages": [{"role": "...", "content": "..."}],
  ///   "temperature": 0.3 }
  /// ```
  /// Expected response shape:
  /// ```json
  /// { "choices": [ { "message": { "role": "assistant",
  ///                               "content": "<answer>" } } ] }
  /// ```
  /// Throws [AiException] on 401/404/429/other HTTP errors, network
  /// failures, timeouts, and empty/unparseable answers.
  Future<String> chat(
    List<Map<String, String>> messages, {
    String? systemPrompt,
  }) async {
    final baseUrl = effectiveBaseUrl;
    if (baseUrl.isEmpty) {
      throw const AiException(
        AiExceptionKind.network,
        'no base URL configured',
      );
    }
    final requestMessages = <Map<String, String>>[
      if (systemPrompt != null && systemPrompt.isNotEmpty)
        {'role': 'system', 'content': systemPrompt},
      ...messages,
    ];
    final body = jsonEncode({
      'model': _settings.aiModel,
      'messages': requestMessages,
      'temperature': 0.3,
    });

    http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('$baseUrl/chat/completions'),
            headers: _headers,
            body: body,
          )
          .timeout(chatTimeout);
    } on TimeoutException {
      throw const AiException(AiExceptionKind.timeout);
    } on SocketException catch (e) {
      throw AiException(AiExceptionKind.network, e.message);
    } on HttpException catch (e) {
      throw AiException(AiExceptionKind.network, e.message);
    } on http.ClientException catch (e) {
      throw AiException(AiExceptionKind.network, e.message);
    }

    if (response.statusCode != 200) {
      throw _mapHttpError(response.statusCode, response.body);
    }

    late final Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw const AiException(AiExceptionKind.badResponse);
    }
    final content = _extractContent(decoded);
    if (content == null || content.trim().isEmpty) {
      throw const AiException(AiExceptionKind.emptyResponse);
    }
    return content;
  }

  static String? _extractContent(Map<String, dynamic> decoded) {
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final first = choices.first;
    if (first is! Map) return null;
    final message = first['message'];
    if (message is! Map) return null;
    final content = message['content'];
    if (content is String) return content;
    // Some providers return content as a list of parts.
    if (content is List) {
      final parts = content
          .whereType<Map>()
          .map((p) => p['text'])
          .whereType<String>()
          .toList();
      if (parts.isEmpty) return null;
      return parts.join('\n');
    }
    return null;
  }

  static AiException _mapHttpError(int status, String body) {
    var detail = 'HTTP $status';
    // Surface the provider's own error message when it gives one, but
    // never echo anything that could contain a credential.
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map && error['message'] is String) {
          detail = 'HTTP $status: ${error['message']}';
        } else if (error is String) {
          detail = 'HTTP $status: $error';
        }
      }
    } catch (_) {
      // Keep the plain status detail.
    }
    switch (status) {
      case 401:
        return AiException(AiExceptionKind.unauthorized, detail);
      case 404:
        return AiException(AiExceptionKind.notFound, detail);
      case 429:
        return AiException(AiExceptionKind.rateLimited, detail);
      default:
        return AiException(AiExceptionKind.httpError, detail);
    }
  }

  void close() => _client.close();
}
