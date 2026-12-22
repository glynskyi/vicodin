import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Service {
  Service(this.name);
  final String name;
}

void main() {
  group('Module', () {
    test('rejects registering the same type twice', () {
      expect(
        () => Module((r) {
          r.value<String>('first');
          r.factory<String>((c) => 'second');
        }),
        throwsA(
          isA<ArgumentError>().having(
            (error) => '${error.message}',
            'message',
            'String is registered twice in the same module.',
          ),
        ),
      );
    });

    test('allows the same type under different qualifiers', () {
      final module = Module((r) {
        r.value<String>('first');
        r.value<String>('second', named: 2);
      });

      expect(Component([module]).resolveAll<String>(), ['first', 'second']);
    });

    test('rejects a type that was not inferred', () {
      expect(
        () => Module((r) => r.value<Object>(Service('service'))),
        throwsArgumentError,
      );
      expect(
        () => Module(
          (r) => r.factoryWith<Service, Object>((c, arg) => Service('$arg')),
        ),
        throwsArgumentError,
      );
    });

    test('cannot be changed after it was created', () {
      late Registrar captured;
      Module((r) => captured = r);

      expect(() => captured.value<String>('late'), throwsStateError);
    });

    test('can be imported by several components', () {
      var builds = 0;
      final module = Module((r) {
        r.singleton<Service>((c) => Service('${++builds}'));
      });

      expect(Component([module]).resolve<Service>().name, '1');
      expect(Component([module]).resolve<Service>().name, '2');
    });
  });

  group('Component', () {
    test('rejects two modules that register the same type', () {
      final first = Module((r) => r.value<String>('first'));
      final second = Module((r) => r.value<String>('second'));

      expect(
        () => Component([first, second]),
        throwsA(
          isA<ArgumentError>().having(
            (error) => '${error.message}',
            'message',
            contains('String is registered by more than one imported module'),
          ),
        ),
      );
      expect(() => Component([first, first]), throwsArgumentError);
    });

    test('replaces registrations with overrides', () {
      final module = Module((r) {
        r.singleton<Service>((c) => Service(c()));
        r.value<String>('real');
      });
      final fakes = Module((r) => r.value<String>('fake'));

      final component = Component([module], overrides: [fakes]);
      expect(component.resolve<Service>().name, 'fake');
    });

    test('an override may change the lifetime', () {
      final module = Module((r) => r.singleton<Service>((c) => Service('a')));
      final fakes = Module((r) => r.factory<Service>((c) => Service('b')));

      final component = Component([module], overrides: [fakes]);
      expect(
        component.resolve<Service>(),
        isNot(same(component.resolve<Service>())),
      );
    });

    test('rejects an override that replaces nothing', () {
      final module = Module((r) => r.value<String>('real'));
      final fakes = Module((r) => r.value<String>('fake', named: 'typo'));

      expect(
        () => Component([module], overrides: [fakes]),
        throwsA(
          isA<ArgumentError>().having(
            (error) => '${error.message}',
            'message',
            contains('The override for String (named: typo) replaces nothing'),
          ),
        ),
      );
    });

    test('rejects an override for a registration of the parent', () {
      final parent = Component([Module((r) => r.value<String>('real'))]);
      final fakes = Module((r) => r.value<String>('fake'));

      expect(
        () => Component([], parent: parent, overrides: [fakes]),
        throwsArgumentError,
      );
    });

    test('rejects overriding the same registration twice', () {
      final module = Module((r) => r.value<String>('real'));
      final fakes = Module((r) => r.value<String>('fake'));

      expect(
        () => Component([module], overrides: [fakes, fakes]),
        throwsA(
          isA<ArgumentError>().having(
            (error) => '${error.message}',
            'message',
            'String is overridden more than once.',
          ),
        ),
      );
    });
  });
}
