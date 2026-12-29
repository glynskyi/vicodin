part of '../vicodin.dart';

/// A registration is identified by its type and an optional qualifier.
typedef _Key = (Type, Object?);

String _label(_Key key) =>
    key.$2 == null ? '${key.$1}' : '${key.$1} (named: ${key.$2})';

void _checkArgument<T, A>(Object? named, String method) {
  if (A == Object) {
    throw ArgumentError(
      'The argument type of ${_label((T, named))} could not be inferred. '
      'Write it explicitly, for example r.$method<Editor, EditorArgs>(...).',
    );
  }
}

/// A reusable set of registrations.
///
/// A module only describes how objects are built. It holds no instances, so
/// the same module can be imported by any number of components, each of which
/// gets its own singletons.
///
/// ```dart
/// final appModule = Module((r) {
///   r.value<Config>(config);
///   r.singleton<Database>((c) => Database(c()), dispose: (db) => db.close());
///   r.factory<UserRepository>((c) => UserRepository(c()));
/// });
/// ```
final class Module {
  /// Creates a module from the registrations made in [register].
  ///
  /// [register] runs immediately. Registering the same type and qualifier
  /// twice throws an [ArgumentError].
  Module(void Function(Registrar r) register) {
    final registrar = _ModuleRegistrar(_bindings);
    register(registrar);
    registrar.open = false;
  }

  final Map<_Key, _Binding<Object>> _bindings = {};
}

final class _ModuleRegistrar(final Map<_Key, _Binding<Object>> bindings)
    implements Registrar {
  bool open = true;

  void add(_Binding<Object> binding) {
    if (!open) {
      throw StateError('A module cannot be changed after it was created.');
    }
    if (binding.key.$1 == Object) {
      throw ArgumentError(
        'The type to register could not be inferred. Write it explicitly, '
        'for example r.singleton<MyService>(...).',
      );
    }
    if (bindings.containsKey(binding.key)) {
      throw ArgumentError(
        '${_label(binding.key)} is registered twice in the same module.',
      );
    }
    bindings[binding.key] = binding;
  }

  @override
  void value<T extends Object>(T instance, {Object? named}) =>
      add(_Value<T>((T, named), instance));

  @override
  void factory<T extends Object>(
    T Function(Resolver c) create, {
    Object? named,
  }) => add(_Factory<T>((T, named), create));

  @override
  void factoryWith<T extends Object, A extends Object>(
    T Function(Resolver c, A arg) create, {
    Object? named,
  }) {
    _checkArgument<T, A>(named, 'factoryWith');
    add(_Factory<T>((T, named), (c) => create(c, c.resolve<A>()), arg: A));
  }

  @override
  void scoped<T extends Object>(
    T Function(Resolver c) create, {
    Object? named,
    FutureOr<void> Function(T instance)? dispose,
  }) => add(_Scoped<T>((T, named), create, dispose));

  @override
  void singleton<T extends Object>(
    T Function(Resolver c) create, {
    Object? named,
    FutureOr<void> Function(T instance)? dispose,
  }) => add(_Singleton<T>((T, named), create, dispose));

  @override
  void singletonAsync<T extends Object>(
    Future<T> Function(Resolver c) create, {
    Object? named,
    FutureOr<void> Function(T instance)? dispose,
  }) => add(_AsyncSingleton<T>((T, named), create, dispose));
}

/// How one registration is built, and how its instances are released.
sealed class _Binding<T extends Object>(
  final _Key key, [
  final FutureOr<void> Function(T instance)? _dispose,
]) {
  bool get disposable => _dispose != null;

  /// The argument required by a parameterized factory, if any.
  Type? get argument => switch (this) {
    _Factory(:final arg) || _AsyncFactory(:final arg) => arg,
    _ => null,
  };

  /// Calls the disposer from inside the class, where `T` is known exactly.
  FutureOr<void> disposeOf(Object instance) => _dispose?.call(instance as T);
}

final class _Value<T extends Object>(super.key, final T value)
    extends _Binding<T>;

/// A registration with a synchronous builder.
sealed class _Sync<T extends Object>(
  super.key,
  final T Function(Resolver c) create, [
  super._dispose,
]) extends _Binding<T>;

final class _Factory<T extends Object>(
  super.key,
  super.create, {

  /// The argument type of a registration made with `factoryWith`.
  final Type? arg,
}) extends _Sync<T>;

final class _Scoped<T extends Object>(super.key, super.create, [super._dispose])
    extends _Sync<T>;

final class _Singleton<T extends Object>(
  super.key,
  super.create, [
  super._dispose,
]) extends _Sync<T>;

sealed class _Async<T extends Object>(
  super.key,
  final Future<T> Function(Resolver c) create, [
  super._dispose,
]) extends _Binding<T> {
  /// Created here so that the future it exposes is a `Future<T>`.
  _Pending<T> pending() => _Pending<T>(this);
}

final class _AsyncSingleton<T extends Object>(
  super.key,
  super.create, [
  super._dispose,
]) extends _Async<T>;

final class _AsyncScoped<T extends Object>(
  super.key,
  super.create, [
  super._dispose,
]) extends _Async<T>;

final class _AsyncFactory<T extends Object>(
  super.key,
  super.create, {
  final Type? arg,
}) extends _Async<T>;

/// One asynchronous build, including any dependencies it is waiting on.
final class _Pending<T extends Object>(final _Async<T> binding) {
  final _completer = Completer<T>();

  /// The builds this one has asked for and may be waiting on.
  final Set<_Pending<Object>> waitsOn = Set.identity();

  Future<T> get future => _completer.future;
  bool get done => _completer.isCompleted;

  /// Whether this build waits, directly or not, on [other].
  bool reaches(_Pending<Object> other) {
    final seen = Set<_Pending<Object>>.identity();
    final queue = <_Pending<Object>>[this];
    while (queue.isNotEmpty) {
      final next = queue.removeLast();
      if (identical(next, other)) return true;
      if (seen.add(next)) queue.addAll(next.waitsOn);
    }
    return false;
  }

  void run(
    Resolver frame, {
    required void Function(Object instance) onValue,
    required void Function() onSettled,
  }) {
    Future<T>.sync(() => binding.create(frame)).then(
      (instance) {
        onSettled();
        onValue(instance);
        _completer.complete(instance);
      },
      onError: (Object error, StackTrace stackTrace) {
        onSettled();
        _completer.completeError(error, stackTrace);
      },
    );
  }
}
