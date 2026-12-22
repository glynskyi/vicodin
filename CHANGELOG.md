## Unreleased

* Added a dependency on [ktx](https://pub.dev/packages/ktx), whose collection
  operators now build the hints and paths of error messages. The API and the
  messages are unchanged. The package no longer has zero dependencies.

## 2.0.0

A rewrite for modern Dart. The model is the same, modules composed into a tree
of components, but lifetimes are now precise, mistakes are reported with the
full resolution path, and the container gained scoped instances, named
registrations, typed arguments, async singletons, disposal, test overrides and
graph validation. It still has zero dependencies and needs no code generation.

### Breaking changes

* Requires Dart 3.14 or later.
* `moduleOf((r) { ... })` is now `Module((r) { ... })`.
* `componentOf(parent: p, import: [m])` is now `Component([m], parent: p)`.
* The `ResolveDelegate` and `RegistrarDelegate` typedefs were removed.
* Singletons belong to the component that imports the module, not to the
  module. Components that import the same module no longer share instances.
* A singleton resolves its dependencies from the component that owns it, so it
  can no longer capture a value bound in a child. Use `scoped` for that.
* Registered types must be non-nullable, and a builder must not return `null`.
  Use `tryResolve` for optional dependencies.
* Registering the same type twice throws an `ArgumentError`, whether in one
  module or across the modules of a component. Use `named` to keep both
  registrations or `overrides` to replace one.
* A missing registration throws a `ResolutionError`. It extends `StateError`,
  so existing handlers keep working.

| 1.x | 2.0 |
| --- | --- |
| `moduleOf((r) { ... })` | `Module((r) { ... })` |
| `componentOf(import: [m])` | `Component([m])` |
| `componentOf(parent: p, import: [m])` | `Component([m], parent: p)` |
| `component.resolve<T>()` | unchanged; `component<T>()` also works |
| `component.bind<T>(value)` | unchanged |

### Added

* `scoped` registrations: one instance per component that asks, which makes
  `bind` a real request, session or screen scope.
* `value` registrations for instances that already exist.
* Named registrations: `named:` on every registration and lookup.
* Typed arguments: `factoryWith<T, A>` and `resolveWith<T, A>(arg)`.
* Async singletons: `singletonAsync`, `Component.ready()` and `resolveAsync`.
  Concurrent requests share one build and failed builds are retried.
* Disposal: `dispose:` callbacks on `singleton`, `scoped` and `singletonAsync`,
  run by `Component.dispose()` in reverse order of creation.
* Test overrides: `Component([...], overrides: [fakes])`.
* `Component.validate()` builds every registration once and reports all
  missing registrations and circular dependencies together.
* `tryResolve`, `has` and `resolveAll`.
* A resolver can be called like a function: `Service(c(), c())`.
* Circular dependencies are detected, including between async singletons, and
  reported with the resolution path instead of overflowing the stack.
* `ResolutionError` shows the path that led to the failure and, where it can,
  a hint on how to fix it.

### Fixed

* Looking up a missing dependency took exponential time in the depth of the
  component tree, which every `bind` increases.
* A builder that returned `null` could run twice, and a `null` singleton made
  later lookups fail with a type error.
* A singleton declared in a parent was built with the resolver of whichever
  child asked first.

## 1.0.5

* Migrated to the null-safety

## 1.0.4

* Fixed a main component resolving path

## 1.0.3

* Fixed a sub component resolving path

## 1.0.2

* Fixed a sub sub component 

## 1.0.1

* Added the `component.bind<T>` method to quick resolve dependencies with argument

## 1.0.0

* Added the `component` 
* Added the `module`
* Added the `factory` provider
* Added the `singleton` provider
