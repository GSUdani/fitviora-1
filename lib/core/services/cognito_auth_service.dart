import 'dart:convert';

import 'package:amplify_auth_cognito/amplify_auth_cognito.dart';
import 'package:amplify_flutter/amplify_flutter.dart';

class CognitoAuthService {
  const CognitoAuthService();

  static Future<void> configure({
    required String region,
    required String userPoolId,
    required String clientId,
  }) async {
    if (Amplify.isConfigured ||
        region.isEmpty ||
        userPoolId.isEmpty ||
        clientId.isEmpty) {
      return;
    }

    await Amplify.addPlugin(AmplifyAuthCognito());
    await Amplify.configure(
      jsonEncode({
        'version': '1',
        'auth': {
          'aws_region': region,
          'user_pool_id': userPoolId,
          'user_pool_client_id': clientId,
        },
      }),
    );
  }

  Future<String?> getAccessToken() async {
    if (!Amplify.isConfigured) {
      throw const CognitoConfigurationException();
    }

    final cognitoPlugin = Amplify.Auth.getPlugin(AmplifyAuthCognito.pluginKey);

    try {
      final session = await cognitoPlugin.fetchAuthSession();
      if (!session.isSignedIn) {
        return null;
      }
      return session.userPoolTokensResult.value.accessToken.raw;
    } on SignedOutException {
      return null;
    } on SessionExpiredException {
      return null;
    }
  }
}

class CognitoConfigurationException implements Exception {
  const CognitoConfigurationException();
}
