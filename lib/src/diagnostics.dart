part of '../vicodin.dart';

/// The registration method used for a dependency.
enum RegistrationKind {
  /// An externally owned instance.
  value,

  /// A fresh instance on each request.
  factory,

  /// A factory that takes an argument.
  factoryWith,

  /// An asynchronous factory. See [RegistrationInfo.argument] for its input.
  factoryAsync,

  /// One instance per requesting component.
  scoped,

  /// An asynchronously built instance per requesting component.
  scopedAsync,

  /// One instance for the component that imported the module.
  singleton,

  /// An asynchronous singleton that participates in [Component.ready].
  singletonAsync,
}

/// State of a registration at the time of [Component.describe].
enum RegistrationState {
  /// No cached instance or active build. This includes failed builds.
  lazy,

  /// An instance is being built for this cache.
  pending,

  /// An instance is available synchronously.
  ready,

  /// A factory creates an instance on every request and has no cache.
  transient,
}

/// A registration as seen from one component. Contains no service instances.
final class RegistrationInfo {
  RegistrationInfo._(
    _Binding<Object> binding,
    this.depth,
    this.cacheDepth,
    this.state,
    _Pending<Object>? pending,
  ) : type = binding.key.$1,
      named = binding.key.$2,
      argument = binding.argument,
      kind = switch (binding) {
        _Value() => RegistrationKind.value,
        _Factory(arg: Type()) => RegistrationKind.factoryWith,
        _Factory() => RegistrationKind.factory,
        _AsyncFactory() => RegistrationKind.factoryAsync,
        _Scoped() => RegistrationKind.scoped,
        _AsyncScoped() => RegistrationKind.scopedAsync,
        _Singleton() => RegistrationKind.singleton,
        _AsyncSingleton() => RegistrationKind.singletonAsync,
      },
      waitingFor = List.unmodifiable([
        if (pending != null)
          for (final dependency in pending.waitsOn)
            if (!dependency.done)
              (
                type: dependency.binding.key.$1,
                named: dependency.binding.key.$2,
              ),
      ]);

  /// The registered type.
  final Type type;

  /// The qualifier supplied at registration, if any.
  final Object? named;

  /// Required argument for a parameterized factory, or null.
  final Type? argument;

  /// How the registration builds an instance.
  final RegistrationKind kind;

  /// Whether this registration has a usable cached instance.
  final RegistrationState state;

  /// How many parents away the registration is. Zero means local.
  final int depth;

  /// Distance to the cache. Null for values and factories.
  final int? cacheDepth;

  /// Unfinished direct async requests from the current cached build.
  ///
  /// The resolver tracks requests even if the builder did not await them.
  final List<({Type type, Object? named})> waitingFor;

  @override
  String toString() {
    final dependencies = waitingFor.map((d) => _label((d.type, d.named)));
    return [
      _label((type, named)),
      if (kind == RegistrationKind.factoryAsync && argument != null)
        'factoryWithAsync'
      else
        kind.name,
      state.name,
      if (depth > 0) 'parent +$depth',
      if (cacheDepth != null && cacheDepth != depth) 'local cache',
      if (waitingFor.isNotEmpty) 'waiting for ${dependencies.join(', ')}',
    ].join('  ');
  }
}

/// A snapshot of [Component.describe]. Changes to the component do not update it.
final class ComponentDescription {
  ComponentDescription._(List<RegistrationInfo> entries)
    : registrations = List.unmodifiable(entries);

  /// Visible registrations in lookup order, excluding shadowed entries.
  final List<RegistrationInfo> registrations;

  @override
  String toString() =>
      ['Component', for (final r in registrations) '  $r'].join('\n');
}

/// A singleton failure observed before a [Component.ready] deadline.
final class ReadyFailure {
  ReadyFailure._(_Key key, this.depth, this.error, this.stackTrace)
    : type = key.$1,
      named = key.$2;

  /// The registered singleton type.
  final Type type;

  /// The qualifier supplied at registration, if any.
  final Object? named;

  /// How many parents away the registration is. Zero means local.
  final int depth;

  /// The original failure, which may contain sensitive application data.
  final Object error;

  /// The stack trace of [error].
  final StackTrace stackTrace;

  @override
  String toString() =>
      '${_label((type, named))}${depth > 0 ? '  parent +$depth' : ''}';
}

/// A time limit passed to [Component.ready] expired.
final class ReadyTimeoutException extends TimeoutException {
  factory ReadyTimeoutException._(
    Duration timeout,
    Iterable<RegistrationInfo> entries,
    List<ReadyFailure> failures,
  ) => ReadyTimeoutException._snapshot(
    timeout,
    List.unmodifiable(entries),
    List.unmodifiable(failures),
  );

  ReadyTimeoutException._snapshot(Duration timeout, this.pending, this.failures)
    : super(
        [
          'Component.ready() is still waiting:',
          for (final r in pending) '  $r',
          if (failures.isNotEmpty) 'Already failed:',
          for (final failure in failures) '  $failure',
        ].join('\n'),
        timeout,
      );

  /// In-flight startup builds, including those in parents, at the deadline.
  ///
  /// A child waiting to start after its parent has no builds in this list.
  final List<RegistrationInfo> pending;

  /// Singleton failures seen by this call, in completion order.
  ///
  /// Later completions and retries do not change this snapshot. Only the
  /// registration labels appear in the exception message.
  final List<ReadyFailure> failures;
}

/// The current stage of [Component.dispose].
enum DisposalPhase {
  /// The component is still accepting lookups.
  open,

  /// The component has stopped accepting lookups and is draining cached builds.
  waitingForBuilds,

  /// Cleanup callbacks are running one at a time.
  disposing,

  /// All callbacks have been attempted, even if some failed.
  disposed,
}

/// Read-only snapshot of the cleanup work owned by a single component.
final class DisposalProgress {
  DisposalProgress._(
    this.phase,
    Iterable<_Key> builds,
    Iterable<_Key> callbacks,
  ) : pendingBuilds = List.unmodifiable([
        for (final (type, named) in builds) (type: type, named: named),
      ]),
      remaining = List.unmodifiable([
        for (final (type, named) in callbacks) (type: type, named: named),
      ]);

  /// The phase when the snapshot was taken.
  final DisposalPhase phase;

  /// In-flight singleton and scoped builds that must settle before cleanup.
  final List<({Type type, Object? named})> pendingBuilds;

  /// Known callbacks in disposal order, including [current]. Pending builds
  /// may still add more callbacks before the first one runs.
  final List<({Type type, Object? named})> remaining;

  /// The registration whose cleanup is running, or null between phases.
  ({Type type, Object? named})? get current =>
      phase == DisposalPhase.disposing ? remaining.firstOrNull : null;

  @override
  String toString() => [
    phase.name,
    for (final r in pendingBuilds) '  building ${_label((r.type, r.named))}',
    if (current case final r?) '  closing ${_label((r.type, r.named))}',
    '  ${remaining.length} callback(s) remaining',
  ].join('\n');
}

/// A caller stopped waiting for [Component.dispose]. Cleanup continues.
final class DisposalTimeoutException extends TimeoutException {
  DisposalTimeoutException._(Duration timeout, this.progress)
    : super('Component.dispose() is still running: $progress', timeout);

  /// The work remaining at the deadline.
  final DisposalProgress progress;
}

/// Result of a successful [Component.validate] call.
final class ValidationReport {
  ValidationReport._(this.checked, List<SkippedRegistration> skipped)
    : skipped = List.unmodifiable(skipped);

  /// Number of visible registrations checked, excluding [skipped].
  final int checked;

  /// Factories that could not be exercised without sample arguments.
  final List<SkippedRegistration> skipped;

  @override
  String toString() => [
    'Checked $checked registration(s), skipped ${skipped.length}.',
    for (final item in skipped) '  $item',
  ].join('\n');
}

/// A synchronous or asynchronous factory that validation could not build.
final class SkippedRegistration {
  SkippedRegistration._(_Key key, this.argument)
    : type = key.$1,
      named = key.$2;

  /// The type produced by the factory.
  final Type type;

  /// The factory's qualifier, if any.
  final Object? named;

  /// The missing argument type. Supply a sample with [Resolver.bind].
  final Type argument;

  @override
  String toString() =>
      '${_label((type, named))} needs an argument of type $argument.';
}
