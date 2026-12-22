// A tour of vicodin: modules, the three lifetimes, child scopes that carry
// runtime values, typed arguments, async singletons and disposal.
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
  r.scoped<RequestLog>((c) => RequestLog(c()), dispose: (log) => log.flush());

  // Built on every request. A factory sees what the asking scope can see, so
  // this one receives the Request that is bound further down.
  r.factory<Handler>((c) => Handler(c(), c(), c()));

  // A factory with a typed argument.
  r.factoryWith<Greeting, GreetingArgs>(
    (c, args) =>
        Greeting(c(), '${args.formal ? 'Good day' : 'Hi'}, ${args.name}!'),
  );
});

Future<void> main() async {
  final app = Component([appModule]);

  // Build the async singletons once; from here on everything is synchronous.
  await app.ready();

  // A child scope that carries a runtime value.
  final request = app.bind<Request>(Request('/users/42'));

  final handler = request.resolve<Handler>();
  print(handler.handle());

  // Scoped: the same log for everything resolved from this request.
  print(identical(handler.log, request.resolve<RequestLog>())); // true

  // Singleton: shared by every scope of the app.
  print(identical(handler.users, app.resolve<UserRepository>())); // true

  // A typed argument, passed as a record.
  final greeting = request.resolveWith<Greeting, GreetingArgs>((
    name: 'Ada',
    formal: false,
  ));
  print(greeting.text);
  greeting.log.lines.add('greeted');

  // A helpful error instead of a null or a stack overflow.
  try {
    app.resolve<Handler>();
  } on ResolutionError catch (error) {
    print(error);
  }

  // Release what each scope created, most recent first.
  await request.dispose();
  await app.dispose();
}
