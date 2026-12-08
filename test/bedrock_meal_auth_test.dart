import 'package:fitviora/features/meal_plan/data/services/bedrock_meal_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const prompt = 'Generate breakfast recommendations.';

  test('sends the Firebase ID token as a bearer token', () async {
    final service = BedrockMealService(
      idTokenProvider: () async => 'test-firebase-id-token',
    );
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.headers['authorization'], 'Bearer test-firebase-id-token');
      expect(request.body, contains(prompt));
      return http.Response('{"meals":[{"title":"Oatmeal"}]}', 200);
    });

    final meals = await http.runWithClient(
      () => service.generateMeals(prompt),
      () => client,
    );

    expect(meals.single.title, 'Oatmeal');
  });

  test(
    'a missing ID token prompts sign-in without sending a request',
    () async {
      final service = BedrockMealService(idTokenProvider: () async => null);

      await http.runWithClient(
        () => expectLater(
          service.generateMeals(prompt),
          throwsA(
            isA<Exception>().having(
              (error) => error.toString(),
              'message',
              contains('Sign in to FitViora'),
            ),
          ),
        ),
        () => fail('The meal API should not be called without an ID token.'),
      );
    },
  );

  test('an ID token retrieval error prompts the user to try again', () async {
    final service = BedrockMealService(
      idTokenProvider: () async => throw StateError('Token unavailable'),
    );

    await http.runWithClient(
      () => expectLater(
        service.generateMeals(prompt),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('Please try again'),
          ),
        ),
      ),
      () => fail('The meal API should not be called if token retrieval fails.'),
    );
  });
}
