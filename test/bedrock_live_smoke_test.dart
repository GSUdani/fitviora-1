import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  const runLive = bool.fromEnvironment('RUN_LIVE_MEAL_API_TEST');
  const toast = {
    'title': 'Toast',
    'description': 'Toast with an egg.',
    'tags': ['breakfast'],
    'portionSize': '100 g bread and 1 egg',
    'totalCalories': 340,
    'proteinG': 15,
    'carbsG': 50,
    'fatG': 8,
    'baseFoodId': 'white_bread_100g',
    'componentIds': ['white_bread_100g', 'egg_47g'],
  };

  test(
    'live meal endpoint returns Toast in the app schema',
    () async {
      final response = await http
          .post(
            Uri.parse(
              'https://k80qeq9nh8.execute-api.us-east-1.amazonaws.com/generate-meals',
            ),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'prompt':
                  'Return one breakfast meal using this exact JSON format: '
                  '${jsonEncode({
                    'meals': [toast],
                  })}',
            }),
          )
          .timeout(const Duration(seconds: 32));

      expect(response.statusCode, 200, reason: response.body);
      final result = jsonDecode(response.body) as Map<String, dynamic>;
      expect(result['success'], isTrue);
      final output =
          jsonDecode(result['response'] as String) as Map<String, dynamic>;
      final meals = output['meals'] as List<dynamic>;
      expect(meals, hasLength(1));
      final meal = meals.single as Map<String, dynamic>;
      expect(meal.keys, unorderedEquals(toast.keys));
      expect(meal['title'], 'Toast');

      stdout.writeln(meal['title']);
      final usage = result['usage'] as Map<String, dynamic>?;
      if (usage != null) {
        stdout.writeln(
          'Tokens: ${usage['inputTokens']} input, ${usage['outputTokens']} output',
        );
      }
    },
    skip: runLive ? false : 'Enable RUN_LIVE_MEAL_API_TEST to call Bedrock.',
    timeout: const Timeout(Duration(seconds: 40)),
  );
}
