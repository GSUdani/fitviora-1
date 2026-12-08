import 'dart:async';

import 'package:fitviora/app/routes/app_routes.dart';
import 'package:fitviora/app/routes/route_generator.dart';
import 'package:fitviora/features/auth/presentation/pages/welcome_page.dart';
import 'package:fitviora/features/splash/presentation/pages/splash_page.dart';
import 'package:fitviora/features/splash/presentation/viewmodels/splash_view_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('Splash opens the welcome screen when routing resolves', (
    tester,
  ) async {
    final initialRoute = Completer<String>();

    await tester.pumpWidget(
      InheritedProvider<SplashViewModel>.value(
        value: _SplashViewModelStub(initialRoute.future),
        child: const MaterialApp(
          initialRoute: AppRoutes.splash,
          onGenerateRoute: RouteGenerator.generateRoute,
        ),
      ),
    );

    expect(find.byType(SplashPage), findsOneWidget);

    initialRoute.complete(AppRoutes.welcome);
    await tester.pumpAndSettle();

    expect(find.byType(WelcomePage), findsOneWidget);
    expect(find.byType(SplashPage), findsNothing);
  });
}

class _SplashViewModelStub extends Fake implements SplashViewModel {
  _SplashViewModelStub(this.initialRoute);

  final Future<String> initialRoute;

  @override
  Future<String> resolveInitialRoute() => initialRoute;
}
