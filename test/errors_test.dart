import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Clock {}

class PriceCalculator {
  PriceCalculator(this.clock);
  final Clock clock;
}

class CartService {
  CartService(this.calculator);
  final PriceCalculator calculator;
}

class A {
  A(this.b);
  final Object b;
}

class B {
  B(this.a);
  final Object a;
}

class Node {
  Node(this.next);
  final Node? next;
}

Matcher resolutionError(Object? message) =>
    isA<ResolutionError>().having((e) => e.message, 'message', message);

void main() {
  group('a missing registration', () {
    test('is reported as a ResolutionError, which is a StateError', () {
      final component = Component([]);

      expect(
        () => component.resolve<Clock>(),
        throwsA(
          allOf(
            isA<StateError>(),
            resolutionError('No registration for Clock.'),
            isA<ResolutionError>()
                .having((e) => e.path, 'path', [(type: Clock, named: null)])
                .having(
                  (e) => '$e',
                  'toString()',
                  'ResolutionError: No registration for Clock.',
                ),
          ),
        ),
      );
    });

    test('shows the path that led to it', () {
      final component = Component([
        Module((r) {
          r.factory<CartService>((c) => CartService(c()));
          r.singleton<PriceCalculator>((c) => PriceCalculator(c()));
        }),
      ]);

      expect(
        () => component.resolve<CartService>(),
        throwsA(
          isA<ResolutionError>()
              .having(
                (e) => e.message,
                'message',
                'No registration for Clock.\n'
                    '  path: CartService -> PriceCalculator -> Clock',
              )
              .having((e) => e.path.map((step) => step.type), 'path', [
                CartService,
                PriceCalculator,
                Clock,
              ]),
        ),
      );
    });

    test('explains a singleton that needs a value from a child', () {
      final app = Component([
        Module((r) {
          r.singleton<PriceCalculator>((c) => PriceCalculator(c()));
          r.factory<CartService>((c) => CartService(c()));
        }),
      ]);
      final child = app.bind<Clock>(Clock());

      expect(
        () => child.resolve<CartService>(),
        throwsA(
          resolutionError(
            allOf(
              contains('No registration for Clock.'),
              contains('path: CartService -> PriceCalculator -> Clock'),
              contains(
                'hint: Clock is available where the resolution started, but '
                'PriceCalculator is cached by a component that cannot see it.',
              ),
            ),
          ),
        ),
      );
    });

    test('does not leave anything cached', () {
      var attempts = 0;
      final app = Component([
        Module((r) {
          r.singleton<PriceCalculator>((c) {
            attempts++;
            return PriceCalculator(c());
          });
        }),
      ]);

      expect(() => app.resolve<PriceCalculator>(), throwsStateError);
      expect(() => app.resolve<PriceCalculator>(), throwsStateError);
      expect(attempts, 2);
    });
  });

  test('a type that was not inferred is reported', () {
    final component = Component([Module((r) => r.value<Clock>(Clock()))]);

    expect(
      () => component.resolve<Object>(),
      throwsA(
        resolutionError(contains('The type to resolve could not be inferred')),
      ),
    );
    expect(() => component.has<Object>(), throwsStateError);
    expect(() => component.tryResolve<Object>(), throwsStateError);
    expect(() => component.resolveAll<Object>(), throwsStateError);
    expect(() => component.bind<Object>(Clock()), throwsStateError);
    expect(component.resolveAsync<Object>(), throwsStateError);
  });

  test('an exception thrown by a builder is not wrapped', () {
    final component = Component([
      Module((r) {
        r.factory<Clock>((c) => throw const FormatException('broken'));
        r.factory<PriceCalculator>((c) => PriceCalculator(c()));
      }),
    ]);

    expect(() => component.resolve<PriceCalculator>(), throwsFormatException);
  });

  group('a circular dependency', () {
    test('between singletons is detected', () {
      final component = Component([
        Module((r) {
          r.singleton<A>((c) => A(c<B>()));
          r.singleton<B>((c) => B(c<A>()));
        }),
      ]);

      expect(
        () => component.resolve<A>(),
        throwsA(
          isA<ResolutionError>()
              .having(
                (e) => e.message,
                'message',
                allOf(
                  startsWith('Circular dependency on A.\n  path: A -> B -> A'),
                  contains('hint: Break the cycle'),
                ),
              )
              .having((e) => e.path.map((step) => step.type), 'path', [
                A,
                B,
                A,
              ]),
        ),
      );
    });

    test('between factories and scoped registrations is detected', () {
      final component = Component([
        Module((r) {
          r.factory<A>((c) => A(c<B>()));
          r.scoped<B>((c) => B(c<A>()));
          r.factory<Node>((c) => Node(c()));
        }),
      ]);

      expect(
        () => component.resolve<B>(),
        throwsA(resolutionError(contains('path: B -> A -> B'))),
      );
      expect(
        () => component.resolve<Node>(),
        throwsA(resolutionError(contains('path: Node -> Node'))),
      );
    });

    test('through a child created with bind is detected', () {
      final component = Component([
        Module((r) {
          r.singleton<A>((c) => A(c.bind<Clock>(Clock()).resolve<B>()));
          r.factory<B>((c) => B(c<A>()));
        }),
      ]);

      expect(
        () => component.resolve<A>(),
        throwsA(resolutionError(contains('path: A -> B -> A'))),
      );
    });

    test('through a resolver that was kept is detected', () {
      final component = Component([
        Module((r) {
          r.singleton<A>((c) => A(() => c.resolve<B>()));
          // Calls the lazy side while it is still being built itself.
          r.singleton<B>((c) => B((c<A>().b as B Function())()));
        }),
      ]);

      expect(
        () => component.resolve<B>(),
        throwsA(resolutionError(startsWith('Circular dependency on B.'))),
      );
    });

    test('through the component itself is detected', () {
      var builds = 0;
      late final Component component;
      component = Component([
        Module((r) {
          r.singleton<A>((c) {
            builds++;
            return A(component.resolve<A>());
          });
          r.scoped<B>((c) => B(component.resolve<B>()));
        }),
      ]);

      expect(
        () => component.resolve<A>(),
        throwsA(resolutionError(startsWith('Circular dependency on A.'))),
      );
      expect(
        () => component.resolve<B>(),
        throwsA(resolutionError(startsWith('Circular dependency on B.'))),
      );
      expect(builds, 1);
    });

    test('can be broken by resolving one side lazily', () {
      final component = Component([
        Module((r) {
          r.singleton<A>((c) => A(() => c.resolve<B>()));
          r.singleton<B>((c) => B(c<A>()));
        }),
      ]);

      final a = component.resolve<A>();
      final b = (a.b as B Function())();
      expect(b.a, same(a));
      expect(component.resolve<B>(), same(b));
    });
  });

  group('a long path', () {
    /// Resolves `steps` factories that lead to a missing [Clock].
    ResolutionError failAfter(int steps) {
      final component = Component([
        Module((r) {
          for (var step = 1; step < steps; step++) {
            r.factory<Node>(
              (c) => Node(c.resolve<Node>(named: step + 1)),
              named: step,
            );
          }
          r.factory<Node>((c) {
            c.resolve<Clock>();
            return Node(null);
          }, named: steps);
        }),
      ]);
      try {
        component.resolve<Node>(named: 1);
      } on ResolutionError catch (error) {
        return error;
      }
      fail('Clock is not registered');
    }

    String nodes(int first, int last) =>
        [for (var step = first; step <= last; step++) 'Node (named: $step)']
            .join(' -> ');

    test('is spelled out up to 12 steps', () {
      final error = failAfter(11);

      expect(
        error.message,
        'No registration for Clock.\n  path: ${nodes(1, 11)} -> Clock',
      );
      expect(error.path, hasLength(12));
    });

    test('is shortened to the last 12 steps, but only in the message', () {
      final error = failAfter(12);

      expect(
        error.message,
        'No registration for Clock.\n  path: ... -> ${nodes(2, 12)} -> Clock',
      );
      expect(error.path, hasLength(13));
      expect(error.path.first, (type: Node, named: 1));
      expect(error.path.last, (type: Clock, named: null));
    });
  });

  test('only the most specific hint is given', () {
    final app = Component([
      Module((r) {
        r.value<Clock>(Clock(), named: 'utc');
        r.singleton<PriceCalculator>((c) => PriceCalculator(c()));
        r.factory<CartService>((c) => CartService(c()));
      }),
    ]);

    expect(
      () => app.resolve<CartService>(),
      throwsA(
        resolutionError(
          'No registration for Clock.\n'
          '  path: CartService -> PriceCalculator -> Clock\n'
          '  hint: Clock is registered named utc.',
        ),
      ),
    );
    expect(
      () => app.bind<Clock>(Clock()).resolve<CartService>(),
      throwsA(
        resolutionError(
          allOf(
            contains('hint: Clock is available where the resolution started'),
            isNot(contains('named utc')),
          ),
        ),
      ),
    );
  });

  test('a runaway recursion is stopped', () {
    final component = Component([
      Module((r) {
        r.factoryWith<Node, int>(
          (c, depth) => Node(c.resolveWith<Node, int>(depth + 1)),
        );
      }),
    ]);

    expect(
      () => component.resolveWith<Node, int>(0),
      throwsA(
        resolutionError(
          allOf(
            contains('Resolution is more than 256 levels deep.'),
            contains('path: ... -> Node -> Node -> Node'),
            contains('hint: This usually means'),
          ),
        ),
      ),
    );
  });
}
