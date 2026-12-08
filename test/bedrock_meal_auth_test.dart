import 'package:fitviora/core/services/cognito_auth_service.dart';
import 'package:fitviora/features/meal_plan/data/services/bedrock_meal_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reports unavailable sign-in when Cognito is unconfigured', () async {
    const auth = CognitoAuthService();
    final service = BedrockMealService(
      accessTokenProvider: auth.getAccessToken,
    );

    await expectLater(
      service.generateMeals('Generate breakfast recommendations.'),
      throwsA(
        predicate<Object>(
          (error) =>
              error.toString().contains('sign-in is unavailable in this app'),
        ),
      ),
    );
  });

  test(
    'requires a Cognito session when no access token is available',
    () async {
      final service = BedrockMealService(accessTokenProvider: () async => null);

      await expectLater(
        service.generateMeals('Generate breakfast recommendations.'),
        throwsA(
          predicate<Object>(
            (error) =>
              error.toString().contains('require an active Cognito session'),
          ),
        ),
      );
    },
  );
}
