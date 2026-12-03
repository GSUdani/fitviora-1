import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;

enum _Model {
  geminiFlashLite('gemini-3.5-flash-lite'),
  groqGptOss20b('openai/gpt-oss-20b', isGroq: true),
  geminiFlash('gemini-3.8-flash'),
  groqGptOss120b('openai/gpt-oss-120b', isGroq: true),
  gemini36Flash('gemini-3.6-flash');

  const _Model(this.id, {this.isGroq = false});

  final String id;
  final bool isGroq;
}

class _ProviderException implements Exception {
  const _ProviderException(this.statusCode, this.details);

  final int statusCode;
  final String details;

  bool get isTransient =>
      statusCode == 408 || statusCode == 429 || statusCode >= 500;
}

class MealPlanLlmClient {
  MealPlanLlmClient._();

  static final shared = MealPlanLlmClient._();
  static const _attemptTimeout = Duration(seconds: 30);
  static const _totalTimeout = Duration(seconds: 90);
  static const _retryDelay = Duration(seconds: 1);

  int _nextModelIndex = 0;

  Future<T> generate<T>({
    required String geminiApiKey,
    required String groqApiKey,
    required String prompt,
    required int maxOutputTokens,
    Map<String, Object>? responseSchema,
    bool jsonOutput = false,
    required T Function(String) parse,
  }) async {
    final geminiKey = geminiApiKey.trim();
    final groqKey = groqApiKey.trim();
    final models = _Model.values;
    final attempts = <_Model>[];

    for (var offset = 0; offset < models.length; offset++) {
      final index = (_nextModelIndex + offset) % models.length;
      final model = models[index];
      if ((model.isGroq ? groqKey : geminiKey).isNotEmpty) {
        attempts.add(model);
      }
    }

    if (attempts.isEmpty) {
      throw StateError('Set GEMINI_API_KEY or GROQ_API_KEY to generate meals.');
    }

    // Reserve the next starting model before any HTTP call can yield.
    _nextModelIndex = (attempts.first.index + 1) % models.length;

    final elapsed = Stopwatch()..start();
    final retryable = <_Model>[];
    for (var pass = 0; pass < 2; pass++) {
      final retrying = pass == 1;
      if (retrying) {
        if (retryable.isEmpty ||
            _totalTimeout - elapsed.elapsed <= _retryDelay) {
          break;
        }
        await Future<void>.delayed(_retryDelay);
      }

      for (final model in retrying ? retryable : attempts) {
        final remaining = _totalTimeout - elapsed.elapsed;
        if (remaining <= Duration.zero) break;

        final timeout = remaining < _attemptTimeout
            ? remaining
            : _attemptTimeout;
        final apiKey = model.isGroq ? groqKey : geminiKey;
        try {
          final output = await _request(
            model: model,
            apiKey: apiKey,
            prompt: prompt,
            maxOutputTokens: maxOutputTokens,
            responseSchema: responseSchema,
            timeout: timeout,
          );
          try {
            return parse(output);
          } on FormatException catch (error) {
            _logFailure(model, 'Output validation failed: ${error.message}');
          }
        } on TimeoutException {
          _logFailure(
            model,
            'Request timed out after ${timeout.inMilliseconds} ms',
          );
          if (!retrying) retryable.add(model);
        } on http.ClientException {
          _logFailure(model, 'Network request failed');
          if (!retrying) retryable.add(model);
        } on _ProviderException catch (error) {
          _logFailure(model, 'HTTP ${error.statusCode}: ${error.details}');
          if (!retrying && error.isTransient) retryable.add(model);
        } on FormatException catch (error) {
          _logFailure(model, 'Unusable provider response: ${error.message}');
        }
      }
    }

    throw Exception('Could not generate a response. Please try again.');
    final failures = <String>[];
    for (final model in attempts) {
      try {
        final output = await _request(
          model: model,
          apiKey: model.isGroq ? groqKey : geminiKey,
          prompt: prompt,
          maxOutputTokens: maxOutputTokens,
          jsonOutput: jsonOutput,
        );
        return parse(output);
      } on TimeoutException {
        failures.add('${model.id} timed out');
      } on http.ClientException {
        failures.add('${model.id} had a network error');
      } on FormatException {
        failures.add('${model.id} returned invalid output');
      } on Exception catch (error) {
        failures.add('${model.id}: $error');
      }
    }

    throw Exception('All configured models failed. ${failures.join('; ')}.');
  }

  Future<String> _request({
    required _Model model,
    required String apiKey,
    required String prompt,
    required int maxOutputTokens,
    required Map<String, Object>? responseSchema,
    required Duration timeout,
    required bool jsonOutput,
  }) async {
    final uri = model.isGroq
        ? Uri.https('api.groq.com', '/openai/v1/chat/completions')
        : Uri.https(
            'generativelanguage.googleapis.com',
            '/v1beta/models/${model.id}:generateContent',
          );

    final body = model.isGroq
        ? {
            'model': model.id,
            'messages': [
              {'role': 'user', 'content': prompt},
            ],
            'reasoning_effort': 'low',
            'max_completion_tokens': maxOutputTokens,
            if (responseSchema != null) ...{
              'reasoning_format': 'hidden',
              'response_format': {
                'type': 'json_schema',
                'json_schema': {
                  'name': 'meal_recommendations',
                  'strict': true,
                  'schema': responseSchema,
                },
              },
            },
          }
        : {
            'contents': [
              {
                'parts': [
                  {'text': prompt},
                ],
              },
            ],
            'generationConfig': {
              'thinkingConfig': {'thinkingLevel': 'LOW'},
              'maxOutputTokens': maxOutputTokens,
              if (responseSchema != null) ...{
                'responseMimeType': 'application/json',
                'responseJsonSchema': responseSchema,
              },
            },
          };

    final client = http.Client();
    final http.Response response;
    try {
      response = await client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              if (model.isGroq)
                'Authorization': 'Bearer $apiKey'
              else
                'x-goog-api-key': apiKey,
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } finally {
      client.close();
    }

    if (response.statusCode != 200) {
      throw _ProviderException(
        response.statusCode,
        _providerErrorDetails(response, apiKey),
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final text = (model.isGroq ? _groqText(decoded) : _geminiText(decoded))
        .trim();
    if (text.isEmpty) {
      throw const FormatException('Empty response text');
    }
    return text;
  }

  String _groqText(Object? body) {
    if (body case {'choices': [final Map choice, ...]}) {
      final reason = choice['finish_reason'];
      if (reason != 'stop') {
        throw FormatException('Groq finish reason: ${reason ?? 'missing'}');
      }
      if (choice case {'message': {'content': String text}}) return text;
    }
    throw const FormatException('Missing or incomplete Groq response');
  }

  String _geminiText(Object? body) {
    if (body case {'candidates': [final Map candidate, ...]}) {
      final reason = candidate['finishReason'];
      if (reason != 'STOP') {
        throw FormatException('Gemini finish reason: ${reason ?? 'missing'}');
      }
      if (candidate case {'content': {'parts': List parts}}) {
        return [
          for (final part in parts)
            if (part case {'text': String text} when part['thought'] != true)
              text,
        ].join();
      }
    }
    if (body case {'promptFeedback': {'blockReason': String reason}}) {
      throw FormatException('Gemini prompt blocked: $reason');
    }
    throw const FormatException('Missing or incomplete Gemini response');
  }

  String _providerErrorDetails(http.Response response, String apiKey) {
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body case {'error': Map error}) {
        final details =
            [
                  error['status'] ?? error['code'] ?? error['type'],
                  error['message'],
                ]
                .whereType<String>()
                .join(' ')
                .replaceAll(apiKey, '[redacted]')
                .replaceAll(RegExp(r'\s+'), ' ');
        if (details.length > 300) return '${details.substring(0, 300)}…';
        if (details.isNotEmpty) return details;
      }
    } on FormatException {
      // Some transient provider errors have a non-JSON body.
    }
    return 'Provider sent no structured error details';
  }

  void _logFailure(_Model model, String details) {
    assert(() {
      developer.log('${model.id}: $details', name: 'meal_plan_llm');
      return true;
    }());
  }
}
