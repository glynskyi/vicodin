import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Request {
  Request(this.id);
  final int id;
}

class Connection {
  Connection(this.request);
  final Request request;
}

class Handler {
  Handler(this.connection);
  final Connection connection;
}

void main() {
  test(
    'async lifetimes use the asking scope and stay lazy at startup',
    () async {
      var connections = 0;
      var handlers = 0;
      final disposed = <int>[];
      final app = Component([
        Module((r) {
          r.scopedAsync<Connection>(
            (c) async {
              connections++;
              await Future<void>.delayed(Duration.zero);
              return Connection(c());
            },
            named: #db,
            dispose: (db) => disposed.add(db.request.id),
          );
          r.factoryAsync<Handler>((c) async {
            handlers++;
            return Handler(await c.resolveAsync<Connection>(named: #db));
          });
        }),
      ]);
      addTearDown(app.dispose);
      final a = app.bind(Request(1));
      final b = app.bind(Request(2));
      await a.ready();
      expect((connections, handlers), (0, 0));
      expect(a.has<Connection>(named: #db), isTrue);
      expect(
        () => a.tryResolve<Connection>(named: #db),
        throwsA(
          isA<ResolutionError>().having(
            (e) => e.message,
            'message',
            contains('resolveAsync'),
          ),
        ),
      );
      final (first, second, other) = await (
        a.resolveAsync<Handler>(),
        a.resolveAsync<Handler>(),
        b.resolveAsync<Handler>(),
      ).wait;
      expect((connections, handlers), (2, 3));
      expect(first, isNot(same(second)));
      expect(second.connection, same(first.connection));
      expect(other.connection, isNot(same(first.connection)));
      expect(a.resolve<Connection>(named: #db), same(first.connection));
      expect(b.resolveAll<Connection>(), [other.connection]);
      expect(
        () => a.resolve<Handler>(),
        throwsA(
          isA<ResolutionError>().having(
            (e) => e.message,
            'message',
            contains('async factory'),
          ),
        ),
      );
      expect(() => a.resolveAll<Handler>(), throwsA(isA<ResolutionError>()));
      await b.dispose();
      expect(disposed, [2]);
      await a.dispose();
      expect(disposed, [2, 1]);
    },
  );

  test('scoped failures are shared and can be retried', () async {
    var calls = 0;
    final failure = StateError('failed');
    final app = Component([
      Module((r) {
        r.scopedAsync<Request>((c) async {
          if (++calls == 1) throw failure;
          return Request(42);
        });
      }),
    ]);
    addTearDown(app.dispose);
    final first = app.resolveAsync<Request>();
    final second = app.resolveAsync<Request>();
    await Future.wait([
      expectLater(first, throwsA(same(failure))),
      expectLater(second, throwsA(same(failure))),
    ]);
    expect(calls, 1);
    expect((await app.resolveAsync<Request>()).id, 42);
    expect(calls, 2);
  });

  test('a throwing factory does not poison the next invocation', () async {
    var calls = 0;
    final app = Component([
      Module((r) {
        r.factoryAsync<Request>((c) {
          if (++calls == 1) throw const FormatException('bad input');
          return Future.value(Request(calls));
        }, named: 'request');
      }),
    ]);
    addTearDown(app.dispose);
    await expectLater(
      app.resolveAsync<Request>(named: 'request'),
      throwsFormatException,
    );
    expect((await app.resolveAsync<Request>(named: 'request')).id, 2);
  });

  test(
    'dispose waits for an in-flight scoped build and closes it once',
    () async {
      final gate = Completer<void>();
      final closed = <Request>[];
      final app = Component([
        Module((r) {
          r.scopedAsync<Request>((c) async {
            await gate.future;
            return Request(1);
          }, dispose: closed.add);
        }),
      ]);
      addTearDown(app.dispose);
      final child = Component([], parent: app);
      final building = child.resolveAsync<Request>();
      final disposal = child.dispose();
      await expectLater(child.resolveAsync<Request>(), throwsStateError);
      gate.complete();
      final value = await building;
      await disposal;
      await child.dispose();
      expect(closed, [value]);
    },
  );

  test('scoped async sees its owner even inside resolveWith', () async {
    final app = Component([
      Module((r) {
        r.value<Request>(Request(1));
        r.scopedAsync<Connection>((c) async => Connection(c()));
        r.factoryWith<Future<Connection>, Request>(
          (c, arg) => c.resolveAsync<Connection>(),
        );
      }),
    ]);
    addTearDown(app.dispose);
    final connection = await app.resolveWith<Future<Connection>, Request>(
      Request(2),
    );
    expect(connection.request.id, 1);
    expect(app.resolve<Connection>(), same(connection));
  });

  test(
    'mixed async scopes and factories report a cycle instead of hanging',
    () async {
      final app = Component([
        Module((r) {
          r.scopedAsync<Connection>((c) async {
            await Future<void>.delayed(Duration.zero);
            return (await c.resolveAsync<Handler>()).connection;
          });
          r.factoryAsync<Handler>((c) async => Handler(await c.resolveAsync()));
        }),
      ]);
      addTearDown(app.dispose);
      await expectLater(
        app.resolveAsync<Connection>().timeout(const Duration(seconds: 5)),
        throwsA(
          isA<ResolutionError>().having(
            (e) => e.path.map((step) => step.type),
            'path',
            [Connection, Handler, Connection],
          ),
        ),
      );
    },
  );

  test('recursive factories detect cycles after an await', () async {
    final app = Component([
      Module((r) {
        r.factoryAsync<Request>((c) async {
          await Future<void>.value();
          return c.resolveAsync<Request>();
        });
      }),
    ]);
    addTearDown(app.dispose);
    await expectLater(
      app.resolveAsync<Request>().timeout(const Duration(seconds: 5)),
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
