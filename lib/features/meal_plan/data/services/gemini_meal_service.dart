import 'dart:convert';

import '../../domain/entities/ai_meal_recommendation.dart';
import 'meal_plan_llm_client.dart';

class GeminiMealService {
  const GeminiMealService({required this.apiKey, this.groqApiKey = ''});

  final String apiKey;
  final String groqApiKey;

  static const _string = {'type': 'string'};
  static const _number = {'type': 'number'};
  static const _integer = {'type': 'integer'};
  static const _boolean = {'type': 'boolean'};
  static const _strings = {'type': 'array', 'items': _string};

  static final _responseSchema = _object({
    'mealType': _string,
    'targetCalories': _integer,
    'mealCount': _integer,
    'meals': _array(
      _object({
        'title': _string,
        'description': _string,
        'tags': _strings,
        'portionSize': _string,
        'totalCalories': _number,
        'proteinG': _number,
        'carbsG': _number,
        'fatG': _number,
        'baseFoodId': _string,
        'componentIds': _strings,
        'components': _array(
          _object({
            'id': _string,
            'name': _string,
            'mealRole': _string,
            'baseServing': _string,
            'servingMultiplier': _number,
            'portion': _string,
            'calories': _number,
            'proteinG': _number,
            'carbsG': _number,
            'fatG': _number,
          }),
        ),
        'baseFoodVerification': _object({
          'baseFoodIdCopiedExactly': _boolean,
          'baseFoodIdExistsInAllowedBaseFoodIds': _boolean,
          'baseFoodIdExistsInComponentIds': _boolean,
          'selectedComponentMealRole': _string,
        }),
        'calorieVerification': _object({
          'targetCalories': _number,
          'calculatedCalories': _number,
          'differenceFromTarget': _number,
          'withinAllowedRange': _boolean,
        }),
        'whyRecommended': _strings,
        'weatherNote': _string,
        'goalNote': _string,
        'healthNote': _string,
      }),
    ),
  });

  static Map<String, Object> _object(Map<String, Object> properties) => {
    'type': 'object',
    'properties': properties,
    'required': properties.keys.toList(),
    'additionalProperties': false,
  };

  static Map<String, Object> _array(Map<String, Object> items) => {
    'type': 'array',
    'items': items,
  };

  Future<List<AiMealRecommendation>> generateMeals(String prompt) {
    return MealPlanLlmClient.shared.generate(
      geminiApiKey: apiKey,
      groqApiKey: groqApiKey,
      prompt: prompt,
      maxOutputTokens: 9000,
      responseSchema: _responseSchema,
      jsonOutput: true,
      parse: _parseMeals,
    );
  }

  List<AiMealRecommendation> _parseMeals(String responseText) {
    final decoded = jsonDecode(_removeMarkdownCodeBlock(responseText));
    if (decoded is! Map<String, dynamic> || decoded['meals'] is! List) {
      throw const FormatException('Expected a meals array');
    }

    // The view model resolves baseFoodId against the food component dataset.
    final recommendations = <AiMealRecommendation>[];
    final meals = decoded['meals'] as List;
    for (final rawMeal in meals.take(5)) {
      if (rawMeal is! Map<String, dynamic>) {
        continue;
      }

      try {
        final meal = AiMealRecommendation.fromJson(rawMeal);
        if (meal.title.trim().isNotEmpty &&
            meal.totalCalories > 0 &&
            meal.componentIds.any((id) => id.trim().isNotEmpty)) {
          recommendations.add(meal);
        }
      } catch (_) {
        // Keep any valid recommendations from the same response.
        continue;
      }
    }

    if (recommendations.isEmpty) {
      throw const FormatException('No valid meal recommendations');
    }
    return recommendations;
  }

  String _removeMarkdownCodeBlock(String value) {
    var cleaned = value.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned.replaceFirst(
        RegExp(r'^```(?:json)?\s*', caseSensitive: false),
        '',
      );
      cleaned = cleaned.replaceFirst(RegExp(r'\s*```$'), '');
    }
    return cleaned.trim();
  }
}
