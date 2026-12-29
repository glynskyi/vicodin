/// A simple, lightweight dependency injection container in pure Dart.
///
/// Describe how objects are built in a [Module], compose modules into an
/// immutable [Component], and ask the component for what you need:
///
/// ```dart
/// final appModule = Module((r) {
///   r.singleton<Database>((c) => Database(), dispose: (db) => db.close());
///   r.factory<UserRepository>((c) => UserRepository(c()));
/// });
///
/// final app = Component([appModule]);
/// final users = app.resolve<UserRepository>();
/// ```
///
/// There are three lifetimes and one rule: an instance that a component
/// caches resolves its own dependencies from that component.
///
/// * [Registrar.factory] builds a new instance on every request and resolves
///   its dependencies from the component that asked, so a factory declared in
///   a parent sees values bound in a child ([Resolver.bind]).
/// * [Registrar.scoped] builds one instance per component that asks.
/// * [Registrar.singleton] builds one instance for the component that imports
///   the module, shared with all of its children.
///
/// Each lifetime also supports asynchronous builders. [Component.ready]
/// starts async singletons. [Resolver.resolveAsync] can build any of the
/// three on demand. Use [AsyncResolution.resolveWithAsync] for a typed
/// argument and [AsyncResolution.resolveAllAsync] for mixed groups.
/// [Component.describe] inspects a running component without building it.
///
/// The container has no global state, no code generation and no reflection. It
/// is pure Dart, so it works the same on the Dart VM, Flutter, the web and
/// WebAssembly.
library;

import 'dart:async';

import 'package:ktx/collections.dart';

part 'src/component.dart';
part 'src/diagnostics.dart';
part 'src/errors.dart';
part 'src/module.dart';
part 'src/registrar.dart';
part 'src/resolver.dart';
