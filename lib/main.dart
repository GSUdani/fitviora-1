import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'app/app.dart';
import 'core/services/cognito_auth_service.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await dotenv.load(fileName: '.env');

  try {
    await CognitoAuthService.configure(
      region: dotenv.maybeGet('AWS_REGION')?.trim() ?? '',
      userPoolId: dotenv.maybeGet('COGNITO_USER_POOL_ID')?.trim() ?? '',
      clientId: dotenv.maybeGet('COGNITO_CLIENT_ID')?.trim() ?? '',
    );
  } catch (error) {
    debugPrint('Meal authentication setup failed (${error.runtimeType}).');
  }

  runApp(const FitVioraApp());
}
