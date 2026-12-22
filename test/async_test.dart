import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Database {
  bool closed = false;
}

class Settings {
  Settings(this.database);
  final Database database;
}

class Repository {
  Repository(this.settings);
  final Settings settings;
}

class A {}

class B {}

class C {}

const _limit = Duration(seconds: 5);

Future<void> pause() => Future<void>.delayed(Duration.zero);

Matcher resolutionError(Object? message) =>
    isA<ResolutionError>().having((e) => e.message, 'message', message);

void main() {
  test('an async singleton is available synchronously after ready', () async {
    var builds = 0;
    final app = Component([
      Module((r) {
        r.singletonAsync<Database>((c) async {
          builds++;
          await pause();
          return Database();
        });
        r.singletonAsync<Settings>(
          (c) async => Settings(await c.resolveAsync()),
        );
        r.singleton<Repository>((c) => Repository(c()));
      }),
    ]);

    expect(
      () => app.resolve<Database>(),
      throwsA(
        resolutionError(
          'Database is an async singleton that is not ready yet.\n'
          '  hint: Await ready() on the component first, or use '
          'resolveAsync().',
        ),
      ),
    );
    expect(
      () => app.resolve<Repository>(),
      throwsA(resolutionError(contains('path: Repository -> Settings'))),
    );

    await app.ready();

    final repository = app.resolve<Repository>();
    expect(repository.settings.database, same(app.resolve<Database>()));
    expect(await app.resolveAsync<Database>(), same(app.resolve<Database>()));
    expect(app.tryResolve<Settings>(), same(repository.settings));
    await app.ready();
    expect(builds, 1);
  });

  test('concurrent requests share one build', () async {
    var builds = 0;
    final app = Component([
      Module((r) {
        r.singletonAsync<Database>((c) async {
          builds++;
          await pause();
          return Database();
        });
      }),
    ]);

    final results = await Future.wait([
      app.resolveAsync<Database>(),
      app.resolveAsync<Database>(),
      app.ready().then((_) => app.resolve<Database>()),
    ]);

    expect(results[0], same(results[1]));
    expect(results[0], same(results[2]));
    expect(builds, 1);
  });

  test('ready also builds the async singletons of the parents', () async {
    final app = Component([
      Module((r) => r.singletonAsync<Database>((c) async => Database())),
    ]);
    final child = Component([
      Module((r) {
        r.singletonAsync<Settings>(
          (c) async => Settings(await c.resolveAsync()),
        );
      }),
    ], parent: app);

    await child.bind<A>(A()).ready();

    expect(child.resolve<Settings>().database, same(app.resolve<Database>()));
  });

  test('an async singleton resolves from the component that owns it', () async {
    final app = Component([
      Module((r) {
        r.value<String>('app');
        r.singletonAsync<List<String>>((c) async => [c<String>()]);
      }),
    ]);
    final child = app.bind<String>('child');

    expect(await child.resolveAsync<List<String>>(), ['app']);
    expect(app.resolve<List<String>>(), same(child.resolve<List<String>>()));
  });

  test('resolveAsync works for every kind of registration', () async {
    final app = Component([
      Module((r) {
        r.value<String>('value');
        r.factory<A>((c) => A());
        r.singleton<B>((c) => B());
      }),
    ]);

    expect(await app.resolveAsync<String>(), 'value');
    expect(await app.resolveAsync<A>(), isA<A>());
    expect(await app.resolveAsync<B>(), same(app.resolve<B>()));
  });

  test('resolveAsync reports errors through the future', () async {
    final app = Component([
      Module((r) => r.factory<A>((c) => throw const FormatException('bad'))),
    ]);

    // Neither call throws; the error arrives through the future.
    final missing = app.resolveAsync<Database>();
    await expectLater(
      missing,
      throwsA(resolutionError('No registration for Database.')),
    );
    final failing = app.resolveAsync<A>();
    await expectLater(failing, throwsFormatException);
  });

  test('a failed build is evicted and retried', () async {
    var attempts = 0;
    final app = Component([
      Module((r) {
        r.singletonAsync<Database>((c) async {
          if (++attempts == 1) throw const FormatException('offline');
          return Database();
        });
        r.singletonAsync<Settings>(
          (c) => throw const FormatException('thrown before the first await'),
        );
      }),
    ]);

    await expectLater(app.resolveAsync<Database>(), throwsFormatException);
    await expectLater(app.resolveAsync<Settings>(), throwsFormatException);
    await expectLater(app.ready(), throwsFormatException);
    expect(await app.resolveAsync<Database>(), isA<Database>());
    expect(attempts, 2);
  });

  group('a circular dependency', () {
    test('between async singletons is an error, not a deadlock', () async {
      final app = Component([
        Module((r) {
          r.singletonAsync<A>((c) async {
            await c.resolveAsync<B>();
            return A();
          });
          r.singletonAsync<B>((c) async {
            await c.resolveAsync<A>();
            return B();
          });
        }),
      ]);

      await expectLater(
        app.resolveAsync<A>().timeout(_limit),
        throwsA(
          resolutionError(
            startsWith('Circular dependency on A.\n  path: A -> B -> A'),
          ),
        ),
      );
      await expectLater(
        app.ready().timeout(_limit),
        throwsA(resolutionError(startsWith('Circular dependency'))),
      );
    });

    test('is detected when both sides were started separately', () async {
      final app = Component([
        Module((r) {
          r.singletonAsync<A>((c) async {
            await pause();
            await c.resolveAsync<B>();
            return A();
          });
          r.singletonAsync<B>((c) async {
            await pause();
            await c.resolveAsync<C>();
            return B();
          });
          r.singletonAsync<C>((c) async {
            await pause();
            await c.resolveAsync<A>();
            return C();
          });
        }),
      ]);

      await expectLater(
        app.ready().timeout(_limit),
        throwsA(resolutionError(startsWith('Circular dependency'))),
      );
    });

    test('through a synchronous registration is detected', () async {
      final app = Component([
        Module((r) {
          r.singletonAsync<A>((c) async {
            await pause();
            await c.resolve<Future<A>>();
            return A();
          });
          r.factory<Future<A>>((c) => c.resolveAsync<A>());
        }),
      ]);

      await expectLater(
        app.resolveAsync<A>().timeout(_limit),
        throwsA(resolutionError(contains('path: A -> Future<A> -> A'))),
      );
    });

    test('through ready called inside a builder is detected', () async {
      final app = Component([
        Module((r) {
          r.singletonAsync<A>((c) async {
            await c.bind<B>(B()).ready();
            return A();
          });
        }),
      ]);

      await expectLater(
        app.ready().timeout(_limit),
        throwsA(resolutionError(startsWith('Circular dependency on A.'))),
      );
    });

    test('is searched for in linear time', () async {
      const layers = 40;
      final app = Component([
        Module((r) {
          for (var layer = 0; layer < layers; layer++) {
            for (final side in [#left, #right]) {
              r.singletonAsync<C>((c) async {
                await pause();
                if (layer + 1 < layers) {
                  await (
                    c.resolveAsync<C>(named: (layer + 1, #left)),
                    c.resolveAsync<C>(named: (layer + 1, #right)),
                  ).wait;
                }
                return C();
              }, named: (layer, side));
            }
          }
        }),
      ]);

      await app.ready().timeout(_limit);
      expect(app.resolveAll<C>(), hasLength(layers * 2));
    });

    test('does not flag a diamond', () async {
      final app = Component([
        Module((r) {
          r.singletonAsync<Database>((c) async {
            await pause();
            return Database();
          });
          r.singletonAsync<A>((c) async {
            await c.resolveAsync<Database>();
            return A();
          });
          r.singletonAsync<B>((c) async {
            await pause();
            await c.resolveAsync<Database>();
            await c.resolveAsync<A>();
            return B();
          });
          r.singletonAsync<C>((c) async {
            await (c.resolveAsync<A>(), c.resolveAsync<B>()).wait;
            return C();
          });
        }),
      ]);

      await app.ready().timeout(_limit);
      expect(app.resolve<C>(), isA<C>());
    });

    test('a resolver kept by an async builder starts a new path', () async {
      late Resolver kept;
      final app = Component([
        Module((r) {
          r.singletonAsync<A>((c) async {
            kept = c;
            return A();
          });
        }),
      ]);

      final a = await app.resolveAsync<A>();
      expect(await kept.resolveAsync<A>(), same(a));
      expect(kept.resolve<A>(), same(a));
    });
  });

  test('ready fails on a disposed component', () async {
    final app = Component([]);
    await app.dispose();

    await expectLater(
      app.ready(),
      throwsA(resolutionError('The component has been disposed.')),
    );
  });
}
