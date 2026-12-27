part of '../vicodin.dart';

/// The registration method used for a dependency.
enum RegistrationKind {
  /// An externally owned instance.
  value,

  /// A fresh instance on each request.
  factory,

  /// A factory that takes an argument.
  factoryWith,

  /// A fresh instance on each asynchronous request.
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

/// A time limit passed to [Component.ready] expired.
final class ReadyTimeoutException extends TimeoutException {
  factory ReadyTimeoutException._(
    Duration timeout,
    Iterable<RegistrationInfo> entries,
  ) {
    final pending = List<RegistrationInfo>.unmodifiable(entries);
    return ReadyTimeoutException._snapshot(timeout, pending);
  }

  ReadyTimeoutException._snapshot(Duration timeout, this.pending)
    : super(
        [
          'Component.ready() is still waiting:',
          for (final r in pending) '  $r',
        ].join('\n'),
        timeout,
      );

  /// In-flight startup builds, including those in parents, at the deadline.
  ///
  /// A child waiting to start after its parent has no builds in this list.
  final List<RegistrationInfo> pending;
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

/// A [Registrar.factoryWith] that validation could not build.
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
