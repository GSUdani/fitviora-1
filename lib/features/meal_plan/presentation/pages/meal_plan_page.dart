import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../../../../core/constants/app_colors.dart';
import '../../data/repositories/food_component_repository.dart';
import '../../data/repositories/selected_meal_repository.dart';
import '../../data/repositories/user_meal_profile_repository.dart';
import '../../data/services/bedrock_meal_service.dart';
import '../viewmodels/meal_plan_view_model.dart';
import '../widgets/meal_card.dart';
import '../widgets/meal_type_tab.dart';
import '../widgets/smart_portions_info_card.dart';
import 'cooking_guide_page.dart';

class MealPlanPage extends StatefulWidget {
  const MealPlanPage({super.key});

  @override
  State<MealPlanPage> createState() =>
      _MealPlanPageState();
}

class _MealPlanPageState extends State<MealPlanPage> {
  String selectedMealType = 'Breakfast';

  late final MealPlanViewModel _viewModel;


  @override
  void initState() {
    super.initState();
    final apiUrl = dotenv.maybeGet('BEDROCK_API_URL')?.trim();

    _viewModel = MealPlanViewModel(
      repository: const FoodComponentRepository(),
      userProfileRepository: const UserMealProfileRepository(),
      selectedMealRepository: const SelectedMealRepository(),
      bedrockMealService: BedrockMealService(
        idTokenProvider: () async {
          final user = FirebaseAuth.instance.currentUser;
          return user == null ? null : await user.getIdToken();
        },
        apiUrl: apiUrl == null || apiUrl.isEmpty ? null : apiUrl,
      ),
    );

    _viewModel.addListener(_onViewModelChanged);
    _viewModel.loadMeals(mealType: selectedMealType);
  }

  void _onViewModelChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _changeMealType(
    String mealType,
  ) async {
    if (mealType == selectedMealType) {
      return;
    }

    setState(() {
      selectedMealType = mealType;
    });

    await _viewModel.changeMealType(
      mealType:mealType,
    );
  }

  @override
  void dispose() {
    _viewModel.removeListener(
      _onViewModelChanged,
    );

    _viewModel.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final meals = _viewModel.meals;

    final hasSelectedMeal =
        _viewModel.selectedMeal != null;

    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 16,
          ),
          child: Column(
            crossAxisAlignment:
                CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.only(
                  top: 8,
                  bottom: 12,
                ),
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: Color(0xFFE5E7EB),
                      width: 1,
                    ),
                  ),
                ),
                child: const Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Meal Recommendations',
                      maxLines: 1,
                      overflow:
                          TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight:
                            FontWeight.w900,
                        color: AppColors.gray900,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'AI-powered suggestions based on your profile',
                      maxLines: 2,
                      overflow:
                          TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight:
                            FontWeight.w700,
                        color: AppColors.gray600,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              Row(
                children: [
                  Expanded(
                    child: MealTypeTab(
                      label: 'Breakfast',
                      icon:
                          Icons.wb_sunny_outlined,
                      selected:
                          selectedMealType ==
                              'Breakfast',
                      onTap: () =>
                          _changeMealType(
                        'Breakfast',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MealTypeTab(
                      label: 'Lunch',
                      icon:
                          Icons.restaurant_outlined,
                      selected:
                          selectedMealType ==
                              'Lunch',
                      onTap: () =>
                          _changeMealType(
                        'Lunch',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MealTypeTab(
                      label: 'Dinner',
                      icon: Icons
                          .nightlight_round_outlined,
                      selected:
                          selectedMealType ==
                              'Dinner',
                      onTap: () =>
                          _changeMealType(
                        'Dinner',
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),

              if (_viewModel.loading)
                const Padding(
                  padding:
                      EdgeInsets.symmetric(
                    vertical: 40,
                  ),
                  child: Center(
                    child:
                        CircularProgressIndicator(),
                  ),
                )
              else if (_viewModel.error != null)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(
                    vertical: 20,
                  ),
                  child: Text(
                    _viewModel.error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color:
                          AppColors.destructive,
                      fontWeight:
                          FontWeight.w700,
                    ),
                  ),
                )
              else if (meals.isEmpty)
                const Padding(
                  padding:
                      EdgeInsets.symmetric(
                    vertical: 20,
                  ),
                  child: Text(
                    'No suitable meals found.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.gray600,
                      fontWeight:
                          FontWeight.w700,
                    ),
                  ),
                )
              else
                ...meals.map(
                  (meal) {
                    return MealCard(
                      title: meal.title,
                      categories: meal.tags,
                      calories:
                          meal.totalCalories,
                      protein:
                          '${meal.proteinG.round()}g',
                      carbs:
                          '${meal.carbsG.round()}g',
                      fat:
                          '${meal.fatG.round()}g',
                      portionSize:
                          meal.portionSize,
                      baseFoodId: meal.baseFoodId,

                      buttonText:
                          hasSelectedMeal
                              ? 'Make This Meal'
                              : 'Select This Meal',
                      onSelect: () async {
                        if (hasSelectedMeal) {
                          await Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  CookingGuidePage(
                                meal: meal,
                                mealType:
                                    selectedMealType,
                              ),
                            ),
                          );

                          return;
                        }

                        final success =
                            await _viewModel
                                .selectMeal(
                          meal: meal,
                          mealType:
                              selectedMealType,
                        );

                        if (!mounted) {
                          return;
                        }

                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(
                          SnackBar(
                            content: Text(
                              success
                                  ? 'Meal saved successfully.'
                                  : _viewModel
                                          .error ??
                                      'Failed to save meal.',
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),

              const SizedBox(height: 8),
              const SmartPortionsInfoCard(),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
