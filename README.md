# Vicodin

[![pub](https://img.shields.io/pub/v/vicodin)](https://pub.dev/packages/vicodin)
[![pub points](https://img.shields.io/pub/points/vicodin)](https://pub.dev/packages/vicodin/score)
[![build](https://github.com/glynskyi/vicodin/actions/workflows/ci.yml/badge.svg)](https://github.com/glynskyi/vicodin/actions/workflows/ci.yml)
[![license](https://img.shields.io/badge/license-MIT-blue.svg)](https://opensource.org/licenses/MIT)

A lightweight **dependency injection (DI) container** for Dart and Flutter.
Give each request its own services, share a database across requests, and
let Vicodin release resources when a scope ends. No code generation or
reflection.

**[Try Vicodin in your browser](https://glynskyi.github.io/vicodin/)** ·
[API reference](https://pub.dev/documentation/vicodin/latest/) ·
[Flutter sample](https://github.com/glynskyi/vicodin/tree/master/example/flutter)

## Interactive examples

Each example runs Vicodin in your browser. Change the inputs, inspect the
output, then copy the complete program from **Dart code**.

| Try it | What to look for |
| --- | --- |
| [Graph validation](https://glynskyi.github.io/vicodin/#validation) | Follow the error path to a missing token store. Register it and run `validate()` again. |
| [Parallel requests](https://glynskyi.github.io/vicodin/#requests) | Fail one request and watch `withBound()` close both transactions independently. |
| [User sessions](https://glynskyi.github.io/vicodin/#sessions) | Switch users and follow the lifecycle of each profile's view model. |
| [Async startup](https://glynskyi.github.io/vicodin/#startup) | Change the `ready()` timeout to find the dependency holding up startup. |

## Install

```sh
dart pub add vicodin
```

Vicodin 2 requires Dart 3.14 or later. For Flutter apps, use `flutter pub add vicodin`.

## Quick start

Save this program as `bin/main.dart` and run `dart run bin/main.dart`.
The two lookups share a single database, so the program prints `true`.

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

## Why Vicodin

- **Hierarchical scopes.** Handle two requests at once. Each gets its own
  scoped services and shares the same app-level singletons. `withBound` and
  `withScope` await cleanup even when the operation fails.
- **Async startup.** Await shared services with `ready()`, set a deadline
  and see which dependencies failed or are still starting. Use `describe()`
  to inspect a component without running its builders.
- **Async factories.** Pass an argument with `resolveWithAsync` inside the
  current transaction. Load a group of plugins with `resolveAllAsync`.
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

## Lifetimes

| Registration | Built | Resolves its dependencies from | Disposed |
| --- | --- | --- | --- |
| `r.factory<T>` | on every request | the component that asked | by the caller |
| `r.factoryWith<T, A>` | on every request with an argument | the component that asked | by the caller |
| `r.factoryAsync<T>` | on every `resolveAsync` | the component that asked | by the caller |
| `r.factoryWithAsync<T, A>` | on every async request with an argument | the component that asked | by the caller |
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

[Run two parallel requests](https://glynskyi.github.io/vicodin/#requests)
or [read the complete Dart example](https://github.com/glynskyi/vicodin/blob/master/example/example.dart)
with async services and a typed argument.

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

### Async factories with arguments

Two receipts can use different IDs and the same scoped transaction.

```dart
r.factoryWithAsync<Receipt, int>((c, id) async {
  final tx = await c.resolveAsync<Transaction>();
  return tx.loadReceipt(id);
});

final (a, b) = await (
  request.resolveWithAsync<Receipt, int>(1),
  request.resolveWithAsync<Receipt, int>(2),
).wait;
```

`resolveWithAsync<T, A>` keeps the current scope. Nested factories can read
`A` even after an await. A parameterized target must declare exactly `A`.
This also works for synchronous factories. The older `resolveWith` lets the
builder look up its argument among all visible bindings, so an unrelated
type argument could leave a default value in use.

Use `withBound` when you want a new scope with a fresh transaction. Inside
it, `resolveAsync<Receipt>()` can read a bound `int` directly. Prefer
`factoryWithAsync<Receipt, int>` to `factoryWith<Future<Receipt>, int>`
for asynchronous work. Validation waits for the former. The latter is a
synchronous registration whose value happens to be a future.

### Passing a factory to a constructor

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

### Mixed groups and optional services

```dart
final plugins = await app.resolveAllAsync<Plugin>();
final analytics = await app.tryResolveAsync<Analytics>(named: 'metrics');
```

Both group lookups match the exact type and return the nearest registrations
first, in registration order. They skip shadowed entries and factories with
no available argument. An empty group returns an empty list.

`resolveAllAsync` starts the matches together and waits for all of them.
If any fail, catch `ParallelWaitError<List<Plugin?>, List<AsyncError?>>`
from `dart:async`. Its `values` and `errors` lists use the same positions as
the results. The caller still owns successful factory results. The scope
owns cached services.

`resolveAll` checks all direct matches for async requirements before
running any builders. A builder itself can still throw. `tryResolveAsync`
returns null only for an absent registration. Builder errors propagate.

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
  for (final failure in error.failures) {
    print('Failed to start $failure');
  }
  rethrow;
}
```

The deadline covers the entire startup, including parents. The exception
lists the singletons still building and their unfinished direct requests.
`failures` records errors observed by this call before its deadline. Each
entry has `type`, `named`, `depth`, `error` and `stackTrace`. The message
only includes registration labels. Retrying starts a fresh report.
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
For parameterized factories, `argument` gives the required type.
`factoryWithAsync` has kind `RegistrationKind.factoryAsync` and a non-null
`argument`. Snapshots contain no service instances. They show requests made so far,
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

To put a deadline on your own wait, pass `timeout`. The cleanup still runs
in order. The snapshot reports any unfinished cached builds, the active
callback and the remaining callbacks (including the active one).

```dart
try {
  await app.dispose(timeout: const Duration(seconds: 5));
} on DisposalTimeoutException catch (error) {
  print(error.progress);
  rethrow;
}
```

Read `app.disposalProgress` again to see what changed, even after lookups
have stopped. Another `await app.dispose()` waits for the same cleanup
and reports any late failures. `withBound` and `withScope` always wait for
the full cleanup, including builds that outlive a `ready()` timeout.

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

The report counts checked registrations and lists every `factoryWith` or
`factoryWithAsync` skipped for lack of an argument. Each entry has `type`,
`named` and `argument`. Use `validate(strict: true)` to turn skips into validation
errors. Supply a sample with `withBound` or test the factory directly with
`resolveWith` or `resolveWithAsync` when its result and argument share a type.

Graph validation covers the branches your builders actually execute. As in
`ready()`, async singletons in parents start even if a child shadows them.
Replace external services with `overrides` at their owner to avoid starting
the real services. Validation also warms async scoped registrations. Test
your first real request in a fresh scope to catch synchronous consumers
that rely on this warm-up.

## Flutter

Vicodin has no Flutter dependency. Create the component before `runApp` and
pass it to your app. Key a profile screen by its component and stable user ID
so Flutter replaces the state when either changes.

```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = Component([appModule]);
  await app.ready();
  runApp(MyApp(component: app));
}

Widget profile(Component component, int id) => ProfileScreen(
  key: ValueKey((component, id)),
  component: component,
  userId: UserId(id),
);

class _ProfileScreenState extends State<ProfileScreen> {
  late final scope = widget.component.bind<UserId>(widget.userId);
  late final viewModel = scope.resolve<ProfileViewModel>();

  @override
  Widget build(BuildContext context) => Text('Profile #${viewModel.user.id}');

  @override
  void dispose() {
    unawaited(scope.dispose().catchError((Object error, StackTrace stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    }));
    super.dispose();
  }
}
```

Import `dart:async` for `unawaited`. A new key resets the screen's local
state. Flutter can open the next profile while the old one is still closing.
For an exclusive resource, have its owner await disposal before opening the
next one. See the [Flutter example and widget tests](https://github.com/glynskyi/vicodin/tree/master/example/flutter).

## The rest of the API

Import `package:vicodin/vicodin.dart` to bring the `AsyncResolution` and
`AsyncRegistrations` extensions into scope. Argument and group lookups
use a Vicodin component or the resolver supplied to a builder.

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

## Support

If Vicodin helped you catch a bug or simplify your app,
[a like on pub.dev](https://pub.dev/packages/vicodin) helps other developers find it.
For bugs and feature requests, [open an issue](https://github.com/glynskyi/vicodin/issues).
