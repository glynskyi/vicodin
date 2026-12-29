part of '../vicodin.dart';

/// Looks up dependencies.
///
/// A [Component] is a resolver, and every builder registered in a [Module]
/// receives one to obtain its own dependencies. Lookups are identified by the
/// type `T` and an optional `named` qualifier, and search the component and
/// then its parents.
///
/// A resolver handed to a builder remembers how it was reached, which is how
/// circular dependencies are detected and why errors can show the full
/// resolution path. Inside a builder, always resolve through that resolver
/// and not through the component itself.
///
/// The resolver can be kept and used after the builder returned, for example
/// to build something lazily:
///
/// ```dart
/// r.singleton<Lazy>((c) => Lazy(() => c.resolve<Heavy>()));
/// ```
abstract interface class Resolver {
  /// Returns the dependency registered for `T`.
  ///
  /// Throws a [ResolutionError] if nothing is registered, if the dependencies
  /// form a cycle, or if `T` needs an asynchronous build. Use [resolveAsync]
  /// for async factories and for the first lookup of an async scoped instance.
  T resolve<T extends Object>({Object? named});

  /// Same as [resolve], so that a resolver can be called like a function.
  ///
  /// The type is usually inferred from where the result is used:
  ///
  /// ```dart
  /// r.factory<UserRepository>((c) => UserRepository(c(), c()));
  /// ```
  T call<T extends Object>({Object? named});

  /// Returns the dependency registered for `T`, or `null` if there is none.
  ///
  /// Only a missing registration yields `null`. A registration that exists
  /// but fails to build throws, exactly as [resolve] does.
  T? tryResolve<T extends Object>({Object? named});

  /// Whether a registration for `T` is visible from here.
  bool has<T extends Object>({Object? named});

  /// Resolves `T`, making [arg] available as a dependency of type `A` while
  /// it is being built.
  ///
  /// This is how builders registered with [Registrar.factoryWith] receive
  /// their argument:
  ///
  /// ```dart
  /// final editor = c.resolveWith<Editor, EditorArgs>((id: 7, draft: true));
  /// ```
  ///
  /// The argument is visible to factories only. Scoped instances and
  /// singletons keep resolving from the component that caches them.
  T resolveWith<T extends Object, A extends Object>(A arg, {Object? named});

  /// Returns every visible registration of exactly `T`, under any qualifier.
  ///
  /// Registrations of the nearest component come first, in the order they
  /// were registered. A registration that is shadowed by a nearer one with
  /// the same qualifier is left out, and so is a parameterized factory
  /// while its argument is not available.
  ///
  /// Throws before invoking builders if a match requires an async lookup.
  /// Use [AsyncResolution.resolveAllAsync] for mixed groups. A synchronous
  /// builder can still fail after earlier builders have run.
  List<T> resolveAll<T extends Object>();

  /// Returns the dependency registered for `T`, awaiting asynchronous builders.
  ///
  /// Works for every kind of registration. Errors are reported through the
  /// returned future.
  ///
  /// Inside an async builder every call counts as a dependency, whether
  /// or not the result is awaited. Cycles throw a [ResolutionError].
  Future<T> resolveAsync<T extends Object>({Object? named});

  /// Returns a child component in which [value] is registered for `T`.
  ///
  /// This is the way to hand a runtime value, such as the current request or
  /// user, to everything that is built below. Factories and scoped
  /// registrations declared in a parent see the value when they are resolved
  /// from the child:
  ///
  /// ```dart
  /// final request = app.bind<Request>(incoming);
  /// final handler = request.resolve<Handler>();
  /// ```
  ///
  /// Prefer a type of your own or a record over a bare [String] or [int],
  /// which would also satisfy every other request for that type.
  Component bind<T extends Object>(T value, {Object? named});
}

/// Async lookups on a [Component] or the resolver supplied to a builder.
///
/// Forwarding arguments and enumerating matches need access to Vicodin's
/// registrations. Those two methods throw [UnsupportedError] for third-party
/// implementations of [Resolver].
extension AsyncResolution on Resolver {
  // Keep the public Resolver interface implementable by existing clients.
  (Component, _Frame?) get _context => switch (this) {
    final Component c => (c, c._via),
    final _Frame frame => (frame.component, frame.active),
    _ => throw UnsupportedError('This lookup requires a Vicodin resolver.'),
  };

  /// Resolves `T` asynchronously, returning null only if it is unregistered.
  ///
  /// Failures inside the builder (including missing dependencies) propagate.
  Future<T?> tryResolveAsync<T extends Object>({Object? named}) async {
    if (!has<T>(named: named)) return null;
    return resolveAsync<T>(named: named);
  }

  /// Resolves `T` with [arg] available to factories across awaits.
  ///
  /// The requesting scope keeps its cached instances. A parameterized
  /// target must declare exactly `A`. Other factories can forward the
  /// argument to nested factories. See [AsyncRegistrations.factoryWithAsync].
  Future<T> resolveWithAsync<T extends Object, A extends Object>(
    A arg, {
    Object? named,
  }) async {
    final (component, via) = _context;
    return component._getWithAsync<T, A>(arg, named, via);
  }

  /// Resolves all matches concurrently in [Resolver.resolveAll] order.
  ///
  /// Waits for every result. If any build fails, throws a [ParallelWaitError]
  /// with successful values and [AsyncError]s at their original indices.
  /// The caller still owns factory results, including partial successes.
  Future<List<T>> resolveAllAsync<T extends Object>() async {
    final (component, via) = _context;
    final matches = component._matches<T>();
    return [
      for (final (binding, _) in matches)
        component._getAsync<T>(binding.key.$2, via),
    ].wait;
  }
}

/// Short-lived child components for a single operation.
extension BoundScope on Resolver {
  /// Runs [body] in a child created with [Resolver.bind] and awaits its disposal.
  ///
  /// The child owns its scoped services. The supplied [value] remains yours.
  /// Finish using any resources owned by the child before [body] completes.
  ///
  /// ```dart
  /// final result = await app.withBound(request, (scope) {
  ///   return scope.resolve<Handler>().handle();
  /// });
  /// ```
  ///
  /// A single failure is rethrown unchanged. If both [body] and cleanup
  /// fail, [ScopeError] preserves both failures.
  Future<R> withBound<T extends Object, R>(
    T value,
    FutureOr<R> Function(Component scope) body, {
    Object? named,
  }) async => bind<T>(value, named: named)._run(body);
}
