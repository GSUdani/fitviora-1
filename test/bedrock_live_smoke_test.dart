import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  const runLive = bool.fromEnvironment('RUN_LIVE_MEAL_API_TEST');

  test(
    'live meal endpoint returns a one-word meal name',
    () async {
      final response = await http
          .post(
            Uri.parse(
              'https://k80qeq9nh8.execute-api.us-east-1.amazonaws.com/generate-meals',
            ),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'prompt':
                  'Suggest Toast. Return only {"meals":[{"name":"Toast"}]}.',
            }),
          )
          .timeout(const Duration(seconds: 32));

      expect(response.statusCode, 200, reason: response.body);
      final result = jsonDecode(response.body) as Map<String, dynamic>;
      final output =
          jsonDecode(result['response'] as String) as Map<String, dynamic>;
      final meals = output['meals'] as List<dynamic>;
      expect(meals, hasLength(1));
      final name = (meals.single as Map<String, dynamic>)['name'];
      expect(name, 'Toast');

      stdout.writeln(name);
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
