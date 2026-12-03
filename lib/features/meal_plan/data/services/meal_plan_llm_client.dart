import 'dart:async';
import 'dart:convert';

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
}

class MealPlanLlmException implements Exception {
  const MealPlanLlmException(this.message);

  final String message;

  @override
  String toString() => message;
}

class MealPlanLlmClient {
  MealPlanLlmClient._();

  static final shared = MealPlanLlmClient._();
  static const _attemptTimeout = Duration(seconds: 30);
  static const _totalTimeout = Duration(seconds: 90);

  Future<T> generate<T>({
    required String geminiApiKey,
    required String groqApiKey,
    required String prompt,
    required int maxOutputTokens,
    Map<String, Object>? responseSchema,
    required T Function(String) parse,
  }) async {
    final geminiKey = geminiApiKey.trim();
    final groqKey = groqApiKey.trim();
    final attempts = _Model.values.where(
      (model) => (model.isGroq ? groqKey : geminiKey).isNotEmpty,
    );

    if (attempts.isEmpty) {
      throw const MealPlanLlmException(
        'Set GEMINI_API_KEY or GROQ_API_KEY to generate a response.',
      );
    }

    final elapsed = Stopwatch()..start();
    final failures = <String>[];
    for (final model in attempts) {
      final remaining = _totalTimeout - elapsed.elapsed;
      if (remaining <= Duration.zero) {
        failures.add('overall time limit reached');
        break;
      }

      final timeout = remaining < _attemptTimeout ? remaining : _attemptTimeout;
      try {
        final output = await _request(
          model: model,
          apiKey: model.isGroq ? groqKey : geminiKey,
          prompt: prompt,
          maxOutputTokens: maxOutputTokens,
          responseSchema: responseSchema,
          timeout: timeout,
        );
        try {
          return parse(output);
        } on FormatException catch (error) {
          failures.add('${model.id}: output did not pass validation');
          _logFailure(model, 'Output validation failed: ${error.message}');
        }
      } on TimeoutException {
        failures.add('${model.id}: timed out');
        _logFailure(
          model,
          'Request timed out after ${timeout.inMilliseconds} ms',
        );
      } on http.ClientException {
        failures.add('${model.id}: network error');
        _logFailure(model, 'Network request failed');
      } on _ProviderException catch (error) {
        failures.add('${model.id}: HTTP ${error.statusCode}');
        _logFailure(model, 'HTTP ${error.statusCode}: ${error.details}');
      } on FormatException catch (error) {
        failures.add('${model.id}: incomplete or unreadable response');
        _logFailure(model, 'Unusable provider response: ${error.message}');
      }
    }

    throw MealPlanLlmException(
      'Could not generate a response. ${failures.join('. ')}.',
    );
  }

  Future<String> _request({
    required _Model model,
    required String apiKey,
    required String prompt,
    required int maxOutputTokens,
    required Map<String, Object>? responseSchema,
    required Duration timeout,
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
      Zone.current.print('[MealPlan LLM] ${model.id}: $details');
      return true;
    }());
  }
}
