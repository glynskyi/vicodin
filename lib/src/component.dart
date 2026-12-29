part of '../vicodin.dart';

/// How deeply builders may nest before the container assumes a runaway
/// recursion.
const _maxDepth = 256;

/// An immutable container built from [Module]s.
///
/// ```dart
/// final app = Component([appModule, networkModule]);
/// final repository = app.resolve<UserRepository>();
/// ```
///
/// Components form a tree. A child sees everything its parents register and
/// may shadow it, while a parent never sees its children:
///
/// ```dart
/// final session = Component([sessionModule], parent: app);
/// final request = session.bind<Request>(incoming);
/// ```
///
/// A component cannot be changed after it is created. To replace
/// registrations in a test, build another component with `overrides`.
///
/// Call [dispose] on every component that may have created instances
/// registered with a `dispose` callback. Disposing a parent does not dispose
/// its children.
final class Component implements Resolver {
  /// Creates a component that imports [modules].
  ///
  /// With a `parent`, lookups that this component cannot answer continue
  /// there.
  ///
  /// Throws an [ArgumentError] if two imported modules register the same type
  /// and qualifier. Replacing a registration has to be explicit: every
  /// registration in [overrides] takes the place of an imported one, and
  /// throws an [ArgumentError] if there is nothing to replace.
  ///
  /// ```dart
  /// final app = Component([appModule], overrides: [fakesModule]);
  /// ```
  Component(
    List<Module> modules, {
    this._parent,
    List<Module> overrides = const [],
  }) : _bindings = _compose(modules, overrides),
       _origin = _parent?._via,
       _overlay = false;

  Component._child(
    Component this._parent,
    _Binding<Object> binding,
    this._origin, {
    this._overlay = false,
  }) : _bindings = {binding.key: binding};

  final Component? _parent;
  final Map<_Key, _Binding<Object>> _bindings;

  /// The resolution in which this component was created, if any.
  final _Frame? _origin;

  /// Whether this component only carries a `resolveWith` argument. Such a
  /// component is not a scope: it never caches anything.
  final bool _overlay;

  final Map<_Binding<Object>, Object> _instances = Map.identity();
  final Map<_Binding<Object>, _Pending<Object>> _pending = Map.identity();

  /// The singletons and scoped instances this component is building now.
  final Set<_Binding<Object>> _building = Set.identity();
  final List<(_Binding<Object>, Object)> _disposables = [];
  DisposalPhase _phase = DisposalPhase.open;
  bool get _disposed => _phase != DisposalPhase.open;
  Future<void>? _disposal;

  static Map<_Key, _Binding<Object>> _compose(
    List<Module> modules,
    List<Module> overrides,
  ) {
    final bindings = <_Key, _Binding<Object>>{};
    for (final module in modules) {
      for (final binding in module._bindings.values) {
        if (bindings.containsKey(binding.key)) {
          throw ArgumentError(
            '${_label(binding.key)} is registered by more than one imported '
            'module. To replace a registration, pass the replacement in '
            'overrides.',
          );
        }
        bindings[binding.key] = binding;
      }
    }
    final replaced = <_Key>{};
    for (final module in overrides) {
      for (final binding in module._bindings.values) {
        if (!bindings.containsKey(binding.key)) {
          throw ArgumentError(
            'The override for ${_label(binding.key)} replaces nothing: no '
            'imported module registers it.',
          );
        }
        if (!replaced.add(binding.key)) {
          throw ArgumentError(
            '${_label(binding.key)} is overridden more than once.',
          );
        }
        bindings[binding.key] = binding;
      }
    }
    return bindings;
  }

  _Frame? get _via => _origin?.active;

  /// The component that caches what is requested from this one.
  Component get _scope => _overlay ? _parent!._scope : this;

  @override
  T resolve<T extends Object>({Object? named}) => _get<T>(named, _via);

  @override
  T call<T extends Object>({Object? named}) => _get<T>(named, _via);

  @override
  T? tryResolve<T extends Object>({Object? named}) => _tryGet<T>(named, _via);

  @override
  bool has<T extends Object>({Object? named}) => _find(_key<T>(named)) != null;

  @override
  T resolveWith<T extends Object, A extends Object>(A arg, {Object? named}) =>
      _getWith<T, A>(arg, named, _via);

  @override
  List<T> resolveAll<T extends Object>() => _getAll<T>(_via);

  @override
  Future<T> resolveAsync<T extends Object>({Object? named}) =>
      _getAsync<T>(named, _via);

  @override
  Component bind<T extends Object>(T value, {Object? named}) =>
      _bind<T>(value, named, _via);

  /// Runs [body] in a fresh child and awaits its disposal, even on failure.
  ///
  /// The child sees this component's registrations and can import its own
  /// [modules]. As in the [Component] constructor, [overrides] replace
  /// registrations in those modules. For one value, use [BoundScope.withBound].
  ///
  /// A single failure is rethrown unchanged. If both [body] and cleanup
  /// fail, [ScopeError] preserves both failures.
  Future<R> withScope<R>(
    FutureOr<R> Function(Component scope) body, {
    List<Module> modules = const [],
    List<Module> overrides = const [],
  }) async {
    _checkOpen();
    return Component(modules, parent: this, overrides: overrides)._run(body);
  }

  Future<R> _run<R>(FutureOr<R> Function(Component scope) body) async {
    final R result;
    try {
      result = await body(this);
    } catch (error, stack) {
      try {
        await dispose();
      } on DisposalError catch (cleanup) {
        // The callback may have explicitly awaited this same disposal.
        if (identical(error, cleanup)) rethrow;
        throw ScopeError._(error, stack, cleanup);
      }
      rethrow;
    }
    await dispose();
    return result;
  }

  void _checkOpen() {
    if (_disposed) {
      throw ResolutionError._('The component has been disposed.');
    }
  }

  /// Takes a read-only snapshot of the visible registrations, nearest first.
  ///
  /// Does not run builders, inspect service values or retain child components.
  /// Print the result for a summary or inspect [ComponentDescription.registrations].
  ComponentDescription describe() => ComponentDescription._([
    for (final (binding, owner, depth) in _visible())
      _describe(binding, owner, depth),
  ]);

  RegistrationInfo _describe(
    _Binding<Object> binding,
    Component owner,
    int depth,
  ) {
    final (cache, cacheDepth) = switch (binding) {
      _Singleton() || _AsyncSingleton() => (owner, depth),
      _Scoped() || _AsyncScoped() => (_scope, 0),
      _ => (null, null),
    };
    final pending = cache?._pending[binding];
    final state = switch (cache) {
      null when binding is _Value => RegistrationState.ready,
      null => RegistrationState.transient,
      _ when pending != null || cache._building.contains(binding) =>
        RegistrationState.pending,
      _ when cache._instances.containsKey(binding) => RegistrationState.ready,
      _ => RegistrationState.lazy,
    };
    return RegistrationInfo._(binding, depth, cacheDepth, state, pending);
  }

  // ready() starts even shadowed singletons in ancestors. A child waiting
  // for its parent has no builds of its own to report yet.
  Iterable<RegistrationInfo> _pendingStartup() sync* {
    var depth = 0;
    for (Component? c = this; c != null; c = c._parent) {
      for (final binding in c._pending.keys) {
        if (binding is _AsyncSingleton<Object>) {
          yield _describe(binding, c, depth);
        }
      }
      depth++;
    }
  }

  /// Builds every async singleton registered in this component and its
  /// parents, and completes when all of them are available.
  ///
  /// Await it once at startup. Afterwards [resolve] returns async singletons
  /// synchronously:
  ///
  /// ```dart
  /// final app = Component([appModule]);
  /// await app.ready();
  /// final settings = app.resolve<Settings>();
  /// ```
  ///
  /// Parents come first. The singletons of one component are started
  /// together and may depend on each other through [resolveAsync]. If any of
  /// them fails, the future completes with the first error once all have
  /// settled. Calling it again builds only what is still missing.
  ///
  /// [timeout] limits the wait across all components. A [ReadyTimeoutException]
  /// lists pending singletons, their unfinished dependencies and failures
  /// already observed by this call. Builds keep running and a later call
  /// can join them. Async scoped services and factories stay lazy.
  Future<void> ready({Duration? timeout}) async {
    _checkOpen();
    final failures = <ReadyFailure>[];
    final startup = _warmUp(_via, (binding, depth, error, stack) {
      failures.add(ReadyFailure._(binding.key, depth, error, stack));
    });
    if (timeout == null) {
      await startup;
    } else {
      await startup.timeout(
        timeout,
        onTimeout: () =>
            throw ReadyTimeoutException._(timeout, _pendingStartup(), failures),
      );
    }
    if (failures.isNotEmpty) {
      final first = failures.first;
      Error.throwWithStackTrace(first.error, first.stackTrace);
    }
  }

  /// Builds the async singletons of this component and its parents: parents
  /// first, those of one component together. Reports every failure to
  /// [onError] and completes when all builds have settled.
  Future<void> _warmUp(
    _Frame? via,
    void Function(_Binding<Object>, int, Object, StackTrace) onError, [
    int depth = 0,
  ]) async {
    await _parent?._warmUp(via, onError, depth + 1);
    final path = via?.active;
    await Future.wait([
      for (final binding in _bindings.values)
        if (binding is _AsyncSingleton<Object> &&
            !_instances.containsKey(binding))
          Future.sync(() => _launch(binding, path, this)).then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) =>
                onError(binding, depth, error, stackTrace),
          ),
    ]);
  }

  /// Exercises the visible registrations and reports all failures together.
  ///
  /// Meant for a unit test, so that a missing registration or a circular
  /// dependency is found before the app runs:
  ///
  /// ```dart
  /// test('the dependency graph is complete', () async {
  ///   final app = Component([appModule], overrides: [fakesModule]);
  ///   addTearDown(app.dispose);
  ///   await app.validate();
  /// });
  /// ```
  ///
  /// Async singletons are built first, as in [ready], then async scoped
  /// instances and the remaining registrations. Builders really run and
  /// a factory may run several times as a dependency of other services.
  /// Use a fresh component and replace external resources with fakes.
  ///
  /// [ValidationReport.skipped] lists synchronous and asynchronous
  /// parameterized factories missing an argument. Set [strict] to treat
  /// skips as failures or supply a sample with [BoundScope.withBound].
  ///
  /// Throws a [ResolutionError] that lists every registration that failed.
  Future<ValidationReport> validate({bool strict = false}) async {
    final visible = [for (final (binding, _, _) in _visible()) binding];
    final failures = <String>[];
    final skipped = <SkippedRegistration>[];
    void failed(_Binding<Object> binding, Object error) {
      final lines = '$error'.split('\n').join('\n    ');
      failures.add('  - ${_label(binding.key)}: $lines');
    }

    await _warmUp(_via, (binding, _, error, _) => failed(binding, error));
    // Warm up scoped services before a synchronous consumer looks them up.
    final checks = [
      ...visible.whereType<_AsyncScoped<Object>>(),
      for (final binding in visible)
        if (binding is! _AsyncScoped && binding is! _AsyncSingleton) binding,
    ];
    for (final binding in checks) {
      try {
        // The snapshot predates warm-up. Check the path to the owner again
        // in case this component or an ancestor was disposed while waiting.
        final (_, owner) = _find(binding.key)!;
        if (_lacksArgument(binding)) {
          skipped.add(SkippedRegistration._(binding.key, binding.argument!));
        } else if (binding is _Async<Object>) {
          final target = _asyncTarget(binding, owner);
          if (!target._instances.containsKey(binding)) {
            await target._launch(binding, _via, this);
          }
        } else {
          _obtain(binding, owner, _via);
        }
      } catch (error) {
        failed(binding, error);
      }
    }
    if (failures.isNotEmpty || (strict && skipped.isNotEmpty)) {
      throw ResolutionError._(
        [
          'The component is not valid:',
          ...failures,
          for (final item in skipped) '  - Skipped $item',
        ].join('\n'),
      );
    }
    return ValidationReport._(visible.length - skipped.length, skipped);
  }

  /// A snapshot of this component's cleanup, available even during disposal.
  ///
  /// Unlike [describe], this only inspects work owned by this component.
  /// Reading it never starts disposal.
  DisposalProgress get disposalProgress => DisposalProgress._(
    _phase,
    _pending.keys.map((binding) => binding.key),
    _disposables.reversed.map((entry) => entry.$1.key),
  );

  /// Releases everything this component has cached.
  ///
  /// Runs the `dispose` callbacks of the singletons and scoped instances
  /// built by this component, most recently built first, and waits for each
  /// one. In-flight singleton and scoped builds are awaited and disposed too.
  /// The caller owns factory results and must finish using them first.
  ///
  /// A failing callback does not stop the others. If any failed, the future
  /// completes with a [DisposalError] after all of them ran.
  ///
  /// Afterwards the component, and every child that needs it, throws a
  /// [ResolutionError] on use. Children are not disposed by this call.
  /// Calls without a [timeout] return the same future.
  ///
  /// [timeout] limits only this caller's wait. A [DisposalTimeoutException]
  /// describes the work still in progress. Cleanup continues in order.
  /// Call `dispose()` again to await completion and observe any late failures.
  ///
  /// Do not await it from a `dispose` callback or an async builder of the same
  /// component: it waits for those to finish, so neither would ever complete.
  Future<void> dispose({Duration? timeout}) {
    final disposal = _disposal ??= _dispose();
    if (timeout == null) return disposal;
    return disposal.timeout(
      timeout,
      onTimeout: () =>
          throw DisposalTimeoutException._(timeout, disposalProgress),
    );
  }

  Future<void> _dispose() async {
    _phase = DisposalPhase.waitingForBuilds;
    await Future.wait([
      for (final pending in _pending.values)
        pending.future.then<void>((_) {}, onError: (Object _) {}),
    ]);
    _phase = DisposalPhase.disposing;
    final errors = <({Object error, StackTrace stackTrace})>[];
    while (_disposables.isNotEmpty) {
      final (binding, instance) = _disposables.last;
      try {
        await binding.disposeOf(instance);
      } catch (error, stackTrace) {
        errors.add((error: error, stackTrace: stackTrace));
      }
      _disposables.removeLast();
    }
    _instances.clear();
    _phase = DisposalPhase.disposed;
    if (errors.isNotEmpty) throw DisposalError._(errors);
  }

  T _get<T extends Object>(Object? named, _Frame? via) {
    final key = _key<T>(named);
    final (binding, owner) = _find(key) ?? (throw _missing(key, via));
    return _obtain(binding, owner, via) as T;
  }

  T? _tryGet<T extends Object>(Object? named, _Frame? via) {
    final found = _find(_key<T>(named));
    return found == null ? null : _obtain(found.$1, found.$2, via) as T;
  }

  Component _withArgument<A extends Object>(A arg, _Frame? via) =>
      Component._child(this, _Value<A>(_key<A>(null), arg), via, overlay: true);

  T _getWith<T extends Object, A extends Object>(
    A arg,
    Object? named,
    _Frame? via,
  ) {
    final overlay = _withArgument<A>(arg, via);
    // For factories taking their own result type, the argument would hide
    // the factory (or the error that an asynchronous lookup is required).
    if (T == A && named == null) {
      final target = _scope._find(_key<T>(null));
      if (target case (final binding, final owner)
          when binding.argument == A || binding is _AsyncFactory) {
        return overlay._obtain(binding, owner, via) as T;
      }
    }
    return overlay._get<T>(named, via);
  }

  FutureOr<T> _getWithAsync<T extends Object, A extends Object>(
    A arg,
    Object? named,
    _Frame? via,
  ) {
    // Choose the target before introducing the argument. A T argument must
    // not substitute for the target, even inside another parameterized call.
    final key = _key<T>(named);
    final source = T == A && named == null ? _scope : this;
    final (binding, owner) = source._find(key) ?? (throw _missing(key, via));
    final expected = binding.argument;
    if (expected != null && expected != A) {
      throw _failure(
        '${_label(key)} takes an argument of type $expected, got $A.',
        key,
        via,
        'Use resolveWithAsync<$T, $expected>(...).',
      );
    }
    return _withArgument<A>(arg, via)._obtainAsync<T>(binding, owner, via);
  }

  List<(_Binding<Object>, Component)> _matches<T extends Object>() {
    _key<T>(null);
    return [
      for (final (binding, owner, _) in _visible())
        if (binding.key.$1 == T && !_lacksArgument(binding)) (binding, owner),
    ];
  }

  List<T> _getAll<T extends Object>(_Frame? via) {
    final matches = _matches<T>();
    // Reading an async registration synchronously only checks the cache.
    // Do this first so a known async requirement cannot strand factory results.
    for (final (binding, owner) in matches) {
      if (binding is _Async<Object>) _obtain(binding, owner, via);
    }
    return [for (final (binding, _) in matches) _get<T>(binding.key.$2, via)];
  }

  Future<T> _getAsync<T extends Object>(Object? named, _Frame? via) =>
      Future<T>.sync(() {
        final key = _key<T>(named);
        final (binding, owner) = _find(key) ?? (throw _missing(key, via));
        return _obtainAsync<T>(binding, owner, via);
      });

  FutureOr<T> _obtainAsync<T extends Object>(
    _Binding<Object> binding,
    Component owner,
    _Frame? via,
  ) {
    if (binding is! _Async<Object>) return _obtain(binding, owner, via) as T;
    final target = _asyncTarget(binding, owner);
    final instance = target._instances[binding];
    return instance != null
        ? instance as T
        : target._launch(binding, via, this) as Future<T>;
  }

  Component _asyncTarget(_Async<Object> binding, Component owner) =>
      switch (binding) {
        _AsyncSingleton() => owner,
        _AsyncScoped() => _scope,
        _AsyncFactory() => this,
      };

  Component _bind<T extends Object>(T value, Object? named, _Frame? via) {
    _checkOpen();
    return Component._child(this, _Value<T>(_key<T>(named), value), via);
  }

  static _Key _key<T extends Object>(Object? named) => T == Object
      ? throw ResolutionError._(
          'The type to resolve could not be inferred. Write it explicitly, '
          'for example resolve<MyService>().',
        )
      : (T, named);

  /// Finds the nearest registration for [key] and the component that holds
  /// it.
  (_Binding<Object>, Component)? _find(_Key key, {bool checked = true}) {
    for (Component? component = this; component != null;) {
      if (checked && component._disposed) {
        throw ResolutionError._(
          'Cannot resolve ${_label(key)}: the component has been disposed.',
        );
      }
      if (component._bindings[key] case final binding?) {
        return (binding, component);
      }
      component = component._parent;
    }
    return null;
  }

  /// Every registration visible from here, nearest first, without the ones
  /// that are shadowed.
  Iterable<(_Binding<Object>, Component, int)> _visible() sync* {
    final seen = <_Key>{};
    var depth = 0;
    for (Component? component = this; component != null;) {
      if (component._disposed) {
        throw ResolutionError._('The component has been disposed.');
      }
      for (final binding in component._bindings.values) {
        if (seen.add(binding.key)) yield (binding, component, depth);
      }
      component = component._parent;
      depth++;
    }
  }

  /// Returns an instance of [binding], which was found in [owner] while
  /// looking from this component.
  Object _obtain(_Binding<Object> binding, Component owner, _Frame? via) =>
      switch (binding) {
        _Value(:final value) => value,
        _Factory() => _build(binding, via, this),
        _Scoped() => _scope._cached(binding, via, this),
        _Singleton() => owner._cached(binding, via, this),
        _AsyncFactory(:final arg) => throw _failure(
          '${_label(binding.key)} is an async factory.',
          binding.key,
          via,
          arg == null
              ? 'Use resolveAsync() on every request.'
              : 'Use resolveWithAsync<${binding.key.$1}, $arg>(...).',
        ),
        _AsyncScoped() =>
          _scope._instances[binding] ??
              (throw _failure(
                '${_label(binding.key)} is not ready in this scope.',
                binding.key,
                via,
                'Await resolveAsync() in this scope first.',
              )),
        _AsyncSingleton() =>
          owner._instances[binding] ??
              (throw _failure(
                '${_label(binding.key)} is an async singleton that is not '
                    'ready yet.',
                binding.key,
                via,
                'Await ready() on the component first, or use resolveAsync().',
              )),
      };

  /// Returns the instance of [binding] that this component caches, building
  /// it on first use.
  ///
  /// A build that asks for its own result is a cycle however it got here,
  /// including through a resolver that was kept or the component itself.
  Object _cached(_Sync<Object> binding, _Frame? via, Component requester) {
    if (_instances[binding] case final instance?) return instance;
    if (!_building.add(binding)) throw _cycle(binding.key, via);
    try {
      return _keep(binding, _build(binding, via, requester));
    } finally {
      _building.remove(binding);
    }
  }

  /// Whether a parameterized factory lacks its required argument.
  bool _lacksArgument(_Binding<Object> binding) {
    final arg = binding.argument;
    if (arg == null) return false;
    final source = _find((arg, null))?.$1;
    // Another factory that itself needs the same argument cannot supply it.
    return source == null || source.argument == arg;
  }

  Object _keep(_Binding<Object> binding, Object instance) {
    _instances[binding] = instance;
    if (binding.disposable) _disposables.add((binding, instance));
    return instance;
  }

  /// Runs the builder of [binding], which resolves from this component.
  Object _build(_Sync<Object> binding, _Frame? via, Component requester) {
    final frame = _enter(binding, via, requester);
    try {
      return binding.create(frame);
    } finally {
      frame.finish();
    }
  }

  _Frame _enter(_Binding<Object> binding, _Frame? via, Component requester) {
    for (var frame = via; frame != null; frame = frame.parent) {
      if (!frame.done &&
          identical(frame.binding, binding) &&
          identical(frame.component, this)) {
        throw _cycle(binding.key, via);
      }
    }
    if (via != null && via.depth >= _maxDepth) {
      throw _failure(
        'Resolution is more than $_maxDepth levels deep.',
        binding.key,
        via,
        'This usually means a builder keeps resolving itself through bind() '
            'or resolveWith().',
      );
    }
    final entered = _Frame(this, binding, via, requester);
    // An unnamed factory with matching result and argument types cannot
    // provide its own argument, whether it is synchronous or asynchronous.
    if (binding.argument == binding.key.$1 &&
        binding.key.$2 == null &&
        _lacksArgument(binding)) {
      throw _missing(binding.key, entered);
    }
    return entered;
  }

  /// Cached registrations share one build. Each factory invocation gets
  /// its own frame and participates in the same cycle checks.
  Future<Object> _launch(
    _Async<Object> binding,
    _Frame? via,
    Component requester,
  ) {
    if (_disposed) {
      throw ResolutionError._(
        'Cannot resolve ${_label(binding.key)}: the component has been '
        'disposed.',
      );
    }
    final waiter = via?.pending;
    if (_pending[binding] case final running?) {
      if (waiter != null) {
        if (running.reaches(waiter)) throw _cycle(binding.key, via);
        waiter.waitsOn.add(running);
      }
      return running.future;
    }
    final frame = _enter(binding, via, requester);
    final pending = frame.pending = binding.pending();
    final cached = binding is! _AsyncFactory;
    if (cached) _pending[binding] = pending;
    waiter?.waitsOn.add(pending);
    pending.run(
      frame,
      onValue: (instance) {
        if (cached) _keep(binding, instance);
      },
      onSettled: () {
        frame.finish();
        pending.waitsOn.clear();
        if (cached) _pending.remove(binding);
      },
    );
    return pending.future;
  }

  static ResolutionError _cycle(_Key key, _Frame? via) => _failure(
    'Circular dependency on ${_label(key)}.',
    key,
    via,
    'Break the cycle by resolving one side lazily, for example by passing '
        '() => c.resolve<T>() instead of the instance.',
  );

  /// Reports that nothing is registered for [key], with the most specific hint
  /// that applies.
  ResolutionError _missing(_Key key, _Frame? via) => _failure(
    'No registration for ${_label(key)}.',
    key,
    via,
    _argumentHint(key, via) ??
        via?.chain.firstNotNullOfOrNull((frame) => _narrowedHint(key, frame)) ??
        _qualifierHint(key),
  );

  /// Applies when [key] is the argument of the factory being built.
  static String? _argumentHint(_Key key, _Frame? via) {
    final binding = via?.binding;
    if (binding == null || key.$2 != null || binding.argument != key.$1) {
      return null;
    }
    final method = binding is _AsyncFactory
        ? 'resolveWithAsync'
        : 'resolveWith';
    return '${_label(binding.key)} takes an argument. Resolve it with '
        '$method<${binding.key.$1}, ${binding.argument}>(...).';
  }

  /// Applies when [key] was visible to whoever asked for [frame], but not to
  /// the component that caches it.
  static String? _narrowedHint(_Key key, _Frame frame) {
    if (identical(frame.requester, frame.component) ||
        frame.requester._find(key, checked: false) == null) {
      return null;
    }
    final cached = _label(frame.binding.key);
    return '${_label(key)} is available where the resolution started, but '
        '$cached is cached by a component that cannot see it. Singletons and '
        'scoped instances resolve from the component that caches them: '
        'register $cached as a factory, or register ${_label(key)} further '
        'up.';
  }

  /// Applies when the type of [key] is registered under other qualifiers.
  String? _qualifierHint(_Key key) {
    final others = _visible().mapNotNull(
      (entry) => switch (entry.$1.key) {
        (final type, _) when type != key.$1 => null,
        (_, null) => 'without a name',
        (_, final named) => 'named $named',
      },
    );
    return others.isEmpty
        ? null
        : '${key.$1} is registered ${others.join(', ')}.';
  }
}

/// One builder invocation, and the [Resolver] that builder receives.
///
/// Frames link back to the resolution that caused them, which gives the
/// container the path for cycle detection and error messages without any
/// global or zone-local state.
final class _Frame implements Resolver {
  _Frame(this.component, this.binding, this.parent, this.requester)
    : depth = (parent?.depth ?? 0) + 1,
      pending = parent?.pending;

  /// The component this builder resolves from.
  final Component component;
  final _Binding<Object> binding;
  _Frame? parent;

  /// The component the request came from, before it was narrowed to the one
  /// that caches the instance.
  Component requester;
  final int depth;

  /// The async singleton this builder is part of, if any.
  _Pending<Object>? pending;

  /// Whether the builder has returned. A resolver that is used afterwards
  /// starts a new path.
  bool done = false;

  _Frame? get active => done ? null : this;

  /// This frame and the ones that caused it, innermost first.
  Iterable<_Frame> get chain sync* {
    for (_Frame? frame = this; frame != null; frame = frame.parent) {
      yield frame;
    }
  }

  /// Marks the builder as returned and lets go of the resolution that caused
  /// it, so that a resolver kept by a long-lived object does not keep a
  /// short-lived child component alive.
  void finish() {
    done = true;
    parent = null;
    requester = component;
    pending = null;
  }

  @override
  T resolve<T extends Object>({Object? named}) =>
      component._get<T>(named, active);

  @override
  T call<T extends Object>({Object? named}) => component._get<T>(named, active);

  @override
  T? tryResolve<T extends Object>({Object? named}) =>
      component._tryGet<T>(named, active);

  @override
  bool has<T extends Object>({Object? named}) => component.has<T>(named: named);

  @override
  T resolveWith<T extends Object, A extends Object>(A arg, {Object? named}) =>
      component._getWith<T, A>(arg, named, active);

  @override
  List<T> resolveAll<T extends Object>() => component._getAll<T>(active);

  @override
  Future<T> resolveAsync<T extends Object>({Object? named}) =>
      component._getAsync<T>(named, active);

  @override
  Component bind<T extends Object>(T value, {Object? named}) =>
      component._bind<T>(value, named, active);
}
