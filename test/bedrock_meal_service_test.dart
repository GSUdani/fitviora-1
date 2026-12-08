import 'dart:convert';

import 'package:fitviora/features/meal_plan/data/services/bedrock_meal_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const prompt = 'Generate breakfast recommendations.';
  const service = BedrockMealService();

  test(
    'posts the meal prompt to the public endpoint without credentials',
    () async {
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(
          request.url.toString(),
          'https://k80qeq9nh8.execute-api.us-east-1.amazonaws.com/generate-meals',
        );
        expect(request.headers['authorization'], isNull);
        expect(request.headers['content-type'], 'application/json');
        expect(jsonDecode(request.body), {'prompt': contains(prompt)});
        return http.Response('{"meals":[{"title":"Oatmeal"}]}', 200);
      });

      final meals = await http.runWithClient(
        () => service.generateMeals(prompt),
        () => client,
      );

      expect(meals.single.title, 'Oatmeal');
    },
  );

  test('reports endpoint access denied when the request is rejected', () async {
    await http.runWithClient(
      () => expectLater(
        service.generateMeals(prompt),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('Access denied to the meal generation API.'),
          ),
        ),
      ),
      () => MockClient((_) async => http.Response('', 401)),
    );
  });
}
