import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Transaction {
  Transaction(this.id);
  final int id;
  bool closed = false;
}

class Receipt {
  Receipt(this.tx, this.id);
  final Transaction tx;
  final int id;
}

class Envelope {
  Envelope(this.receipt);
  final Receipt receipt;
}

void main() {
  test('concurrent arguments survive awaits without creating scopes', () async {
    var transactions = 0;
    var receipts = 0;
    final app = Component([
      Module((r) {
        r.value<int>(0);
        r.scopedAsync<Transaction>((c) async {
          transactions++;
          return Transaction(c());
        }, dispose: (tx) => tx.closed = true);
        r.factoryWithAsync<Receipt, int>((c, id) async {
          receipts++;
          final tx = await c.resolveAsync<Transaction>();
          expect(c<int>(), id);
          return Receipt(tx, id);
        }, named: #sales);
        r.factoryAsync<Envelope>((c) async {
          await Future<void>.value();
          return Envelope(await c.resolveAsync<Receipt>(named: #sales));
        });
      }),
    ]);
    addTearDown(app.dispose);
    await app.ready();
    expect((transactions, receipts), (0, 0));
    late Transaction tx;
    await app.withScope((request) async {
      final (a, b) = await (
        request.resolveWithAsync<Receipt, int>(1, named: #sales),
        request.resolveWithAsync<Envelope, int>(2),
      ).wait;
      tx = a.tx;
      expect(b.receipt.tx, same(tx));
      expect(tx, same(request.resolve<Transaction>()));
      expect(tx.id, 0);
      expect(tx.closed, isFalse);
      expect((a.id, b.receipt.id), (1, 2));
      expect(request.resolve<int>(), 0);
      expect(
        await request.resolveWithAsync<Receipt, int>(1, named: #sales),
        isNot(same(a)),
      );
      expect((transactions, receipts), (1, 3));
    });
    expect(tx.closed, isTrue);
    expect(app.tryResolve<int>(), 0);
  });

  test(
    'uses the declared argument type and never falls back on a mismatch',
    () async {
      var calls = 0;
      final app = Component([
        Module((r) {
          r.value<String>('ambient');
          r.factoryWithAsync<int, String>((_, arg) async {
            calls++;
            return arg.length;
          });
          r.factoryWith<int, String>((_, arg) => arg.length, named: #sync);
        }),
      ]);
      addTearDown(app.dispose);
      for (final name in [null, #sync]) {
        await expectLater(
          app.resolveWithAsync<int, int>(12, named: name),
          throwsA(
            isA<ResolutionError>().having(
              (e) => e.message,
              'expected argument',
              contains('String, got int'),
            ),
          ),
        );
        await expectLater(
          app.resolveWithAsync<int, double>(1.5, named: name),
          throwsA(isA<ResolutionError>()),
        );
      }
      expect(calls, 0);
      expect(await app.resolveWithAsync<int, String>('abc'), 3);
      expect(await app.resolveWithAsync<int, String>('abc', named: #sync), 3);
      expect(app.resolveWith<int, double>(1.5, named: #sync), 7);
    },
  );

  test('same-type and nested arguments do not hide the target', () async {
    final app = Component([
      Module((r) {
        r.factoryWithAsync<String, String>((c, arg) async {
          await Future<void>.value();
          expect(c<String>(), arg);
          return arg.trim();
        });
        r.factoryWithAsync<int, String>(
          (c, arg) async =>
              (await c.resolveWithAsync<String, String>(arg)).length,
        );
        r.singleton<Transaction>((_) => Transaction(0));
      }),
    ]);
    addTearDown(app.dispose);
    expect(await app.resolveWithAsync<String, String>(' Bob '), 'Bob');
    expect(
      () => app.resolveWith<String, String>(' Bob '),
      throwsA(
        isA<ResolutionError>().having(
          (e) => e.message,
          'async hint',
          contains('resolveWithAsync'),
        ),
      ),
    );
    expect(await app.resolveWithAsync<int, String>(' Bob '), 3);
    expect(
      await app.resolveWithAsync<Transaction, Transaction>(Transaction(9)),
      same(app.resolve<Transaction>()),
    );
    await expectLater(
      app.resolveWithAsync<double, double>(1.0),
      throwsStateError,
    );
    await expectLater(
      app.resolveAsync<String>(),
      throwsA(
        isA<ResolutionError>().having(
          (e) => e.message,
          'hint',
          contains('resolveWithAsync<String, String>'),
        ),
      ),
    );
    expect((await app.validate()).skipped, hasLength(2));
    expect(await app.resolveAllAsync<String>(), isEmpty);
  });

  test(
    'missing arguments are skipped, bound examples await the real result',
    () async {
      final gate = Completer<Receipt>();
      final started = Completer<void>();
      final app = Component([
        Module((r) {
          r.factoryWithAsync<Receipt, int>((_, id) {
            expect(id, 42);
            started.complete();
            return gate.future;
          }, named: #main);
        }),
      ]);
      addTearDown(app.dispose);
      final entry = app.describe().registrations.single;
      expect(entry.argument, int);
      expect(entry.state, RegistrationState.transient);
      expect(entry.toString(), contains('factoryWithAsync'));
      final skipped = (await app.validate()).skipped.single;
      expect(
        (skipped.type, skipped.named, skipped.argument),
        (Receipt, #main, int),
      );
      await expectLater(app.validate(strict: true), throwsStateError);
      expect(app.resolveAll<Receipt>(), isEmpty);
      expect(await app.resolveAllAsync<Receipt>(), isEmpty);
      expect(started.isCompleted, isFalse);
      await app.withBound(42, (request) async {
        expect(() => request.resolveAll<Receipt>(), throwsStateError);
        final validation = request.validate(strict: true);
        final check = expectLater(
          validation,
          throwsA(
            isA<ResolutionError>().having(
              (e) => e.message,
              'message',
              contains('late failure'),
            ),
          ),
        );
        await started.future;
        gate.completeError(StateError('late failure'));
        await check;
      });
    },
  );

  test(
    'async argument sources work and failed factories remain retryable',
    () async {
      final failure = StateError('offline');
      var attempts = 0;
      final app = Component([
        Module((r) {
          r.scopedAsync<int>((_) async => 42);
          r.factoryWithAsync<String, int>((_, id) async {
            if (++attempts == 1) throw failure;
            return 'id=$id';
          });
        }),
      ]);
      addTearDown(app.dispose);
      await expectLater(app.resolveAsync<String>(), throwsA(same(failure)));
      expect(await app.resolveAsync<String>(), 'id=42');
      expect(await app.resolveAllAsync<String>(), ['id=42']);
      expect((await app.validate(strict: true)).checked, 2);
      expect(attempts, 4);
    },
  );

  test('async builders retain the path while forwarding parameters', () async {
    final app = Component([
      Module((r) {
        r.singletonAsync<Envelope>(
          (c) async => Envelope(await c.resolveWithAsync<Receipt, int>(42)),
        );
        r.factoryWithAsync<Receipt, int>((c, _) async {
          await Future<void>.value();
          return (await c.resolveAsync<Envelope>()).receipt;
        });
      }),
    ]);
    addTearDown(app.dispose);
    await expectLater(
      app.ready(timeout: const Duration(seconds: 3)),
      throwsA(
        isA<ResolutionError>().having(
          (e) => e.path.map((s) => s.type),
          'cycle',
          [Envelope, Receipt, Envelope],
        ),
      ),
    );
  });

  test('invalid argument type and disposed resolver are rejected', () async {
    expect(
      () =>
          Module((r) => r.factoryWithAsync<String, Object>((_, _) async => '')),
      throwsArgumentError,
    );
    final app = Component([]);
    await app.dispose();
    final pending = app.resolveWithAsync<Receipt, int>(1);
    await expectLater(pending, throwsStateError);
  });
}
