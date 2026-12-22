import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

enum Env { staging, production }

class Api {
  Api(this.url);
  final String url;
}

void main() {
  test('one type can be registered under several qualifiers', () {
    final component = Component([
      Module((r) {
        r.value<String>('plain');
        r.value<String>('by string', named: 'greeting');
        r.value<String>('by symbol', named: #greeting);
        r.value<String>('by enum', named: Env.staging);
        r.value<String>('by record', named: (Env.production, 2));
      }),
    ]);

    expect(component.resolve<String>(), 'plain');
    expect(component.resolve<String>(named: 'greeting'), 'by string');
    expect(component.resolve<String>(named: #greeting), 'by symbol');
    expect(component.resolve<String>(named: Env.staging), 'by enum');
    expect(component<String>(named: (Env.production, 2)), 'by record');
    expect(component.has<String>(named: Env.production), isFalse);
    expect(component.tryResolve<String>(named: Env.production), isNull);
  });

  test('every lifetime accepts a qualifier', () {
    final component = Component([
      Module((r) {
        r.value<String>('https://staging', named: Env.staging);
        r.factory<Api>((c) => Api(c(named: Env.staging)), named: 'factory');
        r.scoped<Api>((c) => Api(c(named: Env.staging)), named: 'scoped');
        r.singleton<Api>((c) => Api(c(named: Env.staging)), named: 'single');
      }),
    ]);

    for (final name in ['factory', 'scoped', 'single']) {
      expect(component.resolve<Api>(named: name).url, 'https://staging');
    }
    expect(
      component.resolve<Api>(named: 'single'),
      same(component.resolve<Api>(named: 'single')),
    );
    expect(component.has<Api>(), isFalse);
  });

  test('bind accepts a qualifier', () {
    final component = Component([
      Module((r) => r.factory<Api>((c) => Api(c(named: #url)))),
    ]);

    final bound = component.bind<String>('https://bound', named: #url);
    expect(bound.resolve<Api>().url, 'https://bound');
    expect(bound.has<String>(), isFalse);
  });

  test('a missing qualifier lists the ones that are registered', () {
    final component = Component([
      Module((r) {
        r.value<String>('plain');
        r.value<String>('staging', named: Env.staging);
      }),
    ]);

    expect(
      () => component.resolve<String>(named: Env.production),
      throwsA(
        isA<ResolutionError>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('No registration for String (named: Env.production).'),
            contains(
              'hint: String is registered without a name, '
              'named Env.staging.',
            ),
          ),
        ),
      ),
    );
  });
}
