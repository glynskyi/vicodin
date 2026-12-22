import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Database {}

class Settings {
  Settings(this.database);
  final Database database;
}

class Repository {
  Repository(this.settings);
  final Settings settings;
}

class Clock {}

class Request {}

class Handler {
  Handler(this.request, this.repository);
  final Request request;
  final Repository repository;
}

class A {
  A(this.b);
  final B b;
}

class B {
  B(this.a);
  final A a;
}

final appModule = Module((r) {
  r.singletonAsync<Database>((c) async => Database());
  r.singletonAsync<Settings>((c) async => Settings(await c.resolveAsync()));
  r.singleton<Repository>((c) => Repository(c()));
});

Matcher invalid(Object? message) => throwsA(
  isA<ResolutionError>()
      .having((e) => e.message, 'message', message)
      .having((e) => e.path, 'path', isEmpty),
);

void main() {
  test('passes when everything can be built', () async {
    var builds = 0;
    final app = Component([
      appModule,
      Module((r) {
        r.factory<Clock>((c) {
          builds++;
          return Clock();
        });
      }),
    ]);

    await app.validate();

    expect(builds, 1);
    expect(app.resolve<Repository>().settings.database, isA<Database>());
    await app.validate();
    expect(builds, 2);
  });

  test('reports every failure at once', () async {
    final app = Component([
      appModule,
      Module((r) {
        r.factory<Handler>((c) => Handler(c(), c()));
        r.singleton<A>((c) => A(c()));
        r.singleton<B>((c) => B(c()));
        r.factory<Clock>((c) => throw const FormatException('broken'));
        r.singletonAsync<String>((c) async => '${await c.resolveAsync<int>()}');
      }),
    ]);

    await expectLater(
      app.validate(),
      invalid(
        allOf(
          startsWith('The component is not valid:\n'),
          contains(
            '  - String: ResolutionError: No registration for int.\n'
            '      path: String -> int',
          ),
          contains(
            '  - Handler: ResolutionError: No registration for Request.\n'
            '      path: Handler -> Request',
          ),
          contains('  - A: ResolutionError: Circular dependency on A.'),
          contains('  - B: ResolutionError: Circular dependency on B.'),
          contains('  - Clock: FormatException: broken'),
        ),
      ),
    );
  });

  test('checks request-level registrations from a bound child', () async {
    final app = Component([
      appModule,
      Module((r) => r.factory<Handler>((c) => Handler(c(), c()))),
    ]);

    await expectLater(app.validate(), invalid(contains('  - Handler:')));
    await app.bind<Request>(Request()).validate();
  });

  test('skips factoryWith until its argument is available', () async {
    final app = Component([
      Module((r) {
        r.factoryWith<Handler, Request>((c, request) => Handler(request, c()));
      }),
    ]);

    await app.validate();
    await expectLater(
      app.bind<Request>(Request()).validate(),
      invalid(contains('path: Handler -> Repository')),
    );
  });

  test('builds async singletons in the same order as ready', () async {
    Component tree() {
      final app = Component([
        Module((r) => r.singletonAsync<Database>((c) async => Database())),
      ]);
      return Component([
        Module((r) {
          // Resolves the parent's async singleton synchronously, which works
          // because the parent is made ready first.
          r.singletonAsync<Settings>((c) async => Settings(c()));
          r.singletonAsync<Repository>((c) async {
            await Future<void>.delayed(Duration.zero);
            return Repository(c());
          });
        }),
      ], parent: app);
    }

    await tree().ready();
    await tree().validate();
  });

  test('builds nothing once the component is being disposed', () async {
    final gate = Completer<void>();
    var builds = 0;
    final parent = Component([
      Module((r) {
        r.singletonAsync<Database>((c) async {
          await gate.future;
          return Database();
        });
      }),
    ]);
    final app = Component([
      Module((r) {
        r.singletonAsync<Clock>((c) async {
          builds++;
          return Clock();
        });
      }),
    ], parent: parent);

    final validation = app.validate();
    final disposal = app.dispose();
    gate.complete();

    await expectLater(
      validation,
      invalid(
        contains(
          '  - Clock: ResolutionError: Cannot resolve Clock: the component '
          'has been disposed.',
        ),
      ),
    );
    await disposal;
    expect(builds, 0);
  });
}
