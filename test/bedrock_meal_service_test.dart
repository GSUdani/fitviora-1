import 'dart:convert';

import 'package:fitviora/features/meal_plan/data/repositories/food_component_repository.dart';
import 'package:fitviora/features/meal_plan/data/services/bedrock_meal_service.dart';
import 'package:fitviora/features/meal_plan/data/services/food_component_filter_service.dart';
import 'package:fitviora/features/meal_plan/data/services/gemini_meal_prompt_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const prompt = 'Generate breakfast recommendations.';
  const service = BedrockMealService();
  const runLiveContract = bool.fromEnvironment('RUN_LIVE_MEAL_CONTRACT_TEST');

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

  test(
    'keeps a full breakfast request compact and decodes a valid meal response',
    () async {
      final mealPrompt = await _breakfastPrompt();
      final roles = _foodRoles(mealPrompt);
      final baseId = roles.entries
          .firstWhere((food) => food.value == 'base')
          .key;
      final sideId = roles.entries
          .firstWhere((food) => food.value != 'base')
          .key;
      final response = http.Response(
        jsonEncode({
          'success': true,
          'response': jsonEncode({
            'meals': List.generate(
              5,
              (index) => {
                'title': 'Breakfast bowl ${index + 1}',
                'description': 'A savory breakfast bowl.',
                'tags': ['breakfast'],
                'portionSize': 'One bowl',
                'totalCalories': 450,
                'proteinG': 15,
                'carbsG': 66,
                'fatG': 14,
                'baseFoodId': baseId,
                'componentIds': [baseId, sideId],
              },
            ),
          }),
          'stopReason': 'end_turn',
        }),
        200,
      );

      final recommendations = await http.runWithClient(
        () => service.generateMeals(mealPrompt),
        () => MockClient((request) async {
          expect(request.bodyBytes.length, lessThan(10000));
          return response;
        }),
      );
      _expectBreakfastResponse(response, roles);
      expect(recommendations, hasLength(5));
      expect(recommendations.first.title, 'Breakfast bowl 1');
      expect(recommendations.first.totalCalories, 450);
      expect(recommendations.first.componentIds, [baseId, sideId]);
    },
  );

  test(
    'live API returns five usable meals for the app breakfast prompt',
    () async {
      final mealPrompt = await _fixedBreakfastPrompt();
      final client = http.Client();
      addTearDown(client.close);
      late http.Response response;

      final meals = await http.runWithClient(
        () => service.generateMeals(mealPrompt),
        () => MockClient((request) async {
          response = await client.post(
            request.url,
            headers: request.headers,
            body: request.bodyBytes,
          );
          if (response.statusCode >= 400) {
            printOnFailure(
              'Meal API HTTP ${response.statusCode}: ${response.body}',
            );
          }
          return response;
        }),
      );

      _expectBreakfastResponse(response, _foodRoles(mealPrompt));
      expect(meals, hasLength(5));
    },
    skip: runLiveContract
        ? false
        : 'Enable RUN_LIVE_MEAL_CONTRACT_TEST to call Bedrock.',
    timeout: const Timeout(Duration(seconds: 80)),
  );

  test('reports the backend request ID on an invalid response', () async {
    await http.runWithClient(
      () => expectLater(
        service.generateMeals(prompt),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('Request ID: meal-request-123.'),
          ),
        ),
      ),
      () => MockClient(
        (_) async => http.Response(
          '{"success":false,"requestId":"meal-request-123"}',
          502,
        ),
      ),
    );
  });
}

Future<String> _fixedBreakfastPrompt() async {
  const foodIds = {
    'white_bread_100g',
    'roast_paan_100g',
    'coconut_roti_100g',
    'idiyappam_100g',
    'hoppers_30g',
    'kiribath_100g',
    'egg_47g',
    'dhal_curry_100g',
    'coconut_sambal_50g',
    'lunu_miris_10g',
  };
  final prompt = await _breakfastPrompt(foodIds: foodIds);
  final payload = jsonDecode(prompt) as Map<String, dynamic>;
  final foods = (payload['foods'] as List).cast<List>();
  expect(foods.map((food) => food.first), unorderedEquals(foodIds));
  // The builder shuffles candidates. Sort these fixed rows for repeatable input.
  foods.sort((a, b) => (a.first as String).compareTo(b.first as String));
  return jsonEncode(payload);
}

Future<String> _breakfastPrompt({Set<String>? foodIds}) async {
  final catalog = await const FoodComponentRepository().getAllFoodComponents();
  final foods = const FoodComponentFilterService().filter(
    components: foodIds == null
        ? catalog
        : catalog.where((food) => foodIds.contains(food.id)).toList(),
    mealType: 'Breakfast',
    dietaryPreference: 'Any',
    healthConditions: [],
  );
  return const GeminiMealPromptBuilder().build(
    components: foods,
    mealType: 'Breakfast',
    dietaryPreference: 'Any',
    goal: 'Maintenance',
    allergies: [],
    healthConditions: [],
    bmi: 22,
    bmiCategory: 'Normal',
    weatherCondition: 'Unknown',
    temperatureCelsius: 0,
    humidity: 0,
    targetCalories: 450,
    mealCount: 5,
  );
}

Map<String, String> _foodRoles(String prompt) {
  final payload = jsonDecode(prompt) as Map<String, dynamic>;
  return {
    for (final food in (payload['foods'] as List).cast<List>())
      food[0] as String: (food[2] as String).trim().toLowerCase(),
  };
}

void _expectBreakfastResponse(
  http.Response response,
  Map<String, String> roles,
) {
  final envelope = jsonDecode(response.body) as Map<String, dynamic>;
  expect(envelope['success'], isTrue);
  final result =
      jsonDecode(envelope['response'] as String) as Map<String, dynamic>;
  final meals = (result['meals'] as List).cast<Map<String, dynamic>>();
  expect(meals, hasLength(5));
  final titles = <String>{};

  for (final meal in meals) {
    for (final field in ['title', 'description', 'portionSize', 'baseFoodId']) {
      expect(
        meal[field],
        isA<String>().having((value) => value.trim(), field, isNotEmpty),
      );
    }
    expect(
      titles.add(meal['title'] as String),
      isTrue,
      reason: 'Meal titles should be distinct.',
    );
    expect(
      meal['tags'],
      isA<List>().having(
        (tags) => tags.every((tag) => tag is String),
        'string tags',
        isTrue,
      ),
    );
    expect(meal['totalCalories'], inInclusiveRange(428, 473));
    for (final macro in ['proteinG', 'carbsG', 'fatG']) {
      expect(
        meal[macro],
        isA<num>().having(
          (value) => value.isFinite && value >= 0,
          macro,
          isTrue,
        ),
      );
    }

    final ids = (meal['componentIds'] as List).cast<String>();
    expect(ids, hasLength(greaterThanOrEqualTo(2)));
    expect(ids.toSet(), hasLength(ids.length));
    expect(ids, everyElement(isIn(roles.keys)));
    expect(ids.where((id) => roles[id] == 'base'), [meal['baseFoodId']]);
  }
}
