import 'package:vicodin/vicodin.dart';

class TokenStore {}

class ApiClient {
  ApiClient(this.tokens);
  final TokenStore tokens;
}

class ProfileRepository {
  ProfileRepository(this.client);
  final ApiClient client;
}

Future<void> checkGraph(bool includeStore) async {
  final app = Component([
    Module((r) {
      if (includeStore) r.value(TokenStore());
      r.singleton<ApiClient>((c) => ApiClient(c()));
      r.factory<ProfileRepository>((c) => ProfileRepository(c()));
    }),
  ]);

  try {
    print(await app.validate(strict: true));
  } finally {
    await app.dispose();
  }
}

Future<void> main() => checkGraph(false);
