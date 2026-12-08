import 'dart:convert';
import 'dart:math';

import '../../domain/entities/food_component.dart';

class GeminiMealPromptBuilder {
  const GeminiMealPromptBuilder();

  String build({
    required List<FoodComponent> components,
    required String mealType,
    required String dietaryPreference,
    required String goal,
    required List<String> allergies,
    required List<String> healthConditions,
    required double bmi,
    required String bmiCategory,
    required String weatherCondition,
    required double temperatureCelsius,
    required int humidity,
    required int targetCalories,
    int mealCount = 5,
  }) {
    final minimumCalories = (targetCalories * 0.95).round();
    final maximumCalories = (targetCalories * 1.05).round();
    final minimumComponents = mealType == 'Breakfast' ? 2 : 3;

    return jsonEncode({
      'task': 'Generate $mealCount distinct Sri Lankan $mealType meals.',
      'profile': {
        'diet': dietaryPreference,
        'goal': goal,
        'allergies': allergies,
        'healthConditions': healthConditions,
        'bmi': bmi,
        'bmiCategory': bmiCategory,
        'weather': weatherCondition,
        'temperatureC': temperatureCelsius,
        'humidity': humidity,
      },
      'targetCalories': targetCalories,
      'rules': [
        'Use only foods below. Copy IDs exactly, including serving suffixes.',
        'Use at least $minimumComponents distinct foods with exactly one Base. '
            'Set baseFoodId to its ID and include it in componentIds.',
        'Pair foods using bestWith and avoidWith. For lunch and dinner, '
            'prefer a Base, Protein or Curry, and a Vegetable or Side.',
        'Respect the diet and allergies. Avoid HighAddedSugar for diabetes '
            'and HighSodium for hypertension. Consider the goal, BMI and weather.',
        'Scale calories and macros by the same realistic serving multiplier '
            'between 0.25 and 6. Prefer adjusting Base and Protein portions.',
        'Sum scaled nutrition. Keep each meal within '
            '$minimumCalories to $maximumCalories kcal.',
        'Use short descriptions, tags and portion summaries. No medical claims.',
        'Return compact JSON with only the top-level meals key. '
            'Use the example structure below with $mealCount actual meals. '
            'Do not include Markdown or repeat the input.',
      ],
      'outputExample': {
        'meals': [
          {
            'title': 'short title',
            'description': 'one short sentence',
            'tags': ['tag'],
            'portionSize': 'scaled portions',
            'totalCalories': targetCalories,
            'proteinG': 0,
            'carbsG': 0,
            'fatG': 0,
            'baseFoodId': 'base ID',
            'componentIds': ['food ID'],
          },
        ],
      },
      'foodColumns': [
        'id',
        'name',
        'role',
        'serving',
        'kcal',
        'proteinG',
        'carbsG',
        'fatG',
        'healthFlags',
        'allergens',
        'bestWith',
        'avoidWith',
      ],
      'foods': _pickPromptComponents(components)
          .map(
            (food) => [
              food.id,
              food.name,
              food.mealRole,
              food.servingLabel,
              food.nutrition.caloriesKcal,
              food.nutrition.proteinG,
              food.nutrition.carbsG,
              food.nutrition.fatG,
              food.healthFlags,
              food.allergenTags,
              food.llmHints['bestWith'] ?? [],
              food.llmHints['avoidWith'] ?? [],
            ],
          )
          .toList(growable: false),
    });
  }

  List<FoodComponent> _pickPromptComponents(List<FoodComponent> components) {
    final random = Random();

    List<FoodComponent> randomTake(Iterable<FoodComponent> items, int count) {
      final list = items.toList()..shuffle(random);
      return list.take(count).toList(growable: false);
    }

    /*
     * Include every available Base component.
     * This ensures Gemini receives every valid base image ID.
     */
    final bases = components.where(_isBaseComponent).toList(growable: false);

    final proteins = randomTake(
      components.where(
        (item) =>
            item.mealRole.trim().toLowerCase() == 'protein' ||
            item.mealRole.trim().toLowerCase() == 'curry' ||
            item.pairingRoles.any(
              (role) => role.trim().toLowerCase() == 'protein',
            ) ||
            item.category.toLowerCase().contains('protein'),
      ),
      6,
    );

    final vegetables = randomTake(
      components.where(
        (item) =>
            item.mealRole.trim().toLowerCase() == 'vegetable' ||
            item.pairingRoles.any(
              (role) => role.trim().toLowerCase() == 'vegetable',
            ) ||
            item.category.toLowerCase().contains('vegetable'),
      ),
      6,
    );

    final sides = randomTake(
      components.where(
        (item) =>
            item.mealRole.trim().toLowerCase() == 'side' ||
            item.pairingRoles.any(
              (role) => role.trim().toLowerCase() == 'side',
            ) ||
            item.name.toLowerCase().contains('sambol') ||
            item.name.toLowerCase().contains('sambal') ||
            item.name.toLowerCase().contains('mallum'),
      ),
      4,
    );

    final fallback = randomTake(components, 10);

    final selected = <String, FoodComponent>{};

    for (final item in [
      ...bases,
      ...proteins,
      ...vegetables,
      ...sides,
      ...fallback,
    ]) {
      selected[item.id] = item;
    }

    /*
     * Do not use take(25) directly because that could remove some Base
     * components when the dataset contains many Base items.
     *
     * All Base components are kept first. Remaining slots are filled with
     * proteins, vegetables, sides, and fallback items.
     */
    const maximumPromptComponents = 30;

    if (selected.length <= maximumPromptComponents) {
      return selected.values.toList(growable: false);
    }

    final result = <FoodComponent>[];
    final addedIds = <String>{};

    for (final base in bases) {
      if (addedIds.add(base.id)) {
        result.add(base);
      }
    }

    for (final component in selected.values) {
      if (result.length >= maximumPromptComponents) {
        break;
      }

      if (addedIds.add(component.id)) {
        result.add(component);
      }
    }

    return result;
  }

  bool _isBaseComponent(FoodComponent component) {
    return component.mealRole.trim().toLowerCase() == 'base';
  }
}
