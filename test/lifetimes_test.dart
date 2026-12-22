import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Config {
  Config(this.name);
  final String name;
}

class Service {
  Service([this.config]);
  final Config? config;
}

class Holder {
  Holder(this.service);
  final Service service;
}

void main() {
  group('singleton', () {
    test('is built lazily and only once', () {
      var builds = 0;
      final app = Component([
        Module((r) {
          r.singleton<Service>((c) {
            builds++;
            return Service();
          });
        }),
      ]);

      expect(builds, 0);
      expect(app.resolve<Service>(), same(app.resolve<Service>()));
      expect(builds, 1);
    });

    test('belongs to the component, not to the module', () {
      final module = Module((r) => r.singleton<Service>((c) => Service()));
      final first = Component([module]);
      final second = Component([module]);

      expect(first.resolve<Service>(), isNot(same(second.resolve<Service>())));
    });

    test('is shared with the children of its component', () {
      final app = Component([
        Module((r) => r.singleton<Service>((c) => Service())),
      ]);
      final child = Component([], parent: app);
      final bound = child.bind<Config>(Config('bound'));

      final fromLeaf = bound.resolve<Service>();
      expect(child.resolve<Service>(), same(fromLeaf));
      expect(app.resolve<Service>(), same(fromLeaf));
    });

    test('resolves its dependencies from the component that owns it', () {
      final app = Component([
        Module((r) {
          r.value<Config>(Config('app'));
          r.singleton<Service>((c) => Service(c()));
        }),
      ]);
      final child = app.bind<Config>(Config('child'));

      expect(child.resolve<Config>().name, 'child');
      expect(child.resolve<Service>().config!.name, 'app');
    });
  });

  group('factory', () {
    test('builds a new instance on every request', () {
      final app = Component([
        Module((r) => r.factory<Service>((c) => Service())),
      ]);

      expect(app.resolve<Service>(), isNot(same(app.resolve<Service>())));
    });

    test('resolves its dependencies from the component that asked', () {
      final app = Component([
        Module((r) {
          r.value<Config>(Config('app'));
          r.factory<Service>((c) => Service(c()));
        }),
      ]);
      final child = app.bind<Config>(Config('child'));

      expect(app.resolve<Service>().config!.name, 'app');
      expect(child.resolve<Service>().config!.name, 'child');
    });
  });

  group('scoped', () {
    test('is built once for every component that asks', () {
      var builds = 0;
      final app = Component([
        Module((r) {
          r.scoped<Service>((c) {
            builds++;
            return Service();
          });
        }),
      ]);
      final first = Component([], parent: app);
      final second = app.bind<Config>(Config('second'));

      expect(app.resolve<Service>(), same(app.resolve<Service>()));
      expect(first.resolve<Service>(), same(first.resolve<Service>()));
      expect(second.resolve<Service>(), same(second.resolve<Service>()));
      expect(first.resolve<Service>(), isNot(same(app.resolve<Service>())));
      expect(first.resolve<Service>(), isNot(same(second.resolve<Service>())));
      expect(builds, 3);
    });

    test('resolves its dependencies from the component that asked', () {
      final app = Component([
        Module((r) => r.scoped<Service>((c) => Service(c()))),
      ]);
      final child = app.bind<Config>(Config('child'));

      expect(child.resolve<Service>().config!.name, 'child');
    });

    test('is cached by the owner of a singleton that depends on it', () {
      final app = Component([
        Module((r) {
          r.scoped<Service>((c) => Service());
          r.singleton<Holder>((c) => Holder(c()));
        }),
      ]);
      final child = Component([], parent: app);

      final holder = child.resolve<Holder>();
      expect(holder.service, same(app.resolve<Service>()));
      expect(holder.service, isNot(same(child.resolve<Service>())));
    });
  });

  group('value', () {
    test('returns the registered instance', () {
      final config = Config('app');
      final app = Component([Module((r) => r.value<Config>(config))]);

      expect(app.resolve<Config>(), same(config));
    });
  });
}
