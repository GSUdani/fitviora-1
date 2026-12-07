
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:amplify_auth_cognito/amplify_auth_cognito.dart';

class CognitoAuthService {
  const CognitoAuthService();

  Future<String> getAccessToken() async {
    final cognitoPlugin = Amplify.Auth.getPlugin(
      AmplifyAuthCognito.pluginKey,
    );

    final session = await cognitoPlugin.fetchAuthSession();

    if (!session.isSignedIn) {
      throw Exception(
        'User is not authenticated.',
      );
    }

    return session.userPoolTokensResult.value
        .accessToken.raw;
  }
}
