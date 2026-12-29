part of '../vicodin.dart';

/// Collects the registrations of a [Module].
///
/// Every registration is identified by its type `T` and an optional `named`
/// qualifier. A qualifier is any object with value equality, such as an enum
/// value, a [String] or a [Symbol].
///
/// Builders receive a [Resolver] to obtain their own dependencies:
///
/// ```dart
/// final module = Module((r) {
///   r.singleton<Database>((c) => Database());
///   r.factory<UserRepository>((c) => UserRepository(c()));
/// });
/// ```
abstract interface class Registrar {
  /// Registers an [instance] that already exists.
  ///
  /// The container does not own the instance and never disposes it.
  void value<T extends Object>(T instance, {Object? named});

  /// Registers a builder that runs on every request.
  ///
  /// The builder resolves its dependencies from the component that made the
  /// request, so it sees everything that component can see, including values
  /// added with [Resolver.bind] in a child. The caller owns the result.
  void factory<T extends Object>(
    T Function(Resolver c) create, {
    Object? named,
  });

  /// Registers a builder that runs on every request and takes an argument of
  /// type `A`, supplied with [Resolver.resolveWith].
  ///
  /// Use a record to pass several values:
  ///
  /// ```dart
  /// typedef EditorArgs = ({int id, bool draft});
  ///
  /// r.factoryWith<Editor, EditorArgs>(
  ///   (c, args) => Editor(c(), id: args.id, draft: args.draft),
  /// );
  /// ```
  ///
  /// While the argument is in play, other factories in the same resolution
  /// can also resolve `A`.
  void factoryWith<T extends Object, A extends Object>(
    T Function(Resolver c, A arg) create, {
    Object? named,
  });

  /// Registers a builder that runs once for every component that asks.
  ///
  /// The instance is cached by the component it was requested from and
  /// resolves its dependencies from that component. A child created with
  /// [Resolver.bind] or the [Component] constructor gets its own instance.
  ///
  /// [dispose] runs when that component is disposed.
  void scoped<T extends Object>(
    T Function(Resolver c) create, {
    Object? named,
    FutureOr<void> Function(T instance)? dispose,
  });

  /// Registers a builder that runs once, on first request.
  ///
  /// The instance is cached by the component that imports the module and is
  /// shared with all of its children. It resolves its dependencies from that
  /// component, so it cannot capture anything from a shorter-lived child.
  ///
  /// [dispose] runs when that component is disposed.
  void singleton<T extends Object>(
    T Function(Resolver c) create, {
    Object? named,
    FutureOr<void> Function(T instance)? dispose,
  });

  /// Registers a singleton that is built asynchronously.
  ///
  /// Await [Component.ready] once at startup, after which the instance is
  /// available synchronously through [Resolver.resolve]. Before that, use
  /// [Resolver.resolveAsync].
  ///
  /// ```dart
  /// r.singletonAsync<Settings>((c) async {
  ///   return Settings.load(await c.resolveAsync<Database>());
  /// });
  /// ```
  ///
  /// A builder that fails is run again on the next request.
  ///
  /// Dependencies that are themselves async singletons are awaited with
  /// [Resolver.resolveAsync] on the resolver the builder receives. A circular
  /// dependency is then reported as an error instead of waiting forever.
  void singletonAsync<T extends Object>(
    Future<T> Function(Resolver c) create, {
    Object? named,
    FutureOr<void> Function(T instance)? dispose,
  });
}

/// Asynchronous factories and scoped builders for the registrar of a [Module].
///
/// These are extensions so existing implementations of [Registrar] continue
/// to work without implementing new methods.
extension AsyncRegistrations on Registrar {
  /// Builds a fresh instance on each [Resolver.resolveAsync] call.
  ///
  /// The builder sees the requesting component's bindings. The caller owns
  /// each result. A synchronous lookup always throws a [ResolutionError].
  void factoryAsync<T extends Object>(
    Future<T> Function(Resolver c) create, {
    Object? named,
  }) => _addAsync(_AsyncFactory<T>((T, named), create));

  /// Builds a fresh instance asynchronously with a typed argument.
  ///
  /// Use [AsyncResolution.resolveWithAsync] to pass the argument without
  /// creating a new scope, or bind an `A` for [Resolver.resolveAsync].
  /// The caller owns the result. [Component.ready] leaves factories lazy.
  void factoryWithAsync<T extends Object, A extends Object>(
    Future<T> Function(Resolver c, A arg) create, {
    Object? named,
  }) {
    _checkArgument<T, A>(named, 'factoryWithAsync');
    _addAsync(
      _AsyncFactory<T>(
        (T, named),
        (c) async => create(c, await c.resolveAsync<A>()),
        arg: A,
      ),
    );
  }

  /// Builds one instance per requesting component on first [Resolver.resolveAsync].
  ///
  /// Concurrent lookups in that scope share a build. After success, synchronous
  /// lookups return the cached instance. A failed build can be retried.
  /// [Component.ready] leaves these registrations lazy. The scope awaits
  /// any build in progress before running [dispose].
  void scopedAsync<T extends Object>(
    Future<T> Function(Resolver c) create, {
    Object? named,
    FutureOr<void> Function(T instance)? dispose,
  }) => _addAsync(_AsyncScoped<T>((T, named), create, dispose));

  void _addAsync(_Async<Object> binding) {
    final registrar = this;
    if (registrar is! _ModuleRegistrar) {
      throw UnsupportedError('Async registrations require a Module registrar.');
    }
    registrar.add(binding);
  }
}
