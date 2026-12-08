
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../../core/services/cognito_auth_service.dart';
import '../../domain/entities/ai_meal_recommendation.dart';

class BedrockMealService {
  const BedrockMealService({
    required this.accessTokenProvider,
    String? apiUrl,
  }) : _apiUrl = _buildApiUrl ?? apiUrl ?? _defaultApiUrl;

  // Cognito access token provider.
  final Future<String?> Function() accessTokenProvider;

  // ------------------------------------------------------------
  // Amazon Bedrock API configuration
  // ------------------------------------------------------------

  final String _apiUrl;
  static const String? _buildApiUrl = bool.hasEnvironment('BEDROCK_API_URL')
      ? String.fromEnvironment('BEDROCK_API_URL')
      : null;
  static const String _defaultApiUrl =
      'https://k80qeq9nh8.execute-api.us-east-1.amazonaws.com/generate-meals';

  static const int _maxAttempts = 2;

  static const Duration _timeout = Duration(
    seconds: 35,
  );

  // ------------------------------------------------------------
  // System instructions
  // ------------------------------------------------------------

  static const String _systemPrompt = '''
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
''';

  // ------------------------------------------------------------
  // Generate meal recommendations
  // ------------------------------------------------------------

  Future<List<AiMealRecommendation>> generateMeals(
    String prompt,
  ) async {
    if (prompt.trim().isEmpty) {
      throw Exception(
        'Meal generation prompt is empty.',
      );
    }

    for (var attempt = 1;
        attempt <= _maxAttempts;
        attempt++) {
      try {
        return await _generateWithBedrock(
          prompt: prompt,
        );
      } on _RetryableBedrockException catch (error) {
        if (attempt == _maxAttempts) {
          throw Exception(
            'Amazon Bedrock failed after '
            '$_maxAttempts attempts. '
            'Last error: $error',
          );
        }

        // Retry only throttled requests.
        await Future.delayed(
          Duration(seconds: attempt * 3),
        );
      } on http.ClientException {
        // Avoid duplicate inference charges.
        throw Exception(
          'Unable to connect to the meal generation API.',
        );
      } on TimeoutException {
        // Lambda may still be processing the original request.
        // Do not automatically retry timed-out requests.
        throw Exception(
          'Amazon Bedrock request timed out after '
          '${_timeout.inSeconds} seconds.',
        );
      }
    }

    throw Exception(
      'Amazon Bedrock meal generation failed.',
    );
  }

  // ------------------------------------------------------------
  // Retrieve Cognito access token
  // ------------------------------------------------------------

  Future<String> _getAccessToken() async {
    String? accessToken;

    try {
      accessToken = await accessTokenProvider();
    } on CognitoConfigurationException {
      throw Exception('Meal recommendation sign-in is unavailable in this app.');
    } catch (_) {
      throw Exception(
        'Could not check your meal recommendation session. Please try again.',
      );
    }

    if (accessToken == null || accessToken.trim().isEmpty) {
      throw Exception(
        'Meal recommendations require an active Cognito session.',
      );
    }

    return accessToken.trim();
  }

  // ------------------------------------------------------------
  // Send request to AWS API Gateway
  // ------------------------------------------------------------

  Future<List<AiMealRecommendation>> _generateWithBedrock({
    required String prompt,
  }) async {
    final uri = Uri.parse(_apiUrl);

    if (uri.scheme != 'https' || uri.host.isEmpty) {
      throw Exception(
        'Invalid or insecure Bedrock API endpoint.',
      );
    }

    // Obtain the current Cognito access token.
    final accessToken = await _getAccessToken();

    // Authentication is mandatory.
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Authorization': 'Bearer $accessToken',
    };

    final client = http.Client();

    late final http.Response response;

    try {
      response = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              'prompt': '''
$_systemPrompt

User requirements:

$prompt
''',
            }),
          )
          .timeout(_timeout);
    } finally {
      client.close();
    }

    // ------------------------------------------------------------
    // HTTP error handling
    // ------------------------------------------------------------

    final statusCode = response.statusCode;

    if (statusCode == 400) {
      throw Exception(
        'Invalid meal generation request.',
      );
    }

    if (statusCode == 401) {
      throw Exception(
        'Authentication session is invalid or expired. '
        'Please sign in again.',
      );
    }

    if (statusCode == 403) {
      throw Exception(
        'Access denied to the meal generation API.',
      );
    }

    if (statusCode == 413) {
      throw Exception(
        'The meal generation request is too large.',
      );
    }

    if (statusCode == 429) {
      throw const _RetryableBedrockException(
        'API request limit exceeded. '
        'Please try again later.',
      );
    }

    if (statusCode == 500) {
      throw Exception(
        'The meal generation service encountered '
        'an internal error.',
      );
    }

    if (statusCode == 502) {
      throw Exception(
        'AWS Lambda returned an invalid response.',
      );
    }

    if (statusCode == 503) {
      throw Exception(
        'The meal generation service is temporarily '
        'unavailable.',
      );
    }

    if (statusCode == 504) {
      throw Exception(
        'AWS API Gateway request timed out.',
      );
    }

    if (statusCode < 200 || statusCode >= 300) {
      throw Exception(
        'Amazon Bedrock API failed with '
        'HTTP status $statusCode.',
      );
    }

    // ------------------------------------------------------------
    // Decode API response
    // ------------------------------------------------------------

    dynamic decodedResponse;

    try {
      decodedResponse = jsonDecode(
        utf8.decode(response.bodyBytes),
      );
    } on FormatException {
      throw Exception(
        'AWS returned an invalid JSON response.',
      );
    }

    // ------------------------------------------------------------
    // Extract meal recommendation response
    // ------------------------------------------------------------

    final mealResponse = _extractMealResponse(
      decodedResponse,
    );

    final mealsJson = mealResponse['meals'];

    if (mealsJson is! List || mealsJson.isEmpty) {
      throw Exception(
        'Amazon Bedrock returned an empty '
        'or invalid meals array.',
      );
    }

    // ------------------------------------------------------------
    // Convert JSON into AiMealRecommendation entities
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
      throw Exception(
        'Amazon Bedrock returned no valid '
        'meal recommendations.',
      );
    }

    return recommendations;
  }

  // ------------------------------------------------------------
  // Extract generated JSON from supported response structures
  // ------------------------------------------------------------

  Map<String, dynamic> _extractMealResponse(
    dynamic response, {
    int depth = 0,
  }) {
    // Prevent excessive nested response processing.
    if (depth > 10) {
      throw Exception(
        'AWS returned an excessively nested response.',
      );
    }

    // Handle JSON returned as a string.
    if (response is String) {
      if (response.trim().isEmpty) {
        throw Exception(
          'Amazon Bedrock returned empty response content.',
        );
      }

      try {
        return _extractMealResponse(
          jsonDecode(
            _removeMarkdownCodeBlock(response),
          ),
          depth: depth + 1,
        );
      } on FormatException {
        throw Exception(
          'Amazon Bedrock returned invalid meal JSON.',
        );
      }
    }

    if (response is! Map) {
      throw Exception(
        'AWS returned an invalid response object.',
      );
    }

    final data = Map<String, dynamic>.from(response);

    // Check backend errors.
    if (data['error'] != null ||
        data['success'] == false) {
      throw Exception(
        'The meal generation API returned an error.',
      );
    }

    // Check whether generation exceeded token limits.
    final stopReason =
        data['stopReason'] ?? data['stop_reason'];

    if (stopReason == 'max_tokens' ||
        stopReason == 'length') {
      throw Exception(
        'Amazon Bedrock response exceeded '
        'the maximum output token limit.',
      );
    }

    // ------------------------------------------------------------
    // Format 1: Direct meals object
    //
    // {"meals": [...]}
    // ------------------------------------------------------------

    if (data['meals'] is List) {
      return data;
    }

    // ------------------------------------------------------------
    // Format 2: Lambda proxy response
    // ------------------------------------------------------------

    if (data['body'] != null) {
      final status = data['statusCode'];

      if (status is int &&
          (status < 200 || status >= 300)) {
        throw Exception(
          'Lambda returned HTTP status $status.',
        );
      }

      return _extractMealResponse(
        data['body'],
        depth: depth + 1,
      );
    }

    // ------------------------------------------------------------
    // Format 3: Amazon Bedrock Converse API
    // ------------------------------------------------------------

    final output = data['output'];

    if (output is Map) {
      final message = output['message'];

      if (message is Map) {
        final content = message['content'];

        if (content is List) {
          final generatedText = content
              .whereType<Map>()
              .map((item) => item['text'])
              .whereType<String>()
              .join();

          if (generatedText.trim().isNotEmpty) {
            return _extractMealResponse(
              generatedText,
              depth: depth + 1,
            );
          }
        }
      }
    }

    // ------------------------------------------------------------
    // Format 4: Simplified Lambda response
    // ------------------------------------------------------------

    for (final key in [
      'data',
      'result',
      'response',
      'text',
      'content',
      'generated_text',
      'output',
    ]) {
      final value = data[key];

      if (value is String || value is Map) {
        return _extractMealResponse(
          value,
          depth: depth + 1,
        );
      }
    }

    // ------------------------------------------------------------
    // Format 5: Text content array
    // ------------------------------------------------------------

    final content = data['content'];

    if (content is List) {
      final generatedText = content
          .whereType<Map>()
          .map((item) => item['text'])
          .whereType<String>()
          .join();

      if (generatedText.trim().isNotEmpty) {
        return _extractMealResponse(
          generatedText,
          depth: depth + 1,
        );
      }
    }

    throw Exception(
      'Unsupported Amazon Bedrock response structure.',
    );
  }

  // ------------------------------------------------------------
  // Remove markdown JSON code blocks
  // ------------------------------------------------------------

  String _removeMarkdownCodeBlock(String value) {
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
// Retryable Bedrock exception
// ------------------------------------------------------------

class _RetryableBedrockException implements Exception {
  const _RetryableBedrockException(this.message);

  final String message;

  @override
  String toString() => message;
}
