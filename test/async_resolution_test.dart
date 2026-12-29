import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Plugin {
  Plugin(this.name);
  final String name;
}

class Extra extends Plugin {
  Extra() : super('extra');
}

class Host {
  Host(this.plugins);
  final List<Plugin> plugins;
}

void main() {
  test(
    'async groups preserve order, shadowing and the requesting scope',
    () async {
      final original = Plugin('old');
      final app = Component([
        Module((r) {
          r.singletonAsync<Plugin>((_) async => Plugin('root'));
          r.scopedAsync<Plugin>((c) async => Plugin(c<String>()), named: 1);
          r.value<Plugin>(original, named: 2);
          r.factoryWithAsync<Plugin, int>(
            (_, id) async => Plugin('arg$id'),
            named: 3,
          );
          r.factoryWith<Plugin, String>((_, s) => Plugin('sync $s'), named: 4);
          r.factoryAsync<Host>(
            (c) async => Host(await c.resolveAllAsync<Plugin>()),
          );
          r.value<Extra>(Extra());
        }),
      ]);
      addTearDown(app.dispose);
      final child = Component([
        Module((r) {
          r.value('child');
          r.factoryAsync<Plugin>((_) async => Plugin('new'), named: 2);
          r.factory<Plugin>((_) => Plugin('sync'), named: 5);
        }),
      ], parent: app);
      addTearDown(child.dispose);
      final first = (await child.resolveAsync<Host>()).plugins;
      final second = await child.resolveAllAsync<Plugin>();
      expect(first.map((p) => p.name), [
        'new',
        'sync',
        'root',
        'child',
        'sync child',
      ]);
      expect(second[0], isNot(same(first[0])));
      expect(second[1], isNot(same(first[1])));
      expect(second[2], same(app.resolve<Plugin>()));
      expect(second[3], same(first[3]));
      expect(await child.resolveAllAsync<double>(), isEmpty);
      await child.withBound(42, (scope) async {
        final all = await scope.resolveAllAsync<Plugin>();
        expect(all.map((p) => p.name), contains('arg42'));
        expect(all[3], isNot(same(first[3])));
      });
    },
  );

  test('all builders start together and partial factory successes remain accessible', () async {
    final gate = Completer<Plugin>();
    final lastStarted = Completer<void>();
    final success = Plugin('slow');
    final failure = StateError('failed');
    final app = Component([
      Module((r) {
        r.factoryAsync<Plugin>((_) => gate.future);
        r.factory<Plugin>((_) => throw failure, named: 1);
        r.factoryAsync<Plugin>((_) async {
          lastStarted.complete();
          throw const FormatException('async');
        }, named: 2);
      }),
    ]);
    addTearDown(app.dispose);
    final result = app.resolveAllAsync<Plugin>();
    await lastStarted.future.timeout(const Duration(seconds: 2));
    gate.complete(success);
    try {
      await result;
      fail('Expected both errors');
    } on ParallelWaitError<List<Plugin?>, List<AsyncError?>> catch (error) {
      expect(error.values, [success, null, null]);
      expect(error.errors.first, isNull);
      expect(error.errors[1]!.error, same(failure));
      expect(error.errors[2]!.error, isFormatException);
      expect(error.errors[2]!.stackTrace.toString(), isNotEmpty);
    }
  });

  test(
    'groups keep the async cycle detection of the requesting builder',
    () async {
      final app = Component([
        Module((r) {
          r.singletonAsync<Host>(
            (c) async => Host(await c.resolveAllAsync<Plugin>()),
          );
          r.factoryAsync<Plugin>((c) async {
            await c.resolveAsync<Host>();
            return Plugin('cyclic');
          });
        }),
      ]);
      addTearDown(app.dispose);
      await expectLater(
        app.ready(timeout: const Duration(seconds: 2)),
        throwsA(
          isA<ParallelWaitError<List<Plugin?>, List<AsyncError?>>>().having(
            (e) => e.errors.single!.error,
            'cycle',
            isA<ResolutionError>(),
          ),
        ),
      );
    },
  );

  test('optional async lookups only swallow missing registrations', () async {
    final failure = StateError('bad plugin');
    final app = Component([
      Module((r) {
        r.value<int>(42);
        r.singletonAsync<Plugin>((_) async => Plugin('live'), named: 1);
        r.factoryAsync<Host>(
          (c) async => Host([(await c.tryResolveAsync<Plugin>(named: 1))!]),
        );
        r.factoryAsync<Plugin>((_) async => throw failure, named: 2);
        r.factory<Plugin>((c) => Plugin(c<String>()), named: 3);
      }),
    ]);
    addTearDown(app.dispose);
    expect(await app.tryResolveAsync<Plugin>(), isNull);
    expect(await app.tryResolveAsync<int>(), 42);
    final host = await app.resolveAsync<Host>();
    expect(host.plugins.single, same(app.resolve<Plugin>(named: 1)));
    await expectLater(
      app.tryResolveAsync<Plugin>(named: 2),
      throwsA(same(failure)),
    );
    await expectLater(
      app.tryResolveAsync<Plugin>(named: 3),
      throwsA(isA<ResolutionError>()),
    );
    await expectLater(app.tryResolveAsync<Object>(), throwsStateError);
    await expectLater(app.resolveAllAsync<Object>(), throwsStateError);
    await app.dispose();
    await expectLater(app.tryResolveAsync<Extra>(), throwsStateError);
    await expectLater(app.resolveAllAsync<Extra>(), throwsStateError);
  });
}
