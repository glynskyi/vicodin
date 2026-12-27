import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Request {
  Request(this.path);
  final String path;
}

class Pool {}

class Session {
  Session(this.pool, this.request);
  final Pool pool;
  final Request request;
  bool closed = false;
}

void main() {
  test(
    'withBound isolates overlapping requests and awaits each cleanup',
    () async {
      final closed = <String>[];
      final app = Component([
        Module((r) {
          r.singleton<Pool>((_) => Pool());
          r.scoped<Session>(
            (c) => Session(c(), c()),
            dispose: (session) async {
              await Future<void>.delayed(Duration.zero);
              session.closed = true;
              closed.add(session.request.path);
            },
          );
        }),
      ]);
      addTearDown(app.dispose);

      final gate = Completer<void>();
      final started = Completer<void>();
      final other = app.withBound(Request('/b'), (scope) async {
        final session = scope.resolve<Session>();
        started.complete();
        await gate.future;
        expect(session.closed, isFalse);
        expect(scope.resolve<Session>(), same(session));
        return session.request.path;
      });
      await started.future;
      late Component child;
      final path = await app.withBound(Request('/a'), (scope) {
        child = scope;
        final session = scope.resolve<Session>();
        expect(session.pool, same(app.resolve<Pool>()));
        return session.request.path;
      });
      expect(path, '/a');
      expect(closed, ['/a']);
      expect(() => child.resolve<Session>(), throwsStateError);
      expect(app.has<Request>(), isFalse);
      gate.complete();
      expect(await other, '/b');
      expect(closed, ['/a', '/b']);
    },
  );

  test(
    'withScope composes local modules, overrides and nested bindings',
    () async {
      final app = Component([Module((r) => r.value<String>('app'))]);
      addTearDown(app.dispose);
      final events = <String>[];
      final local = Module((r) {
        r.value<String>('local');
        r.singleton<Pool>((_) => Pool(), dispose: (_) => events.add('pool'));
        r.scoped<Session>(
          (c) => Session(c(), c(named: #active)),
          dispose: (_) => events.add('session'),
        );
      });
      final result = await app.withScope(
        (scope) async {
          expect(scope.resolve<String>(), 'fake');
          final session = await scope.withBound(Request('/me'), (child) {
            expect(child.has<Request>(), isFalse);
            return child.resolve<Session>().request.path;
          }, named: #active);
          expect(events, ['session']);
          return session;
        },
        modules: [local],
        overrides: [Module((r) => r.value<String>('fake'))],
      );
      expect(result, '/me');
      expect(events, ['session', 'pool']);
      expect(app.resolve<String>(), 'app');
      expect(app.has<Pool>(), isFalse);
    },
  );

  test('empty scopes, nullable results and void callbacks work', () async {
    final app = Component([]);
    addTearDown(app.dispose);
    final int? result = await app.withScope<int?>((_) => null);
    expect(result, isNull);
    var calls = 0;
    await app.withScope<void>((_) {
      calls++;
    });
    await app.withBound<Request, void>(Request('/'), (scope) async {
      await scope.dispose();
      calls++;
    });
    expect(calls, 2);
  });

  test('sync throws and failed futures preserve the original error', () async {
    var disposed = 0;
    final app = Component([
      Module((r) => r.scoped<Pool>((_) => Pool(), dispose: (_) => disposed++)),
    ]);
    addTearDown(app.dispose);
    final failure = StateError('body failed');
    await expectLater(
      app.withScope<void>((scope) {
        scope.resolve<Pool>();
        throw failure;
      }),
      throwsA(same(failure)),
    );
    await expectLater(
      app.withBound<Request, void>(Request('/'), (scope) async {
        scope.resolve<Pool>();
        await Future<void>.delayed(Duration.zero);
        throw failure;
      }),
      throwsA(same(failure)),
    );
    expect(disposed, 2);
  });

  test(
    'cleanup failures keep both errors when the callback also fails',
    () async {
      final cleanup = StateError('cleanup failed');
      final body = StateError('operation failed');
      final app = Component([
        Module(
          (r) => r.scoped<Pool>((_) => Pool(), dispose: (_) => throw cleanup),
        ),
      ]);
      addTearDown(app.dispose);
      await expectLater(
        app.withScope((scope) => scope.resolve<Pool>()),
        throwsA(
          isA<DisposalError>().having(
            (e) => e.errors.single.error,
            'cleanup',
            same(cleanup),
          ),
        ),
      );
      await expectLater(
        app.withBound<int, void>(1, (scope) {
          scope.resolve<Pool>();
          throw body;
        }),
        throwsA(
          isA<ScopeError>()
              .having((e) => e.bodyError, 'body', same(body))
              .having((e) => e.bodyStackTrace.toString(), 'trace', isNotEmpty)
              .having(
                (e) => e.disposalError.errors.single.error,
                'cleanup',
                same(cleanup),
              ),
        ),
      );
    },
  );

  test(
    'an explicitly awaited disposal failure is only reported once',
    () async {
      var calls = 0;
      final app = Component([
        Module((r) {
          r.scoped<Pool>(
            (c) => Pool(),
            dispose: (_) {
              calls++;
              throw StateError('failed');
            },
          );
        }),
      ]);
      addTearDown(app.dispose);
      await expectLater(
        app.withScope((scope) async {
          scope.resolve<Pool>();
          await scope.dispose();
        }),
        throwsA(isA<DisposalError>()),
      );
      expect(calls, 1);
    },
  );

  test('new scopes are rejected once disposal has started', () async {
    final app = Component([]);
    final disposal = app.dispose();
    var called = false;
    await expectLater(app.withScope((_) => called = true), throwsStateError);
    await expectLater(app.withBound(1, (_) => called = true), throwsStateError);
    expect(called, isFalse);
    await disposal;
  });

  test('withBound from a builder preserves cycle detection', () async {
    final app = Component([
      Module((r) {
        r.singletonAsync<Pool>(
          (c) =>
              c.withBound(Request('/'), (scope) => scope.resolveAsync<Pool>()),
        );
      }),
    ]);
    addTearDown(app.dispose);
    await expectLater(
      app.ready().timeout(const Duration(seconds: 5)),
      throwsA(
        isA<ResolutionError>().having(
          (e) => e.message,
          'message',
          contains('Circular dependency'),
        ),
      ),
    );
  });
}
