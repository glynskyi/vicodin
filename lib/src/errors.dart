part of '../vicodin.dart';

/// Thrown when a dependency cannot be resolved.
///
/// The [message] says what went wrong and, when the failure happened while
/// building something else, shows how the container got there:
///
/// ```text
/// ResolutionError: No registration for Clock.
///   path: CheckoutPage -> CartService -> Clock
/// ```
///
/// It is a [StateError] because it always points at a mistake in how the
/// container was set up or used.
final class ResolutionError extends StateError {
  ResolutionError._(super.message, [this.path = const []]);

  /// The chain of dependencies that led to the failure, outermost first and
  /// ending with the one that could not be resolved.
  ///
  /// Empty when the failure is not about a single dependency.
  final List<({Type type, Object? named})> path;

  @override
  String toString() => 'ResolutionError: $message';
}

/// Thrown by [Component.dispose] when one or more `dispose` callbacks failed.
///
/// Every callback still runs; the failures are collected in [errors].
final class DisposalError extends Error {
  DisposalError._(this.errors);

  /// What each failed callback threw, in the order the callbacks ran.
  final List<({Object error, StackTrace stackTrace})> errors;

  @override
  String toString() => [
    'DisposalError: ${errors.length} dispose callback(s) failed.',
    for (final failure in errors) '  - ${failure.error}',
  ].join('\n');
}

/// Both a scope callback and its automatic cleanup failed.
///
/// [Component.withScope] and [BoundScope.withBound] only throw this error
/// when there are two failures to report.
final class ScopeError extends Error {
  ScopeError._(this.bodyError, this.bodyStackTrace, this.disposalError);

  /// The exception or error thrown by the callback.
  final Object bodyError;

  /// The original trace of [bodyError].
  final StackTrace bodyStackTrace;

  /// The failures reported by [Component.dispose].
  final DisposalError disposalError;

  @override
  String toString() => 'ScopeError: $bodyError\n$disposalError';
}

ResolutionError _failure(
  String headline,
  _Key key,
  _Frame? via, [
  String? hint,
]) {
  final path = [
    key,
    ...?via?.chain.map((frame) => frame.binding.key),
  ].reversed.toList();
  final shown = [
    if (path.length > _shownPath) '...',
    ...path.takeLast(_shownPath).map(_label),
  ];
  return ResolutionError._(
    [
      headline,
      if (path.length > 1) '  path: ${shown.join(' -> ')}',
      if (hint != null) '  hint: $hint',
    ].join('\n'),
    [for (final (type, named) in path) (type: type, named: named)],
  );
}

/// How many steps of a long resolution path a message spells out.
const _shownPath = 12;
