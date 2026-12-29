// A tour of modules, request scopes, async startup and diagnostics.
//
// Run it with: dart run example/example.dart

import 'package:vicodin/vicodin.dart';

class Config {
  const Config({required this.databaseUrl});
  final String databaseUrl;
}

class Database {
  Database._(this.url);
  final String url;

  static Future<Database> open(String url) async {
    print('opening $url');
    return Database._(url);
  }

  Future<void> close() async => print('closing $url');
}

class UserRepository {
  UserRepository(this.database);
  final Database database;

  String nameOf(int id) => 'user #$id from ${database.url}';
}

/// A value that only exists while a request is being handled.
class Request {
  Request(this.path);
  final String path;
}

/// One per request: created on first use, released with the request.
class RequestLog {
  RequestLog(this.request);
  final Request request;
  final lines = <String>[];

  void flush() => print('${request.path}: ${lines.join(', ')}');
}

class Handler {
  Handler(this.request, this.users, this.log);
  final Request request;
  final UserRepository users;
  final RequestLog log;

  String handle() {
    log.lines.add('handled');
    return users.nameOf(int.parse(request.path.split('/').last));
  }
}

typedef GreetingArgs = ({String name, bool formal});

class Greeting {
  Greeting(this.log, this.text);
  final RequestLog log;
  final String text;
}

final appModule = Module((r) {
  // A value that already exists. The container never disposes it.
  r.value<Config>(const Config(databaseUrl: 'memory://demo'));

  // Built asynchronously, once. `dispose` runs when the component is disposed.
  r.singletonAsync<Database>(
    (c) => Database.open(c<Config>().databaseUrl),
    dispose: (database) => database.close(),
  );

  // Built once, on first use. `c()` resolves whatever type is expected.
  r.singleton<UserRepository>((c) => UserRepository(c()));

  // Built once per scope, and released with it.
  r.scopedAsync<RequestLog>(
    (c) async => RequestLog(c()),
    dispose: (log) => log.flush(),
  );

  // Built on every request. A factory sees what the asking scope can see, so
  // this one receives the Request that is bound further down.
  r.factoryAsync<Handler>(
    (c) async => Handler(c(), c(), await c.resolveAsync<RequestLog>()),
  );

  // A new greeting for each call, using the same scoped log as Handler.
  r.factoryWithAsync<Greeting, GreetingArgs>(
    (c, args) async => Greeting(
      await c.resolveAsync<RequestLog>(),
      '${args.formal ? 'Good day' : 'Hi'}, ${args.name}!',
    ),
  );
});

Future<void> main() async {
  final app = Component([appModule]);
  try {
    await app.ready(timeout: const Duration(seconds: 5));
    print(app.describe());

    // Both requests use the same repository and have their own log.
    Future<String> handle(Request request) =>
        app.withBound(request, (scope) async {
          final handler = await scope.resolveAsync<Handler>();
          final user = handler.handle();
          final greeting = await scope.resolveWithAsync<Greeting, GreetingArgs>(
            (name: user, formal: false),
          );
          assert(identical(handler.log, greeting.log));
          greeting.log.lines.add('greeted');
          return greeting.text;
        }); // Each log is flushed before the caller gets the result.

    final (first, second) = await (
      handle(Request('/users/42')),
      handle(Request('/users/7')),
    ).wait;
    print(first);
    print(second);

    // A separate scope can import modules of its own.
    await app.withScope((scope) async {
      // Validation skips Greeting because this scope has no GreetingArgs.
      print(await scope.validate());
    }, modules: [Module((r) => r.value<Request>(Request('/users/0')))]);
  } on ReadyTimeoutException catch (error) {
    for (final service in error.pending) {
      print(service);
    }
    for (final failure in error.failures) {
      print('Failed to start $failure');
    }
    rethrow;
  } finally {
    await app.dispose();
  }
}
