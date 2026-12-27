# Vicodin

[![pub](https://img.shields.io/pub/v/vicodin)](https://pub.dev/packages/vicodin)
[![pub points](https://img.shields.io/pub/points/vicodin)](https://pub.dev/packages/vicodin/score)
[![build](https://github.com/glynskyi/vicodin/actions/workflows/ci.yml/badge.svg)](https://github.com/glynskyi/vicodin/actions/workflows/ci.yml)
[![license](https://img.shields.io/badge/license-MIT-blue.svg)](https://opensource.org/licenses/MIT)

A simple, lightweight **dependency injection (DI) container** for Dart and
Flutter. Describe how your objects are built in modules, compose the modules
into an immutable inversion of control (IoC) container called a component, and
ask it for what you need.

```dart
final appModule = Module((r) {
  r.singleton<Database>((c) => Database(), dispose: (db) => db.close());
  r.factory<UserRepository>((c) => UserRepository(c()));
});

final app = Component([appModule]);
final users = app.resolve<UserRepository>();
```

## Why vicodin

- **Hierarchical scopes.** Handle two requests at once. Each gets its own
  scoped services and shares the same app-level singletons. `withBound` and
  `withScope` await cleanup even when the operation fails.
- **Async startup.** Await shared services with `ready()`, set a deadline
  and see which dependencies are still starting. Use `describe()` to inspect
  a component without running its builders.
- **Testing and graph validation.** Swap services with `overrides` and use
  `validate()` in a test. It runs builders, so supply fakes for external
  resources and bind sample arguments for parameterized factories.
- **Pure Dart.** No code generation, no build step, no reflection. It runs the
  same on the Dart VM, Flutter, the web and WebAssembly. The only dependency is
  [ktx](https://pub.dev/packages/ktx), a small pure Dart package of collection
  operators that has no dependencies of its own.
- **No global state.** There is no static service locator. A component is an
  ordinary object that you create, pass around and throw away, so every test
  can build its own.
- **Immutable after composition.** Nothing can be registered, replaced or
  reset at runtime, which rules out registration-order bugs.
- **Three lifetimes, one rule.** Factory, scoped and singleton, and an instance
  that a component caches always resolves its dependencies from that
  component. A singleton can never capture something shorter-lived.
- **Runtime values are just bindings.** `bind` creates a child scope that
  carries a value such as the current request or user, and everything built
  below can depend on it.
- **Errors that tell you what to fix.** Circular dependencies are detected,
  and every error shows the resolution path:
  `CheckoutPage -> CartService -> Clock`.
- **Your classes never import it.** Dependencies arrive through constructors.

## Install

```sh
dart pub add vicodin
```

Vicodin 2 requires Dart 3.14 or later.

## Quick start

```dart
import 'package:vicodin/vicodin.dart';

class Database {
  void close() {}
}

class UserRepository {
  UserRepository(this.database);
  final Database database;
}

// 1. Describe how things are built.
final appModule = Module((r) {
  r.singleton<Database>((c) => Database(), dispose: (db) => db.close());
  r.factory<UserRepository>((c) => UserRepository(c()));
});

Future<void> main() async {
  // 2. Compose modules into a component.
  final app = Component([appModule]);

  // 3. Resolve what you need.
  final users = app.resolve<UserRepository>();
  print(identical(users.database, app.resolve<Database>())); // true

  // 4. Release what the component created.
  await app.dispose();
}
```

Inside a builder, `c` is a `Resolver`. `c()` is short for `c.resolve()`, and
the type is inferred from the constructor parameter it is passed to. Always
resolve through `c` inside a builder: it carries the resolution path that makes
cycle detection and error messages work.

## Lifetimes

| Registration | Built | Resolves its dependencies from | Disposed |
| --- | --- | --- | --- |
| `r.factory<T>` | on every request | the component that asked | by the caller |
| `r.factoryAsync<T>` | on every `resolveAsync` | the component that asked | by the caller |
| `r.scoped<T>` | once per component that asks | that component | with that component |
| `r.scopedAsync<T>` | on first `resolveAsync` per component | that component | with that component |
| `r.singleton<T>` | once, on first use | the component that imports the module | with that component |
| `r.singletonAsync<T>` | once, by `ready()` or `resolveAsync()` | the component that imports the module | with that component |
| `r.value<T>` | never; you provide it | | never |

All of them are lazy. A module holds no instances, so the same module can be
imported by several components and each one gets its own singletons.

## Scopes and runtime values

Components form a tree. A child sees everything its parents register and can
shadow it; a parent never sees its children.

```dart
final app = Component([appModule]);
final session = Component([sessionModule], parent: app);
```

`bind` is the short way to create a child that carries one runtime value. It
is how you pass something that only exists at runtime, such as the current
request, to the objects that need it:

```dart
final appModule = Module((r) {
  r.singleton<Database>((c) => Database());
  r.scoped<UnitOfWork>((c) => UnitOfWork(c<Database>(), c<Request>()));
  r.factory<Handler>((c) => Handler(c<Request>(), c<UnitOfWork>()));
});

final request = app.bind<Request>(incoming);
final handler = request.resolve<Handler>(); // sees Request
await request.dispose();                    // releases this request's UnitOfWork
```

`Handler` and `UnitOfWork` are declared in the app module, yet they see the
`Request` because factories and scoped registrations resolve from the
component that asked. The `Database` singleton stays with `app`.

If a singleton asks for a value that only a child has, vicodin does not
silently hand it the first child's value. It throws and explains why:

```dart
r.singleton<AuditLog>((c) => AuditLog(c<Request>()));

request.resolve<AuditLog>();
```

```text
ResolutionError: No registration for Request.
  path: AuditLog -> Request
  hint: Request is available where the resolution started, but AuditLog is
  cached by a component that cannot see it. Singletons and scoped instances
  resolve from the component that caches them: register AuditLog as a factory,
  or register Request further up.
```

Prefer a type of your own or a record for bound values. A bare `String` or
`int` would satisfy every other request for that type.

### Automatic cleanup

For a single operation, `withBound` binds a value and runs a callback in the
child. Two callbacks can run at the same time and finish in either order.
The same module above can handle both requests.

```dart
Future<String> handle(Request request) => app.withBound(request, (scope) {
  return scope.resolve<Handler>().handle();
});

final (a, b) = await (handle(Request('/a')), handle(Request('/b'))).wait;
```

For a fresh scope with no bound value or several local registrations,
use `withScope`. Its optional `modules` and `overrides` work like the
`Component` constructor.

```dart
await app.withScope((scope) async {
  await scope.ready();
  await scope.resolve<ImportJob>().run();
}, modules: [importModule]);
```

Both helpers accept synchronous and asynchronous callbacks. They return a
Future that completes after cleanup. Finish using scoped resources inside
the callback. The supplied value and the parent remain yours.

A single error propagates unchanged. If both the operation and cleanup fail,
catch `ScopeError` to inspect `bodyError`, `bodyStackTrace` and `disposalError`.

## Arguments

For a factory that takes an argument, register it with `factoryWith` and pass
the argument with `resolveWith`. Use a record for more than one value:

```dart
typedef EditorArgs = ({int id, bool draft});

r.factoryWith<Editor, EditorArgs>(
  (c, args) => Editor(c(), id: args.id, draft: args.draft),
);

final editor = app.resolveWith<Editor, EditorArgs>((id: 7, draft: true));
```

The compiler checks the value against the argument type you specify. Use
the same argument type as the registration. `resolveWith` makes the argument
available to factories during this resolution. Scoped instances and
singletons keep coming from the component you called.

To let a class create objects on demand without knowing about the container,
register a function:

```dart
typedef EditorFactory = Editor Function(int id);

r.factory<EditorFactory>(
  (c) => (id) => c.resolveWith<Editor, EditorArgs>((id: id, draft: false)),
);
```

## Named registrations

Register several instances of one type under a qualifier. Any value with
equality works: an enum, a string, a symbol or a record.

```dart
r.singleton<Api>((c) => Api('https://staging.example.com'), named: Env.staging);
r.singleton<Api>((c) => Api('https://example.com'), named: Env.production);

final api = app.resolve<Api>(named: Env.staging);
final all = app.resolveAll<Api>(); // every Api, whatever its qualifier
```

## Async singletons

Some objects need to be awaited before they exist. Register them with
`singletonAsync`, await `ready()` once at startup, and resolve them
synchronously from then on:

```dart
final appModule = Module((r) {
  r.singletonAsync<Database>((c) => Database.open('app.db'));
  r.singletonAsync<Settings>(
    (c) async => Settings.load(await c.resolveAsync<Database>()),
  );
  r.singleton<UserRepository>((c) => UserRepository(c(), c()));
});

final app = Component([appModule]);
await app.ready();

final users = app.resolve<UserRepository>(); // no await needed any more
```

Async singletons are started together and wait for each other through
`resolveAsync`. Concurrent requests share one build, a failed build is retried
on the next request, and a circular dependency is reported as an error instead
of hanging forever.

### Async scoped services and factories

An application can share a database and open a separate transaction for
each request. These registrations stay lazy during `ready()`.

```dart
final transactions = Module((r) {
  r.scopedAsync<Transaction>(
    (c) async => (await c.resolveAsync<Database>()).begin(c<Request>()),
    dispose: (tx) => tx.close(),
  );
  r.factoryAsync<Report>((c) async {
    final tx = await c.resolveAsync<Transaction>();
    return tx.report();
  });
});

final reports = Component([appModule, transactions]);
try {
  await reports.withBound(incoming, (scope) async {
    final report = await scope.resolveAsync<Report>();
    final tx = scope.resolve<Transaction>(); // already open in this scope
    print(report);
    print(tx);
  });
} finally {
  await reports.dispose();
}
```

Concurrent requests for the same async scoped service share one build in
that scope. A failed build can be retried. Once built, the service is
available synchronously. An async factory always requires `resolveAsync`
and the caller owns each result. A synchronous lookup, including
`resolveAll`, throws if a matching registration needs an async build.

### Startup diagnostics

```dart
try {
  await app.ready(timeout: const Duration(seconds: 5));
} on ReadyTimeoutException catch (error) {
  for (final service in error.pending) {
    print(service);
  }
  rethrow;
}
```

The deadline covers the entire startup, including parents. The exception
lists the singletons still building and their unfinished direct requests.
A child waiting for its parent may have no builds of its own yet. Timing out
leaves the builds running. A later `ready()` joins them. If a builder can
hang indefinitely, set a timeout on its I/O too, since disposal waits for
ongoing scoped and singleton builds.

At any time before disposal, `print(app.describe())` shows a snapshot.

```text
Component
  Database  singletonAsync  pending
  Settings  singletonAsync  pending  waiting for Database
  UserRepository  singleton  lazy
```

`app.describe().registrations` lists visible registrations, nearest first.
Each entry includes its type, qualifier, kind, state and outstanding async
requests. `depth` measures how many parents away the registration is.
`cacheDepth` tells you where the instance lives. A service registered in
the parent and scoped to the child has depth 1 and cache depth 0.
Snapshots contain no service instances. They show requests made so far,
including ones the builder started without awaiting.

## Disposal

`singleton`, `scoped`, `singletonAsync` and `scopedAsync` accept a `dispose` callback.
`component.dispose()` runs the callbacks of everything that component built,
most recent first, awaits each one, and keeps going if one fails.

```dart
r.singleton<Database>((c) => Database(), dispose: (db) => db.close());

await app.dispose();
```

Whoever creates a component disposes it. Disposing a parent does not dispose
its children.

## Testing

A component is immutable, so tests do not reset or re-register anything. Each
test builds its own component and replaces what it needs with `overrides`:

```dart
final fakes = Module((r) {
  r.value<Database>(FakeDatabase());
});

test('loads the user', () async {
  final app = Component([appModule], overrides: [fakes]);
  addTearDown(app.dispose);

  expect(app.resolve<UserRepository>().load(1), isNotNull);
});
```

An override has to replace something. A typo that would silently register a
second instance throws instead, and so do two modules that register the same
type.

`validate()` runs real builders and reports missing registrations, cycles
and builder failures together. Use a fresh component with fakes. A factory
may run more than once if other registrations also depend on it.

```dart
test('the dependency graph is complete', () async {
  final app = Component([appModule], overrides: [fakes]);
  addTearDown(app.dispose);

  final report = await app.withBound(Request('/'), (scope) => scope.validate());
  expect(report.skipped, isEmpty);
});
```

The report counts checked registrations and lists every `factoryWith`
skipped for lack of an argument. Each entry has `type`, `named` and
`argument`. Use `validate(strict: true)` to turn skips into validation
errors. Supply a sample with `withBound` or test the factory directly with
`resolveWith` when its result and argument share a type.

## Flutter

Vicodin has no Flutter dependency and needs no widgets. Create the component
before `runApp` and hand it to your app; create a child scope where a screen or
a flow begins and dispose it where it ends.

```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = Component([appModule]);
  await app.ready();
  runApp(MyApp(component: app));
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final scope = widget.component.bind<UserId>(widget.userId);
  late final viewModel = scope.resolve<ProfileViewModel>();

  @override
  void dispose() {
    scope.dispose();
    super.dispose();
  }
}
```

## The rest of the API

```dart
app.tryResolve<Clock>(); // null when nothing is registered
app.has<Clock>();        // whether a registration is visible
app<Clock>();            // same as app.resolve<Clock>()
```

Lookup failures throw a `ResolutionError`, which is a `StateError`, with a
`path` you can inspect. Direct lookups preserve exceptions thrown by builders.

To break a circular dependency, resolve one side lazily. A resolver can be
kept and used after the builder returned:

```dart
r.singleton<Menu>((c) => Menu(() => c.resolve<Router>()));
```

## Compared with get_it

[get_it](https://pub.dev/packages/get_it) is the most popular service locator
for Dart, with a larger feature set and ecosystem. Vicodin makes different
trade-offs:

| | vicodin | get_it |
| --- | --- | --- |
| Access | a component you pass around | `GetIt.instance` or `GetIt.asNewInstance()` |
| Registration | fixed when the component is created | at any time, in any order |
| Scopes | a tree of independent components | a stack that is pushed and popped |
| Runtime arguments | one typed argument or a bound value | up to two parameters |
| Tests | a new component with `overrides` | re-register, reset or push a scope |
| Tooling | `describe()`, validation reports, startup diagnostics | DevTools extension, `watch_it`, `injectable` |

Choose get_it if you want a global locator and its ecosystem. Choose vicodin if
you want a small container with explicit scopes and nothing global.

## Migrating from 1.x

| 1.x | 2.0 |
| --- | --- |
| `moduleOf((r) { ... })` | `Module((r) { ... })` |
| `componentOf(import: [m])` | `Component([m])` |
| `componentOf(parent: p, import: [m])` | `Component([m], parent: p)` |
| `component.resolve<T>()` | unchanged; `component<T>()` also works |
| `component.bind<T>(value)` | unchanged |
| `ResolveDelegate`, `RegistrarDelegate` | removed; use the function types directly |

Behaviour that changed:

- **Singletons belong to the component**, not to the module. Two components
  that import the same module no longer share instances.
- **A singleton resolves from the component that owns it.** If a singleton
  relied on a value bound in a child, register it with `scoped` instead.
- **Registrations cannot be nullable** and a builder cannot return `null`. Use
  `tryResolve` for optional dependencies.
- **Registering the same type twice throws.** Use `named` to keep both, or
  `overrides` to replace one.
- A missing registration throws `ResolutionError`, which is still a
  `StateError`.
