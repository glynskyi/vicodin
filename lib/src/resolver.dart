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
  /// form a cycle, or if `T` is an async singleton that is not ready yet.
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
  /// the same qualifier is left out, and so is one made with
  /// [Registrar.factoryWith] while its argument is not available.
  List<T> resolveAll<T extends Object>();

  /// Returns the dependency registered for `T`, waiting for it if it is an
  /// async singleton that is still being built.
  ///
  /// Works for every kind of registration. Errors are reported through the
  /// returned future.
  ///
  /// Inside the builder of an async singleton, every call counts as a
  /// dependency of that singleton, whether or not the result is awaited. Two
  /// async singletons that ask for each other are a circular dependency.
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
