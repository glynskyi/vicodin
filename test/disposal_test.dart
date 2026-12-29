import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Database {}

class Cache {
  Cache(this.database);
  final Database database;
}

class Session {
  Session(this.cache);
  final Cache cache;
}

class Request {}

void main() {
  test(
    'a deadline drains late scoped builds and closes each result once',
    () async {
      final gate = Completer<Database>();
      var closed = 0;
      final parent = Component([
        Module((r) {
          r.scopedAsync<Database>(
            (_) => gate.future,
            named: 'db',
            dispose: (_) => closed++,
          );
        }),
      ]);
      addTearDown(parent.dispose);
      final child = Component([], parent: parent);
      expect(child.disposalProgress.phase, DisposalPhase.open);
      final build = child.resolveAsync<Database>(named: 'db');
      final timed = child.dispose(timeout: Duration.zero);
      final done = child.dispose();
      expect(child.dispose(), same(done));
      late DisposalProgress snapshot;
      try {
        await timed;
        fail('The build is still pending');
      } on DisposalTimeoutException catch (error) {
        expect(error, isA<TimeoutException>());
        expect(error.duration, Duration.zero);
        snapshot = error.progress;
        expect(snapshot.phase, DisposalPhase.waitingForBuilds);
        expect(snapshot.current, isNull);
        expect(snapshot.remaining, isEmpty);
        expect(snapshot.pendingBuilds.single, (type: Database, named: 'db'));
        expect(() => snapshot.pendingBuilds.clear(), throwsUnsupportedError);
        expect(error.message, contains('Database (named: db)'));
        expect(() => child.resolve<Database>(named: 'db'), throwsStateError);
        expect(parent.disposalProgress.pendingBuilds, isEmpty);
        expect(closed, 0);
      } finally {
        gate.complete(Database());
      }
      await build;
      await done;
      await child.dispose(timeout: Duration.zero);
      expect(closed, 1);
      expect(child.disposalProgress.phase, DisposalPhase.disposed);
      expect(child.disposalProgress.pendingBuilds, isEmpty);
      expect(snapshot.pendingBuilds, hasLength(1));
    },
  );

  test('a bounded wait preserves disposal order and late errors', () async {
    final log = <String>[];
    final gate = Completer<void>();
    final failure = StateError('late close');
    final app = Component([
      Module((r) {
        r.singleton<Database>((_) => Database(), dispose: (_) => log.add('db'));
        r.singleton<Cache>(
          (c) => Cache(c()),
          named: 'shared',
          dispose: (_) async {
            log.add('cache');
            await gate.future;
            throw failure;
          },
        );
      }),
    ]);
    app.resolve<Cache>(named: 'shared');
    late DisposalProgress snapshot;
    try {
      await app.dispose(timeout: Duration.zero);
      fail('Cache is still closing');
    } on DisposalTimeoutException catch (error) {
      snapshot = error.progress;
      expect(snapshot.phase, DisposalPhase.disposing);
      expect(snapshot.current, (type: Cache, named: 'shared'));
      expect(snapshot.remaining.map((r) => r.type), [Cache, Database]);
      expect(() => snapshot.remaining.removeLast(), throwsUnsupportedError);
      expect(app.disposalProgress.current, snapshot.current);
      expect(app.describe, throwsStateError);
      expect(log, ['cache']);
    } finally {
      gate.complete();
    }
    await expectLater(
      app.dispose(),
      throwsA(
        isA<DisposalError>().having(
          (error) => error.errors.single.error,
          'late failure',
          same(failure),
        ),
      ),
    );
    expect(app.disposalProgress.phase, DisposalPhase.disposed);
    expect(app.disposalProgress.remaining, isEmpty);
    expect(snapshot.remaining, hasLength(2));
    expect(log, ['cache', 'db']);
  });

  test('disposers run in reverse order of creation', () async {
    final log = <String>[];
    final app = Component([
      Module((r) {
        r.singleton<Session>((c) => Session(c()), dispose: (_) => log.add('s'));
        r.singleton<Cache>((c) => Cache(c()), dispose: (_) => log.add('c'));
        r.singleton<Database>((c) => Database(), dispose: (_) => log.add('d'));
      }),
    ]);

    app.resolve<Session>();
    await app.dispose();

    expect(log, ['s', 'c', 'd']);
  });

  test('only what was built is disposed, and only if it is owned', () async {
    final log = <String>[];
    final app = Component([
      Module((r) {
        r.value<Request>(Request());
        r.factory<Database>((c) => Database());
        r.singleton<Cache>((c) => Cache(c()), dispose: (_) => log.add('cache'));
        r.singleton<Session>(
          (c) => Session(c()),
          dispose: (_) => log.add('session'),
        );
      }),
    ]);

    app.resolve<Request>();
    app.resolve<Database>();
    app.resolve<Cache>();
    await app.dispose();

    expect(log, ['cache']);
  });

  test('the disposer receives the instance and is awaited', () async {
    final database = Database();
    Database? disposed;
    final app = Component([
      Module((r) {
        r.singleton<Database>(
          (c) => database,
          dispose: (instance) async {
            await Future<void>.delayed(Duration.zero);
            disposed = instance;
          },
        );
      }),
    ]);

    app.resolve<Database>();
    await app.dispose();

    expect(disposed, same(database));
  });

  test('a scoped instance is disposed with the component that asked', () async {
    final log = <String>[];
    final app = Component([
      Module((r) {
        r.singleton<Database>((c) => Database(), dispose: (_) => log.add('d'));
        r.scoped<Cache>((c) => Cache(c()), dispose: (_) => log.add('c'));
      }),
    ]);
    final request = app.bind<Request>(Request());

    request.resolve<Cache>();
    await request.dispose();
    expect(log, ['c']);
    expect(app.resolve<Database>(), isA<Database>());

    await app.dispose();
    expect(log, ['c', 'd']);
  });

  test('disposing a parent does not dispose its children', () async {
    final log = <String>[];
    final app = Component([
      Module((r) => r.scoped<Database>((c) => Database(), dispose: log.add_)),
    ]);
    final child = Component([], parent: app);

    child.resolve<Database>();
    await app.dispose();
    expect(log, isEmpty);

    await child.dispose();
    expect(log, ['Database']);
  });

  test('an async singleton is disposed, even when still being built', () async {
    final log = <String>[];
    final gate = Completer<void>();
    final app = Component([
      Module((r) {
        r.singletonAsync<Database>((c) async {
          await gate.future;
          return Database();
        }, dispose: log.add_);
        r.singletonAsync<Cache>((c) async {
          await gate.future;
          throw const FormatException('never built');
        }, dispose: log.add_);
      }),
    ]);

    final database = app.resolveAsync<Database>();
    final cache = app.resolveAsync<Cache>();
    final disposal = app.dispose();
    gate.complete();

    await expectLater(cache, throwsFormatException);
    expect(await database, isA<Database>());
    await disposal;
    expect(log, ['Database']);
  });

  test('every disposer runs even if some fail', () async {
    final log = <String>[];
    final app = Component([
      Module((r) {
        r.singleton<Database>((c) => Database(), dispose: log.add_);
        r.singleton<Cache>(
          (c) => Cache(c()),
          dispose: (_) => throw const FormatException('cache'),
        );
        r.singleton<Session>(
          (c) => Session(c()),
          dispose: (_) async => throw StateError('session'),
        );
      }),
    ]);

    app.resolve<Session>();

    await expectLater(
      app.dispose(),
      throwsA(
        isA<DisposalError>()
            .having((e) => e.errors.map((failure) => failure.error), 'errors', [
              isA<StateError>(),
              isA<FormatException>(),
            ])
            .having((e) => e.errors.first.stackTrace, 'stackTrace', isNotNull)
            .having(
              (e) => '$e',
              'toString()',
              'DisposalError: 2 dispose callback(s) failed.\n'
                  '  - Bad state: session\n'
                  '  - FormatException: cache',
            ),
      ),
    );
    expect(log, ['Database']);
  });

  test('dispose is idempotent', () async {
    var disposals = 0;
    final app = Component([
      Module((r) {
        r.singleton<Database>((c) => Database(), dispose: (_) => disposals++);
      }),
    ]);

    app.resolve<Database>();
    final first = app.dispose();
    expect(app.dispose(), same(first));
    await first;
    await app.dispose();

    expect(disposals, 1);
  });

  test('a disposed component cannot be used', () async {
    final app = Component([Module((r) => r.value<Database>(Database()))]);
    await app.dispose();

    final disposed = throwsA(
      isA<ResolutionError>().having(
        (e) => e.message,
        'message',
        contains('the component has been disposed'),
      ),
    );
    expect(() => app.resolve<Database>(), disposed);
    expect(() => app.tryResolve<Database>(), disposed);
    expect(() => app.has<Database>(), disposed);
    expect(() => app.resolveWith<Database, Request>(Request()), disposed);
    expect(app.resolveAsync<Database>(), disposed);
    expect(() => app.resolveAll<Database>(), throwsStateError);
    expect(app.validate(), throwsStateError);
  });

  test('a child cannot reach into a disposed parent', () async {
    final app = Component([
      Module((r) => r.factory<Database>((c) => Database())),
    ]);
    final request = app.bind<Request>(Request());
    await app.dispose();

    expect(request.resolve<Request>(), isA<Request>());
    expect(() => request.resolve<Database>(), throwsStateError);
    expect(() => request.resolveAll<Request>(), throwsStateError);
  });
}

extension on List<String> {
  /// Logs the type of a disposed instance.
  void add_(Object instance) => add('${instance.runtimeType}');
}
