# Profile scopes

Run these commands from `example/flutter` with a Flutter SDK that includes
Dart 3.14 or later.

```sh
flutter pub get
flutter test
flutter run -d chrome
```

Select **Switch user**. Each profile gets a new view model and the previous
model logs its cleanup. Rebuilding the same profile keeps its scope.

The key includes both the root component and the numeric ID. Changing
either replaces the profile state. A widget cannot await cleanup during
`State.dispose`, so errors go to `FlutterError.reportError`. For a resource
that permits only one user at a time, wait for the old scope to close
in a session owner before showing the next profile.
