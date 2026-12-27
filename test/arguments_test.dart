import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

typedef EditorArgs = ({int id, bool draft});

class Request {}

class UnitOfWork {}

class Toolbar {
  Toolbar(this.title);
  final String title;
}

class Editor {
  Editor(this.work, this.toolbar, {required this.id, required this.draft});
  final UnitOfWork work;
  final Toolbar toolbar;
  final int id;
  final bool draft;
}

class Screen {
  Screen(this.editor);
  final Editor editor;
}

final module = Module((r) {
  r.scoped<UnitOfWork>((c) => UnitOfWork(), dispose: (_) {});
  r.factory<Toolbar>((c) => Toolbar('Editing #${c<EditorArgs>().id}'));
  r.factoryWith<Editor, EditorArgs>(
    (c, args) => Editor(c(), c(), id: args.id, draft: args.draft),
  );
});

Matcher resolutionError(Object? message) =>
    isA<ResolutionError>().having((e) => e.message, 'message', message);

void main() {
  test('resolveWith passes a typed argument to factoryWith', () {
    final app = Component([module]);

    final editor = app.resolveWith<Editor, EditorArgs>((id: 7, draft: true));

    expect(editor.id, 7);
    expect(editor.draft, isTrue);
  });

  test('the argument is visible to other factories of the resolution', () {
    final app = Component([module]);

    final editor = app.resolveWith<Editor, EditorArgs>((id: 7, draft: true));

    expect(editor.toolbar.title, 'Editing #7');
    expect(app.has<EditorArgs>(), isFalse);
  });

  test('the argument does not create a scope', () {
    final request = Component([module]).bind<Request>(Request());

    final first = request.resolveWith<Editor, EditorArgs>((id: 1, draft: true));
    final second = request.resolveWith<Editor, EditorArgs>((
      id: 2,
      draft: false,
    ));

    expect(first, isNot(same(second)));
    expect(first.work, same(second.work));
    expect(first.work, same(request.resolve<UnitOfWork>()));
  });

  test('the argument is not visible to cached instances', () {
    final app = Component([
      module,
      Module((r) {
        r.scoped<Screen>((c) => Screen(c.resolveWith((id: 1, draft: true))));
        r.singleton<String>((c) => 'Draft: ${c<EditorArgs>().draft}');
        r.factory<List<String>>((c) => [c<String>()]);
      }),
    ]);

    expect(app.resolve<Screen>().editor.id, 1);
    expect(
      () => app.resolveWith<List<String>, EditorArgs>((id: 1, draft: true)),
      throwsA(
        resolutionError(
          allOf(
            contains('No registration for $EditorArgs.'),
            contains('but String is cached by a component that cannot see it'),
          ),
        ),
      ),
    );
  });

  test('resolving without the argument explains how to pass it', () {
    final app = Component([module]);

    expect(
      () => app.resolve<Editor>(),
      throwsA(
        resolutionError(
          'No registration for $EditorArgs.\n'
          '  path: Editor -> $EditorArgs\n'
          '  hint: Editor takes an argument. Resolve it with '
          'resolveWith<Editor, $EditorArgs>(...).',
        ),
      ),
    );
  });

  test('a builder can pass an argument on', () {
    final app = Component([
      module,
      Module((r) {
        r.factory<Screen>(
          (c) => Screen(c.resolveWith((id: c<int>(), draft: false))),
        );
      }),
    ]);

    expect(app.bind<int>(42).resolve<Screen>().editor.id, 42);
  });

  test('an unnamed factory can transform an argument of its own type', () {
    var builds = 0;
    final app = Component([
      Module((r) {
        r.factoryWith<String, String>((c, raw) {
          builds++;
          expect(c<String>(), raw);
          return raw.trim();
        });
        r.factoryWith<String, String>(
          (_, raw) => raw.toUpperCase(),
          named: #upper,
        );
      }),
    ]);
    final child = app.bind<Request>(Request());

    expect(child.resolveWith<String, String>(' Ada '), 'Ada');
    expect(child.resolveWith<String, String>('Bob', named: #upper), 'BOB');
    expect(builds, 1);
    expect(() => child.resolve<String>(), throwsA(isA<ResolutionError>()));
  });

  test('nested arguments do not hide a matching factory', () {
    final app = Component([
      Module((r) {
        r.factoryWith<String, String>((_, raw) => raw.trim());
        r.factoryWith<Toolbar, String>(
          (c, raw) => Toolbar(c.resolveWith<String, String>(raw)),
        );
      }),
    ]);
    expect(app.resolveWith<Toolbar, String>(' Ada ').title, 'Ada');
  });

  test('factoryWith accepts a qualifier', () {
    final app = Component([
      Module((r) {
        r.factoryWith<String, int>((c, id) => 'user $id', named: #user);
        r.factoryWith<String, int>((c, id) => 'order $id', named: #order);
      }),
    ]);

    expect(app.resolveWith<String, int>(1, named: #user), 'user 1');
    expect(app.resolveWith<String, int>(2, named: #order), 'order 2');
  });
}
