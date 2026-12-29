// Mirrors the snippets of README.md, so that the documentation keeps
// compiling and keeps telling the truth.

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

class Database {
  bool closed = false;

  static Future<Database> open(String path) async => Database();

  void close() => closed = true;
}

class FakeDatabase extends Database {}

class Settings {
  Settings(this.database);
  final Database database;

  static Future<Settings> load(Database database) async => Settings(database);
}

class UserRepository {
  UserRepository(this.database, [this.settings]);
  final Database database;
  final Settings? settings;

  String? load(int id) => 'user $id';
}

class Request {
  Request(this.path);
  final String path;
}

class UnitOfWork {
  UnitOfWork(this.database, this.request);
  final Database database;
  final Request request;
}

class Handler {
  Handler(this.request, this.work);
  final Request request;
  final UnitOfWork work;

  String handle() => request.path;
}

class Transaction {
  Transaction(this.request);
  final Request request;
  bool closed = false;

  Future<String> report() async => request.path;
  Future<Receipt> loadReceipt(int id) async => Receipt(this, id);
  void close() => closed = true;
}

class Receipt {
  Receipt(this.transaction, this.id);
  final Transaction transaction;
  final int id;
}

extension on Database {
  Future<Transaction> begin(Request request) async => Transaction(request);
}

class AuditLog {
  AuditLog(this.request);
  final Request request;
}

typedef EditorArgs = ({int id, bool draft});

class Editor {
  Editor(this.database, {required this.id, required this.draft});
  final Database database;
  final int id;
  final bool draft;
}

typedef EditorFactory = Editor Function(int id);

enum Env { staging, production }

class Api {
  Api(this.url);
  final String url;
}

class Router {}

class Menu {
  Menu(this.router);
  final Router Function() router;
}

class Clock {}

void main() {
  test('quick start', () async {
    final appModule = Module((r) {
      r.singleton<Database>((c) => Database(), dispose: (db) => db.close());
      r.factory<UserRepository>((c) => UserRepository(c()));
    });

    final app = Component([appModule]);
    final users = app.resolve<UserRepository>();
    expect(identical(users.database, app.resolve<Database>()), isTrue);

    await app.dispose();
    expect(users.database.closed, isTrue);
  });

  test('scopes and runtime values', () async {
    var released = 0;
    final appModule = Module((r) {
      r.singleton<Database>((c) => Database());
      r.scoped<UnitOfWork>(
        (c) => UnitOfWork(c<Database>(), c<Request>()),
        dispose: (_) => released++,
      );
      r.factory<Handler>((c) => Handler(c<Request>(), c<UnitOfWork>()));
      r.singleton<AuditLog>((c) => AuditLog(c<Request>()));
    });
    final app = Component([appModule]);
    final session = Component([], parent: app);
    final incoming = Request('/');

    final request = session.bind<Request>(incoming);
    final handler = request.resolve<Handler>();
    expect(handler.request, same(incoming));
    expect(handler.work, same(request.resolve<UnitOfWork>()));
    expect(handler.work.database, same(app.resolve<Database>()));

    expect(
      () => request.resolve<AuditLog>(),
      throwsA(
        isA<ResolutionError>().having(
          (error) => '$error',
          'toString()',
          'ResolutionError: No registration for Request.\n'
              '  path: AuditLog -> Request\n'
              '  hint: Request is available where the resolution started, '
              'but AuditLog is cached by a component that cannot see it. '
              'Singletons and scoped instances resolve from the component '
              'that caches them: register AuditLog as a factory, or register '
              'Request further up.',
        ),
      ),
    );

    await request.dispose();
    expect(released, 1);
  });

  test('two requests share a database and each get a unit of work', () async {
    final app = Component([
      Module((r) {
        r.singleton<Database>((c) => Database(), dispose: (db) => db.close());
        r.scoped<UnitOfWork>((c) => UnitOfWork(c<Database>(), c<Request>()));
        r.factory<Handler>((c) => Handler(c<Request>(), c<UnitOfWork>()));
      }),
    ]);
    addTearDown(app.dispose);
    final work = <UnitOfWork>[];
    Future<String> handle(Request request) => app.withBound(request, (scope) {
      work.add(scope.resolve<UnitOfWork>());
      return scope.resolve<Handler>().handle();
    });

    final (a, b) = await (handle(Request('/a')), handle(Request('/b'))).wait;
    expect((a, b), ('/a', '/b'));
    expect(work.first, isNot(same(work.last)));
    expect(work.first.database, same(work.last.database));
  });

  test('async arguments share a transaction until the request ends', () async {
    final app = Component([
      Module((r) {
        r.scopedAsync<Transaction>(
          (c) async => Transaction(c()),
          dispose: (tx) => tx.close(),
        );
        r.factoryWithAsync<Receipt, int>((c, id) async {
          final tx = await c.resolveAsync<Transaction>();
          return tx.loadReceipt(id);
        });
      }),
    ]);
    addTearDown(app.dispose);
    late Transaction tx;
    await app.withBound(Request('/receipts'), (request) async {
      final (a, b) = await (
        request.resolveWithAsync<Receipt, int>(1),
        request.resolveWithAsync<Receipt, int>(2),
      ).wait;
      expect((a.id, b.id), (1, 2));
      tx = a.transaction;
      expect(tx, same(b.transaction));
      expect(tx.closed, isFalse);
    });
    expect(tx.closed, isTrue);
  });

  test(
    'validate warms scoped services that a fresh request must await',
    () async {
      final app = Component([
        Module((r) {
          r.scopedAsync<Database>(
            (_) => Database.open('test'),
            dispose: (db) => db.close(),
          );
          r.factory<UserRepository>((c) => UserRepository(c()));
        }),
      ]);
      addTearDown(app.dispose);
      await app.withScope((scope) async {
        await scope.validate(strict: true);
        expect(scope.resolve<UserRepository>().database.closed, isFalse);
      });
      await app.withScope((scope) async {
        await scope.ready();
        expect(() => scope.resolve<UserRepository>(), throwsStateError);
        final db = await scope.resolveAsync<Database>();
        expect(scope.resolve<UserRepository>().database, same(db));
      });
    },
  );

  test('override at the owner prevents startup of a real database', () async {
    var started = 0;
    final real = Module((r) {
      r.singletonAsync<Database>((_) async {
        started++;
        return Database();
      }, dispose: (db) => db.close());
    });
    final fake = FakeDatabase();
    final app = Component([real]);
    addTearDown(app.dispose);
    await app.withBound<Database, void>(fake, (scope) async {
      expect(scope.resolve<Database>(), same(fake));
      await scope.validate(strict: true);
      expect(started, 1);
    });
    final sandbox = Component(
      [real],
      overrides: [Module((r) => r.value<Database>(fake))],
    );
    addTearDown(sandbox.dispose);
    await sandbox.validate(strict: true);
    expect(started, 1);
    expect(sandbox.resolve<Database>(), same(fake));
  });

  test('async scoped services and factories', () async {
    final appModule = Module((r) {
      r.singletonAsync<Database>((c) => Database.open('app.db'));
    });
    final transactions = Module((r) {
      r.scopedAsync<Transaction>(
        (c) async => (await c.resolveAsync<Database>()).begin(c<Request>()),
        dispose: (tx) => tx.close(),
      );
      r.factoryAsync<String>((c) async {
        final tx = await c.resolveAsync<Transaction>();
        return tx.report();
      });
    });
    final reports = Component([appModule, transactions]);
    addTearDown(reports.dispose);
    late Transaction tx;
    await reports.withBound(Request('/sales'), (scope) async {
      final report = await scope.resolveAsync<String>();
      tx = scope.resolve<Transaction>();
      expect(report, '/sales');
      expect(tx.closed, isFalse);
    });
    expect(tx.closed, isTrue);
  });

  test('arguments', () {
    final app = Component([
      Module((r) {
        r.value<Database>(Database());
        r.factoryWith<Editor, EditorArgs>(
          (c, args) => Editor(c(), id: args.id, draft: args.draft),
        );
        r.factory<EditorFactory>(
          (c) =>
              (id) => c.resolveWith<Editor, EditorArgs>((id: id, draft: false)),
        );
      }),
    ]);

    final editor = app.resolveWith<Editor, EditorArgs>((id: 7, draft: true));
    expect((editor.id, editor.draft), (7, true));
    expect(app.resolve<EditorFactory>()(3).id, 3);
  });

  test('named registrations', () {
    final app = Component([
      Module((r) {
        r.singleton<Api>(
          (c) => Api('https://staging.example.com'),
          named: Env.staging,
        );
        r.singleton<Api>(
          (c) => Api('https://example.com'),
          named: Env.production,
        );
      }),
    ]);

    final api = app.resolve<Api>(named: Env.staging);
    final all = app.resolveAll<Api>();
    expect(api.url, 'https://staging.example.com');
    expect(all, hasLength(2));
  });

  test('async singletons', () async {
    final appModule = Module((r) {
      r.singletonAsync<Database>((c) => Database.open('app.db'));
      r.singletonAsync<Settings>(
        (c) async => Settings.load(await c.resolveAsync<Database>()),
      );
      r.singleton<UserRepository>((c) => UserRepository(c(), c()));
    });

    final app = Component([appModule]);
    await app.ready();

    final users = app.resolve<UserRepository>();
    expect(users.settings!.database, same(users.database));
  });

  test('testing', () async {
    final appModule = Module((r) {
      r.singleton<Database>((c) => Database(), dispose: (db) => db.close());
      r.factory<UserRepository>((c) => UserRepository(c()));
      r.factory<Handler>((c) => Handler(c(), UnitOfWork(c(), c())));
    });
    final fakes = Module((r) {
      r.value<Database>(FakeDatabase());
    });

    final app = Component([appModule], overrides: [fakes]);
    addTearDown(app.dispose);

    expect(app.resolve<UserRepository>().load(1), isNotNull);
    expect(app.resolve<UserRepository>().database, isA<FakeDatabase>());
    final report = await app.withBound(
      Request('/'),
      (scope) => scope.validate(),
    );
    expect(report.skipped, isEmpty);
  });

  test('the rest of the API', () {
    final app = Component([
      Module((r) {
        r.singleton<Menu>((c) => Menu(() => c.resolve<Router>()));
        r.singleton<Router>((c) {
          c<Menu>();
          return Router();
        });
      }),
    ]);

    expect(app.tryResolve<Clock>(), isNull);
    expect(app.has<Clock>(), isFalse);
    expect(app<Menu>().router(), same(app.resolve<Router>()));
  });
}
