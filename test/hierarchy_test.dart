import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Person {
  Person(this.firstName);
  final String firstName;
}

class AgedPerson {
  AgedPerson(this.firstName, this.age);
  final String? firstName;
  final int age;
}

class Heavy {}

class Lazy {
  Lazy(this.heavy);
  final Heavy Function() heavy;
}

class Id {
  Id(this.value);
  final int value;
}

class Editor {
  Editor(this.id);
  final Id id;
}

typedef EditorFactory = Editor Function(int id);

void main() {
  test('a child sees the registrations of its parent', () {
    final parent = Component([Module((r) => r.factory<String>((c) => 'name'))]);
    final child = Component([
      Module((r) => r.factory<Person>((c) => Person(c.resolve()))),
    ], parent: parent);

    expect(child.resolve<Person>().firstName, 'name');
  });

  test('a parent does not see the registrations of its children', () {
    final parent = Component([]);
    final child = Component([
      Module((r) => r.value<String>('child')),
    ], parent: parent);

    expect(child.has<String>(), isTrue);
    expect(parent.has<String>(), isFalse);
    expect(() => parent.resolve<String>(), throwsStateError);
  });

  test('a child shadows the registrations of its parent', () {
    final parent = Component([Module((r) => r.value<String>('parent'))]);
    final child = Component([
      Module((r) => r.value<String>('child')),
    ], parent: parent);

    expect(parent.resolve<String>(), 'parent');
    expect(child.resolve<String>(), 'child');
  });

  test('bind passes a runtime value to a factory of the parent', () {
    final component = Component([
      Module((r) => r.factory<Person>((c) => Person(c.resolve()))),
    ]);

    final person = component.bind<String>('Vicodin').resolve<Person>();
    expect(person.firstName, 'Vicodin');
  });

  test('binds can be chained', () {
    final component = Component([
      Module((r) => r.factory<AgedPerson>((c) => AgedPerson(c(), c()))),
    ]);

    final person = component
        .bind<String>('Vicodin')
        .bind<int>(29)
        .resolve<AgedPerson>();
    expect(person.firstName, 'Vicodin');
    expect(person.age, 29);
  });

  test('a resolver can be called like a function', () {
    final component = Component([Module((r) => r.value<String>('value'))]);

    expect(component<String>(), 'value');
    final String inferred = component();
    expect(inferred, 'value');
  });

  test('the type is inferred as non-nullable for a nullable target', () {
    final component = Component([Module((r) => r.value<String>('value'))]);

    String? value;
    expect(value, isNull);
    value = component.resolve();
    expect(value, 'value');
  });

  test('has and tryResolve report what is registered', () {
    final component = Component([
      Module((r) {
        r.value<String>('value');
        r.factory<Person>((c) => Person(c.resolve<Heavy>().toString()));
      }),
    ]);

    expect(component.has<String>(), isTrue);
    expect(component.has<int>(), isFalse);
    expect(component.tryResolve<String>(), 'value');
    expect(component.tryResolve<int>(), isNull);
    expect(
      () => component.tryResolve<Person>(),
      throwsA(isA<ResolutionError>()),
      reason: 'a registration that fails to build is not "missing"',
    );
  });

  test('a missing dependency behind many binds fails fast', () {
    var builds = 0;
    Component component = Component([
      Module((r) {
        r.factory<Person>((c) {
          builds++;
          return Person(c.resolve<Heavy>().toString());
        });
      }),
    ]);
    for (var level = 0; level < 60; level++) {
      component = component.bind<int>(level, named: level);
    }

    expect(() => component.resolve<Person>(), throwsA(isA<ResolutionError>()));
    expect(builds, 1);
  });

  group('inside a builder', () {
    test('the resolver can be kept for later', () {
      var builds = 0;
      final component = Component([
        Module((r) {
          r.singleton<Lazy>((c) => Lazy(() => c.resolve<Heavy>()));
          r.singleton<Heavy>((c) {
            builds++;
            return Heavy();
          });
        }),
      ]);

      final lazy = component.resolve<Lazy>();
      expect(builds, 0);
      expect(lazy.heavy(), same(lazy.heavy()));
      expect(builds, 1);
    });

    test('bind creates a child scope', () {
      final component = Component([
        Module((r) {
          r.factory<Editor>((c) => Editor(c()));
          r.factory<EditorFactory>(
            (c) =>
                (id) => c.bind<Id>(Id(id)).resolve<Editor>(),
          );
          r.factory<Person>(
            (c) => Person('${c.bind<Id>(Id(1)).resolve<Editor>().id.value}'),
          );
        }),
      ]);

      expect(component.resolve<EditorFactory>()(7).id.value, 7);
      expect(component.resolve<Person>().firstName, '1');
    });

    test('has, tryResolve and resolveAll look from the same place', () {
      final component = Component([
        Module((r) {
          r.factory<List<String>>(
            (c) => [
              if (c.has<String>()) c.tryResolve<String>()!,
              ...c.resolveAll<int>().map((number) => '$number'),
              '${c.tryResolve<double>()}',
            ],
          );
        }),
      ]);

      expect(component.resolve<List<String>>(), ['null']);
      expect(
        component.bind<String>('bound').bind<int>(1).resolve<List<String>>(),
        ['bound', '1', 'null'],
      );
    });
  });
}
