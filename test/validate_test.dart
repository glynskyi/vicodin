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

    final report = await app.validate();
    expect(report.checked, 0);
    expect(report.skipped.single.type, Handler);
    expect(report.skipped.single.argument, Request);
    expect(report.skipped.single.named, isNull);
    expect(() => report.skipped.clear(), throwsUnsupportedError);
    await expectLater(
      app.bind<Request>(Request()).validate(),
      invalid(contains('path: Handler -> Repository')),
    );
  });

  test('strict validation reports each skipped factory by qualifier', () async {
    final app = Component([
      Module((r) {
        r.factoryWith<String, int>((_, id) => 'user $id', named: 'profile');
        r.factoryWith<String, Request>((_, request) => 'ok', named: 'status');
      }),
    ]);
    addTearDown(app.dispose);
    final report = await app.validate();
    expect(report.skipped.map((s) => s.named), ['profile', 'status']);
    expect(report.toString(), contains('needs an argument of type int'));
    await expectLater(
      app.validate(strict: true),
      invalid(
        allOf(
          contains('Skipped String (named: profile)'),
          contains('Skipped String (named: status)'),
        ),
      ),
    );
    await app.withBound(42, (scope) async {
      final partial = await scope.validate();
      expect(partial.checked, 2);
      expect(partial.skipped.single.named, 'status');
      final complete = await scope.withBound(
        Request(),
        (child) => child.validate(strict: true),
      );
      expect(complete.checked, 4);
      expect(complete.skipped, isEmpty);
    });
  });

  test(
    'an unnamed factory with matching result and argument needs a sample',
    () async {
      final app = Component([
        Module((r) => r.factoryWith<String, String>((_, s) => s.trim())),
      ]);
      addTearDown(app.dispose);
      final report = await app.validate();
      expect(report.skipped.single.argument, String);
      expect(app.resolveAll<String>(), isEmpty);
      expect(
        () => app.resolve<String>(),
        throwsA(
          isA<ResolutionError>().having(
            (error) => error.message,
            'message',
            contains('resolveWith<String, String>'),
          ),
        ),
      );
    },
  );

  test(
    'validation warms async scoped services for synchronous consumers',
    () async {
      var builds = 0;
      var factories = 0;
      var closed = 0;
      final app = Component([
        Module((r) {
          r.factory<Settings>((c) => Settings(c()));
          r.factoryAsync<Handler>((c) async {
            factories++;
            return Handler(c(), Repository(c()));
          });
          r.scopedAsync<Database>((c) async {
            builds++;
            c.resolve<Request>();
            return Database();
          }, dispose: (_) => closed++);
        }),
      ]);
      addTearDown(app.dispose);
      await app.withBound(Request(), (scope) async {
        final report = await scope.validate();
        expect(report.checked, 4);
        await scope.validate();
        expect(scope.resolve<Database>(), isA<Database>());
      });
      expect((builds, factories, closed), (1, 2, 1));
    },
  );

  test('reports failed async registrations and skips together', () async {
    final app = Component([
      Module((r) {
        r.factoryAsync<A>((c) async => throw StateError('failed factory'));
        r.scopedAsync<B>((c) async => throw StateError('failed scope'));
        r.factoryWith<Handler, Request>((c, req) => Handler(req, c()));
      }),
    ]);
    addTearDown(app.dispose);
    await expectLater(
      app.validate(),
      invalid(
        allOf(
          contains('failed factory'),
          contains('failed scope'),
          contains('Skipped Handler'),
          contains('Request'),
        ),
      ),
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

  test('validation cannot build a singleton after disposal', () async {
    var builds = 0;
    final app = Component([
      Module((r) {
        r.singleton<Database>((_) {
          builds++;
          return Database();
        }, dispose: (_) {});
      }),
    ]);

    final validation = app.validate();
    await app.dispose();

    await expectLater(validation, invalid(contains('disposed')));
    expect(builds, 0);
  });

  test(
    'a child closed during parent warm-up cannot build scoped objects',
    () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      var builds = 0;
      final app = Component([
        Module((r) {
          r.singletonAsync<Database>((_) async {
            started.complete();
            await gate.future;
            return Database();
          });
          r.scoped<Clock>((_) {
            builds++;
            return Clock();
          }, dispose: (_) {});
        }),
      ]);
      addTearDown(app.dispose);
      final child = app.bind<Request>(Request());

      final validation = child.validate();
      await started.future;
      await child.dispose();
      gate.complete();

      await expectLater(validation, invalid(contains('disposed')));
      expect(builds, 0);
    },
  );

  test('validation cannot recreate a singleton in a closed parent', () async {
    final started = Completer<void>();
    final gate = Completer<void>();
    var builds = 0;
    final app = Component([
      Module((r) {
        r.singleton<Clock>((_) {
          builds++;
          return Clock();
        }, dispose: (_) {});
      }),
    ]);
    final child = Component([
      Module((r) {
        r.singletonAsync<Database>((_) async {
          started.complete();
          await gate.future;
          return Database();
        });
      }),
    ], parent: app);
    addTearDown(child.dispose);

    final validation = child.validate();
    await started.future;
    await app.dispose();
    gate.complete();

    await expectLater(validation, invalid(contains('disposed')));
    expect(builds, 0);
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
