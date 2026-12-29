# Interactive examples

[Open Vicodin on GitHub Pages](https://glynskyi.github.io/vicodin/).

Run from the repository root with the Dart SDK on your path.

```sh
dart pub get
dart test site/examples_test.dart
dart run site/build.dart
python3 -m http.server 8000 --bind 127.0.0.1 --directory build/pages
```

Open [localhost:8000](http://localhost:8000/). Rebuild after edits.

Each file under `site/examples` also runs on its own, for example
`dart run site/examples/requests.dart`. The browser bridge in `engine.dart`
imports the same examples and forwards their printed output. The build
embeds the example sources and uses the package version from the root
pubspec. Keep the entry points in sync with the input switches in
`static/playground.js`.

The Pages workflow tests the examples on the VM and in Chrome. It deploys
only `build/pages` from master. A manual run also rebuilds the site.
The site sources are excluded from the pub.dev archive.

[Geist and Geist Mono](https://github.com/vercel/geist-font/tree/d07fbc10040381664adb11ca590ba9402ee1914c/fonts)
are served locally under the [SIL Open Font License](static/fonts/OFL.txt).
