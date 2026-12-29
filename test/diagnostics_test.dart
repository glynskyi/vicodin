import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Database {}

class Settings {}

class Repository {}

class Request {}

void main() {
  test(
    'a deadline preserves failures, their owners and original traces',
    () async {
      final gate = Completer<Settings>();
      final upstream = StateError('private database details');
      final local = StateError('private request details');
      final app = Component([
        Module((r) {
          r.singletonAsync<Database>((_) async => throw upstream, named: 'db');
        }),
      ]);
      addTearDown(app.dispose);
      final child = Component([
        Module((r) {
          r.singletonAsync<Database>((_) async => throw local, named: 'db');
          r.singletonAsync<Settings>((_) => gate.future);
        }),
      ], parent: app);
      addTearDown(child.dispose);
      late ReadyTimeoutException snapshot;
      try {
        await child.ready(timeout: Duration.zero);
        fail('Settings is still starting');
      } on ReadyTimeoutException catch (error) {
        snapshot = error;
      } finally {
        gate.completeError(StateError('too late'));
      }
      await child.dispose();
      expect(snapshot.pending.single.type, Settings);
      expect(snapshot.failures.map((f) => f.error), [upstream, local]);
      expect(snapshot.failures.map((f) => f.depth), [1, 0]);
      expect(snapshot.failures.first.type, Database);
      expect(snapshot.failures.first.named, 'db');
      expect(snapshot.failures.first.stackTrace.toString(), isNotEmpty);
      expect(snapshot.toString(), contains('Database (named: db)'));
      expect(snapshot.toString(), isNot(contains('private')));
      expect(() => snapshot.failures.clear(), throwsUnsupportedError);
    },
  );

  test('a retry joining pending work has its own failure snapshot', () async {
    final gate = Completer<Database>();
    final failure = StateError('first attempt');
    var calls = 0;
    final app = Component([
      Module((r) {
        r.singletonAsync<Settings>((c) async {
          if (++calls == 1) throw failure;
          return Settings();
        });
        r.singletonAsync<Database>((_) => gate.future);
      }),
    ]);
    addTearDown(app.dispose);
    try {
      await expectLater(
        app.ready(timeout: Duration.zero),
        throwsA(
          isA<ReadyTimeoutException>().having(
            (e) => e.failures.single.error,
            'first failure',
            same(failure),
          ),
        ),
      );
      await expectLater(
        app.ready(timeout: Duration.zero),
        throwsA(
          isA<ReadyTimeoutException>().having(
            (e) => e.failures,
            'current failures',
            isEmpty,
          ),
        ),
      );
    } finally {
      gate.complete(Database());
    }
    await app.ready();
    expect(calls, 2);
  });

  test(
    'without a timeout the first startup error still wins after all settle',
    () async {
      final first = StateError('first');
      final second = Completer<Database>();
      final app = Component([
        Module((r) {
          r.singletonAsync<Settings>((_) async => throw first);
          r.singletonAsync<Database>((_) => second.future);
        }),
      ]);
      addTearDown(app.dispose);
      final done = expectLater(app.ready(), throwsA(same(first)));
      await Future<void>.delayed(Duration.zero);
      second.completeError(StateError('second'));
      await done;
    },
  );

  test(
    'describe is side-effect free, immutable and follows shadowing',
    () async {
      var builds = 0;
      final app = Component([
        Module((r) {
          r.singleton<Database>((_) {
            builds++;
            return Database();
          });
          r.scoped<Settings>((_) {
            builds++;
            return Settings();
          });
          r.value<String>('private configuration');
          r.factoryWith<Repository, int>((c, id) => Repository());
          r.singletonAsync<int>((_) async => ++builds, named: 'one');
          r.factoryAsync<int>((_) async => ++builds, named: 'two');
          r.scopedAsync<int>((_) async => ++builds, named: 'three');
          r.factory<Request>((_) => Request());
        }),
      ]);
      addTearDown(app.dispose);
      final child = app.bind('other private configuration');
      final before = child.describe();
      final entries = before.registrations;
      expect(builds, 0);
      expect(entries.map((r) => r.kind), [
        RegistrationKind.value,
        RegistrationKind.singleton,
        RegistrationKind.scoped,
        RegistrationKind.factoryWith,
        RegistrationKind.singletonAsync,
        RegistrationKind.factoryAsync,
        RegistrationKind.scopedAsync,
        RegistrationKind.factory,
      ]);
      expect(entries.first.depth, 0);
      expect(entries[1].depth, 1);
      expect(entries[1].cacheDepth, 1);
      expect(entries[2].depth, 1);
      expect(entries[2].cacheDepth, 0);
      expect(entries[3].cacheDepth, isNull);
      expect(entries[3].state, RegistrationState.transient);
      expect(before.toString(), isNot(contains('private configuration')));
      expect(before.toString(), contains('named: three'));
      expect(() => entries.clear(), throwsUnsupportedError);

      child.resolve<Database>();
      child.resolve<Settings>();
      expect(builds, 2);
      expect(entries[1].state, RegistrationState.lazy);
      expect(entries[2].state, RegistrationState.lazy);
      expect(child.describe().registrations[2].state, RegistrationState.ready);
      expect(app.describe().registrations.first.state, RegistrationState.ready);
      expect(app.describe().registrations[1].state, RegistrationState.lazy);
      await child.dispose();
      expect(child.describe, throwsStateError);
    },
  );

  test(
    'a deadline reports only pending services and live async edges',
    () async {
      final gate = Completer<void>();
      final waiting = Completer<void>();
      var builds = 0;
      final app = Component([
        Module((r) {
          r.singletonAsync<Settings>((c) async {
            await c.resolveAsync<int>();
            final db = c.resolveAsync<Database>(named: 'main');
            waiting.complete();
            await db;
            return Settings();
          });
          r.singletonAsync<int>((_) async => 42);
          r.singletonAsync<Database>((_) async {
            builds++;
            await gate.future;
            return Database();
          }, named: 'main');
        }),
      ]);
      addTearDown(app.dispose);
      final normal = app.ready();
      await waiting.future;
      final snapshot = app.describe();
      final settings = snapshot.registrations.first;
      expect(settings.state, RegistrationState.pending);
      expect(settings.waitingFor, [(type: Database, named: 'main')]);
      expect(() => settings.waitingFor.clear(), throwsUnsupportedError);
      expect(
        snapshot.toString(),
        contains('waiting for Database (named: main)'),
      );
      late ReadyTimeoutException failure;
      try {
        await app.ready(timeout: Duration.zero);
        fail('A database is still starting');
      } on ReadyTimeoutException catch (error) {
        failure = error;
      } finally {
        gate.complete();
      }
      await normal;
      await app.ready(timeout: Duration.zero);
      expect(failure, isA<TimeoutException>());
      expect(failure.duration, Duration.zero);
      expect(failure.pending.map((r) => r.type), [Settings, Database]);
      expect(failure.pending.first.waitingFor, [
        (type: Database, named: 'main'),
      ]);
      expect(failure.message, contains('Database (named: main)'));
      expect(() => failure.pending.clear(), throwsUnsupportedError);
      expect(settings.state, RegistrationState.pending);
      expect(
        app.describe().registrations.every(
          (r) => r.state == RegistrationState.ready,
        ),
        isTrue,
      );
      expect(builds, 1);
    },
  );

  test('a blocked parent is reported even if the child shadows it', () async {
    final gate = Completer<Database>();
    var childBuilds = 0;
    final app = Component([
      Module((r) => r.singletonAsync<Database>((_) => gate.future)),
    ]);
    addTearDown(app.dispose);
    final child = Component([
      Module((r) {
        r.singletonAsync<Database>((_) async {
          childBuilds++;
          return Database();
        });
      }),
    ], parent: app);
    addTearDown(child.dispose);
    try {
      await expectLater(
        child.ready(timeout: Duration.zero),
        throwsA(
          isA<ReadyTimeoutException>()
              .having((e) => e.pending.single.type, 'type', Database)
              .having((e) => e.pending.single.depth, 'parent depth', 1),
        ),
      );
      expect(childBuilds, 0);
    } finally {
      gate.complete(Database());
    }
    await child.ready();
    expect(childBuilds, 1);
  });

  test(
    'a timeout neither retries nor hides the next startup failure',
    () async {
      final gate = Completer<Database>();
      final failure = StateError('offline');
      var attempts = 0;
      final app = Component([
        Module((r) {
          r.singletonAsync<Database>((_) {
            if (++attempts == 1) return gate.future;
            return Future.error(failure);
          });
        }),
      ]);
      addTearDown(app.dispose);
      await expectLater(
        app.ready(timeout: Duration.zero),
        throwsA(isA<ReadyTimeoutException>()),
      );
      final joined = app.ready();
      gate.completeError(failure);
      await expectLater(joined, throwsA(same(failure)));
      expect(attempts, 1);
      await expectLater(
        app.ready(timeout: const Duration(seconds: 5)),
        throwsA(same(failure)),
      );
      expect(attempts, 2);
    },
  );
}
