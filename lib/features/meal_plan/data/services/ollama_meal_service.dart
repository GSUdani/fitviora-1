import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/entities/ai_meal_recommendation.dart';

class OllamaMealService {
  const OllamaMealService();

  // ------------------------------------------------------------
  // Ollama configuration
  // ------------------------------------------------------------

  static const String _baseUrl =
      'https://llm.clickworthy.cloud';

  static const String _model = 'llama3.2:3b';

  static const int _maxAttempts = 3;

  static const Duration _timeout = Duration(
    seconds: 120,
  );

  // ------------------------------------------------------------
  // Generate meal recommendations
  // ------------------------------------------------------------

  Future<List<AiMealRecommendation>> generateMeals(
    String prompt,
  ) async {
    if (prompt.trim().isEmpty) {
      throw Exception('Meal generation prompt is empty.');
    }

    for (var attempt = 1;
        attempt <= _maxAttempts;
        attempt++) {
      try {
        return await _generateWithModel(
          prompt: prompt,
        );
      } on _RetryableOllamaException catch (error) {
        if (attempt == _maxAttempts) {
          throw Exception(
            'Ollama failed after $_maxAttempts attempts. '
            'Last error: $error',
          );
        }
      } on http.ClientException catch (error) {
        if (attempt == _maxAttempts) {
          throw Exception(
            'Unable to connect to Ollama: $error',
          );
        }
      } on TimeoutException {
        throw Exception(
          'Ollama request timed out after '
          '${_timeout.inSeconds} seconds.',
        );
      }

      await Future.delayed(
        Duration(seconds: attempt * 3),
      );
    }

    throw Exception('Ollama meal generation failed.');
  }

  // ------------------------------------------------------------
  // Send request to self-hosted Ollama
  // ------------------------------------------------------------

  Future<List<AiMealRecommendation>> _generateWithModel({
    required String prompt,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/chat');

    final client = http.Client();

    late final http.Response response;

    try {
      response = await client
          .post(
            uri,
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'model': _model,

              // Disable streaming
              'stream': false,

              // Force JSON output
              'format': 'json',

              // Keep model loaded in RAM
              'keep_alive': -1,

              'messages': [
                {
                  'role': 'system',
                  'content': '''
You are a meal recommendation assistant.

Generate meal recommendations according to the
user's requirements.

Strict response rules:
1. Return only valid JSON.
2. Return a JSON object containing a "meals" array.
3. Follow the exact JSON structure in the user prompt.
4. Preserve all required field names and data types.
5. Do not include markdown or code blocks.
6. Do not include explanations outside the JSON.
7. Generate a maximum of 5 meals.
8. Use only food IDs supplied in the prompt.
9. Do not invent food IDs.
10. Use JSON numbers for numeric fields.
''',
                },
                {
                  'role': 'user',
                  'content': prompt,
                },
              ],

              // Model generation configuration
              'options': {
                'temperature': 0.3,
                'top_p': 0.8,
                'num_predict': 4096,
                'num_ctx': 8192,
              },
            }),
          )
          .timeout(_timeout);
    } finally {
      client.close();
    }

    // ------------------------------------------------------------
    // HTTP error handling
    // ------------------------------------------------------------

    if (response.statusCode != 200) {
      final statusCode = response.statusCode;

      if (statusCode == 429 ||
          statusCode == 500 ||
          statusCode == 502 ||
          statusCode == 503 ||
          statusCode == 504) {
        throw _RetryableOllamaException(
          'Ollama server returned HTTP $statusCode.',
        );
      }

      throw Exception(
        'Ollama $_model API failed with '
        'HTTP status $statusCode.',
      );
    }

    // ------------------------------------------------------------
    // Parse Ollama API response
    // ------------------------------------------------------------

    dynamic decodedResponse;

    try {
      decodedResponse = jsonDecode(
        utf8.decode(response.bodyBytes),
      );
    } on FormatException {
      throw Exception(
        'Ollama returned an invalid API response.',
      );
    }

    if (decodedResponse is! Map<String, dynamic>) {
      throw Exception(
        'Ollama returned an invalid response object.',
      );
    }

    // ------------------------------------------------------------
    // Check Ollama errors
    // ------------------------------------------------------------

    if (decodedResponse['error'] != null) {
      throw Exception(
        'Ollama error: ${decodedResponse['error']}',
      );
    }

    // ------------------------------------------------------------
    // Check whether generation reached token limit
    // ------------------------------------------------------------

    final doneReason =
        decodedResponse['done_reason']?.toString();

    if (doneReason == 'length') {
      throw Exception(
        'Ollama response was truncated because '
        'the maximum token limit was reached.',
      );
    }

    if (decodedResponse['done'] == false) {
      throw Exception(
        'Ollama returned an incomplete response.',
      );
    }

    // ------------------------------------------------------------
    // Extract message.content
    // ------------------------------------------------------------

    final message = decodedResponse['message'];

    if (message is! Map<String, dynamic>) {
      throw Exception(
        'Ollama returned an invalid message.',
      );
    }

    final content = message['content'];

    if (content is! String || content.trim().isEmpty) {
      throw Exception(
        'Ollama returned empty response content.',
      );
    }

    // ------------------------------------------------------------
    // Remove markdown code blocks if present
    // ------------------------------------------------------------

    final cleanedText = _removeMarkdownCodeBlock(
      content,
    );

    // ------------------------------------------------------------
    // Decode generated meal JSON
    // ------------------------------------------------------------

    dynamic decodedMealsResponse;

    try {
      decodedMealsResponse = jsonDecode(cleanedText);
    } on FormatException {
      throw _RetryableOllamaException(
        'Ollama returned invalid meal JSON.',
      );
    }

    if (decodedMealsResponse is! Map<String, dynamic>) {
      throw _RetryableOllamaException(
        'Ollama did not return a valid JSON object.',
      );
    }

    final mealsJson = decodedMealsResponse['meals'];

    if (mealsJson is! List || mealsJson.isEmpty) {
      throw _RetryableOllamaException(
        'Ollama returned an empty or invalid meals array.',
      );
    }

    // ------------------------------------------------------------
    // Convert Ollama JSON to AiMealRecommendation
    //
    // MealPlanViewModel remains responsible for correcting
    // baseFoodId using the real FoodComponent dataset.
    // ------------------------------------------------------------

    final recommendations = <AiMealRecommendation>[];

    for (final rawMeal in mealsJson.take(5)) {
      if (rawMeal is! Map) {
        continue;
      }

      try {
        final mealJson = Map<String, dynamic>.from(
          rawMeal,
        );

        recommendations.add(
          AiMealRecommendation.fromJson(
            mealJson,
          ),
        );
      } catch (_) {
        // Skip individual invalid meal recommendations.
        continue;
      }
    }

    if (recommendations.isEmpty) {
      throw _RetryableOllamaException(
        'Ollama returned no valid meal recommendations.',
      );
    }

    return recommendations;
  }

  // ------------------------------------------------------------
  // Remove markdown JSON code blocks
  // ------------------------------------------------------------

  String _removeMarkdownCodeBlock(
    String value,
  ) {
    var cleaned = value.trim();

    if (cleaned.startsWith('```')) {
      cleaned = cleaned.replaceFirst(
        RegExp(
          r'^```(?:json)?\s*',
          caseSensitive: false,
        ),
        '',
      );

      cleaned = cleaned.replaceFirst(
        RegExp(r'\s*```$'),
        '',
      );
    }

    return cleaned.trim();
  }
}

// ------------------------------------------------------------
// Retryable Ollama exception
// ------------------------------------------------------------

class _RetryableOllamaException implements Exception {
  const _RetryableOllamaException(this.message);

  final String message;

  @override
  String toString() => message;
}








// import 'dart:convert';

// import 'package:http/http.dart' as http;

// import '../../domain/entities/ai_meal_recommendation.dart';

// class GeminiMealService {
//   const GeminiMealService({
//     required this.apiKey,
//   });

//   final String apiKey;

//   static const String _liteModel = 'gemini-3.5-flash-lite';
//   static const String _fallbackModel = 'gemini-3.8-flash';

//   Future<List<AiMealRecommendation>> generateMeals(
//     String prompt,
//   ) async {
//     if (apiKey.trim().isEmpty) {
//       throw Exception('Gemini API key is missing');
//     }

//     Exception? lastError;

//     // ------------------------------------------------------------
//     // Try main model
//     // ------------------------------------------------------------

//     for (var attempt = 1; attempt <= 5; attempt++) {
//       try {
//         return await _generateWithModel(
//           prompt: prompt,
//           model: _liteModel,
//         );
//       } catch (error) {
//         lastError = error is Exception
//             ? error
//             : Exception(error.toString());

//         if (attempt < 5) {
//           await Future.delayed(
//             Duration(seconds: attempt * 2),
//           );
//         }
//       }
//     }

//     // ------------------------------------------------------------
//     // Fallback model
//     // ------------------------------------------------------------

//     try {
//       return await _generateWithModel(
//         prompt: prompt,
//         model: _fallbackModel,
//       );
//     } catch (error) {
//       throw Exception(
//         'Gemini failed after 5 retries with $_liteModel '
//         'and one fallback attempt with $_fallbackModel. '
//         'Last error: $error. '
//         'Previous error: $lastError',
//       );
//     }
//   }

//   Future<List<AiMealRecommendation>> _generateWithModel({
//     required String prompt,
//     required String model,
//   }) async {
//     final uri = Uri.parse(
//       'https://generativelanguage.googleapis.com/v1beta/models/'
//       '$model:generateContent?key=$apiKey',
//     );

//     final response = await http.post(
//       uri,
//       headers: const {
//         'Content-Type': 'application/json',
//       },
//       body: jsonEncode({
//         'contents': [
//           {
//             'parts': [
//               {
//                 'text': prompt,
//               },
//             ],
//           },
//         ],
//         'generationConfig': {
//           'temperature': 0.3,
//           'topP': 0.8,
//           'maxOutputTokens': 9000,
//           'responseMimeType': 'application/json',
//         },
//       }),
//     );

//     // ------------------------------------------------------------
//     // HTTP error
//     // ------------------------------------------------------------

//     if (response.statusCode != 200) {
//       throw Exception(
//         'Gemini $model API failed with status '
//         '${response.statusCode}: ${response.body}',
//       );
//     }

//     // ------------------------------------------------------------
//     // Parse Gemini API response
//     // ------------------------------------------------------------

//     final decodedResponse = jsonDecode(response.body);

//     if (decodedResponse is! Map<String, dynamic>) {
//       throw Exception(
//         'Gemini $model returned an invalid response object.',
//       );
//     }

//     final candidates = decodedResponse['candidates'];

//     if (candidates is! List || candidates.isEmpty) {
//       throw Exception(
//         'Gemini $model returned no candidates.',
//       );
//     }

//     final firstCandidate = candidates.first;

//     if (firstCandidate is! Map<String, dynamic>) {
//       throw Exception(
//         'Gemini $model returned an invalid candidate.',
//       );
//     }

//     final finishReason =
//         firstCandidate['finishReason']?.toString();

//     if (finishReason == 'MAX_TOKENS') {
//       throw Exception(
//         'Gemini $model response was cut because '
//         'the maximum token limit was reached.',
//       );
//     }

//     // ------------------------------------------------------------
//     // Get generated content
//     // ------------------------------------------------------------

//     final content = firstCandidate['content'];

//     if (content is! Map<String, dynamic>) {
//       throw Exception(
//         'Gemini $model returned invalid content.',
//       );
//     }

//     final parts = content['parts'];

//     if (parts is! List || parts.isEmpty) {
//       throw Exception(
//         'Gemini $model returned empty content.',
//       );
//     }

//     final firstPart = parts.first;

//     if (firstPart is! Map<String, dynamic>) {
//       throw Exception(
//         'Gemini $model returned an invalid content part.',
//       );
//     }

//     final responseText =
//         firstPart['text']?.toString().trim() ?? '';

//     if (responseText.isEmpty) {
//       throw Exception(
//         'Gemini $model response text is empty.',
//       );
//     }

//     // ------------------------------------------------------------
//     // Gemini should return JSON, but clean markdown just in case
//     // ------------------------------------------------------------

//     final cleanedText =
//         _removeMarkdownCodeBlock(responseText);

//     dynamic decodedMealsResponse;

//     try {
//       decodedMealsResponse =
//           jsonDecode(cleanedText);
//     } catch (error) {
//       throw Exception(
//         'Gemini $model returned invalid JSON: $error',
//       );
//     }

//     if (decodedMealsResponse
//         is! Map<String, dynamic>) {
//       throw Exception(
//         'Gemini $model did not return a valid JSON object.',
//       );
//     }

//     final mealsJson =
//         decodedMealsResponse['meals'];

//     if (mealsJson is! List) {
//       throw Exception(
//         'Gemini $model JSON does not contain '
//         'a valid meals array.',
//       );
//     }

//     // ------------------------------------------------------------
//     // Convert Gemini JSON → AiMealRecommendation
//     //
//     // IMPORTANT:
//     // We intentionally DO NOT correct baseFoodId here.
//     //
//     // MealPlanViewModel owns that responsibility because it has
//     // access to the real FoodComponent dataset.
//     // ------------------------------------------------------------

//     final recommendations =
//         <AiMealRecommendation>[];

//     for (final rawMeal in mealsJson.take(5)) {
//       if (rawMeal is! Map) {
//         continue;
//       }

//       try {
//         final mealJson =
//             Map<String, dynamic>.from(rawMeal);

//         recommendations.add(
//           AiMealRecommendation.fromJson(
//             mealJson,
//           ),
//         );
//       } catch (error) {
//         // Skip only the invalid individual meal.
//         continue;
//       }
//     }

//     if (recommendations.isEmpty) {
//       throw Exception(
//         'Gemini $model returned no valid '
//         'meal recommendations.',
//       );
//     }

//     return recommendations;
//   }

//   // ------------------------------------------------------------
//   // Gemini occasionally wraps JSON in ```json ... ```
//   // ------------------------------------------------------------

//   String _removeMarkdownCodeBlock(
//     String value,
//   ) {
//     var cleaned = value.trim();

//     if (cleaned.startsWith('```')) {
//       cleaned = cleaned.replaceFirst(
//         RegExp(
//           r'^```(?:json)?\s*',
//           caseSensitive: false,
//         ),
//         '',
//       );

//       cleaned = cleaned.replaceFirst(
//         RegExp(r'\s*```$'),
//         '',
//       );
//     }

//     return cleaned.trim();
//   }
// }


