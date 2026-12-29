import 'package:vicodin/vicodin.dart';

class Database {}

class Settings {
  Settings(this.database);
  final Database database;
}

Future<void> startApp(int deadlineMs) async {
  final app = Component([
    Module((r) {
      r.singletonAsync<Database>((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        return Database();
      });
      r.singletonAsync<Settings>(
        (c) async => Settings(await c.resolveAsync<Database>()),
      );
    }),
  ]);

  try {
    print('Starting · deadline ${deadlineMs}ms');
    try {
      await app.ready(timeout: Duration(milliseconds: deadlineMs));
    } on ReadyTimeoutException catch (error) {
      print('Timed out after ${deadlineMs}ms');
      for (final service in error.pending) {
        print(service);
      }
      // A timeout stops waiting. The original builders keep running.
      await app.ready();
    }
    print('Ready · ${app.resolve<Settings>().runtimeType} loaded');
  } finally {
    await app.dispose();
  }
}

Future<void> main() => startApp(200);
