import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

abstract class Plugin {
  String get name;
}

class NamedPlugin implements Plugin {
  NamedPlugin(this.name);
  @override
  final String name;
}

void main() {
  test('a later async factory fails before any sync factory runs', () async {
    var builds = 0;
    final app = Component([
      Module((r) {
        r.factory<Plugin>((_) {
          builds++;
          return NamedPlugin('local');
        });
        r.factoryAsync<Plugin>((_) async => NamedPlugin('remote'), named: #web);
      }),
    ]);
    addTearDown(app.dispose);
    await app.ready();
    expect(() => app.resolveAll<Plugin>(), throwsA(isA<ResolutionError>()));
    expect(builds, 0);
  });

  test('preflight accounts for cache ownership and shadowing', () async {
    var builds = 0;
    final app = Component([
      Module((r) {
        r.singletonAsync<Plugin>((_) async => NamedPlugin('shared'));
        r.scopedAsync<Plugin>((_) async => NamedPlugin('per scope'), named: 1);
        r.factoryAsync<Plugin>((_) async => NamedPlugin('hidden'), named: 2);
      }),
    ]);
    addTearDown(app.dispose);
    final child = Component([
      Module((r) {
        r.factory<Plugin>((_) {
          builds++;
          return NamedPlugin('child');
        }, named: 2);
      }),
    ], parent: app);
    addTearDown(child.dispose);
    await app.resolveAsync<Plugin>(named: 1);
    expect(() => child.resolveAll<Plugin>(), throwsStateError);
    await app.ready();
    expect(() => child.resolveAll<Plugin>(), throwsStateError);
    expect(builds, 0);
    await child.resolveAsync<Plugin>(named: 1);
    expect(child.resolveAll<Plugin>().map((p) => p.name), [
      'child',
      'shared',
      'per scope',
    ]);
    expect(builds, 1);
  });

  test('returns every registration of the type, nearest first', () {
    final app = Component([
      Module((r) {
        r.value<Plugin>(NamedPlugin('app default'));
        r.singleton<Plugin>((c) => NamedPlugin('app auth'), named: #auth);
        r.factory<Plugin>((c) => NamedPlugin('app log'), named: #log);
      }),
    ]);
    final child = Component([
      Module((r) {
        r.scoped<Plugin>((c) => NamedPlugin('child cache'), named: #cache);
        r.value<Plugin>(NamedPlugin('child auth'), named: #auth);
      }),
    ], parent: app);

    expect(app.resolveAll<Plugin>().map((plugin) => plugin.name), [
      'app default',
      'app auth',
      'app log',
    ]);
    expect(child.resolveAll<Plugin>().map((plugin) => plugin.name), [
      'child cache',
      'child auth',
      'app default',
      'app log',
    ]);
  });

  test('respects the lifetime of each registration', () {
    final app = Component([
      Module((r) {
        r.singleton<Plugin>((c) => NamedPlugin('single'), named: 1);
        r.factory<Plugin>((c) => NamedPlugin('factory'), named: 2);
      }),
    ]);

    final first = app.resolveAll<Plugin>();
    final second = app.resolveAll<Plugin>();

    expect(first[0], same(second[0]));
    expect(first[1], isNot(same(second[1])));
  });

  test('leaves out a factoryWith whose argument is not available', () {
    final app = Component([
      Module((r) {
        r.value<Plugin>(NamedPlugin('plain'));
        r.factoryWith<Plugin, int>(
          (c, id) => NamedPlugin('number $id'),
          named: #numbered,
        );
      }),
    ]);

    expect(app.resolveAll<Plugin>().map((plugin) => plugin.name), ['plain']);
    expect(app.bind<int>(7).resolveAll<Plugin>().map((plugin) => plugin.name), [
      'plain',
      'number 7',
    ]);
  });

  test('matches the exact type only', () {
    final app = Component([
      Module((r) {
        r.value<NamedPlugin>(NamedPlugin('concrete'));
        r.value<String>('unrelated');
      }),
    ]);

    expect(app.resolveAll<Plugin>(), isEmpty);
    expect(app.resolveAll<NamedPlugin>(), hasLength(1));
  });
}
