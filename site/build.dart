// Run from the repository root with "dart run site/build.dart".
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

const _examples = ['validation', 'requests', 'sessions', 'startup'];

Future<void> main() async {
  final pubspec = File('pubspec.yaml').readAsStringSync();
  final version = RegExp(
    r'^version:\s*(\S+)',
    multiLine: true,
  ).firstMatch(pubspec)![1]!;
  final sources = {
    for (final name in _examples)
      name: File('site/examples/$name.dart').readAsStringSync(),
  };

  const output = 'build/pages';
  final out = Directory(output);
  if (out.existsSync()) out.deleteSync(recursive: true);
  out.createSync(recursive: true);
  final assets = Directory('site/static');
  for (final file in assets.listSync(recursive: true).whereType<File>()) {
    final path = file.path.substring(assets.path.length + 1);
    if (path.split(Platform.pathSeparator).any((s) => s.startsWith('.'))) {
      continue;
    }
    final target = File('$output/$path');
    target.parent.createSync(recursive: true);
    file.copySync(target.path);
  }

  final html = File('site/index.html')
      .readAsStringSync()
      .replaceAll('{{version}}', version)
      .replaceFirst(
        '{{examples}}',
        jsonEncode(sources).replaceAll('<', r'\u003c'),
      );
  File('$output/index.html').writeAsStringSync(html);

  final ktx = await Isolate.resolvePackageUri(
    Uri.parse('package:ktx/collections.dart'),
  );
  final license = File.fromUri(ktx!.resolve('../LICENSE'));
  final sdk = File(Platform.resolvedExecutable).parent.parent;
  File('$output/licenses.txt').writeAsStringSync(
    [
      'Vicodin\n${File('LICENSE').readAsStringSync()}',
      'ktx\n${license.readAsStringSync()}',
      'Dart SDK\n${File('${sdk.path}/LICENSE').readAsStringSync()}',
      'Geist & Geist Mono\n${File('site/static/fonts/OFL.txt').readAsStringSync()}',
    ].join('\n\n'),
  );

  // Keep class names readable in real resolution errors. Only ship the JS,
  // never source maps or compiler dependency files with local paths.
  final result = await Process.run(Platform.resolvedExecutable, [
    'compile',
    'js',
    '-O1',
    '--no-source-maps',
    'site/engine.dart',
    '-o',
    'build/vicodin.js',
  ]);
  if (result.exitCode != 0) {
    stderr.write(result.stdout);
    stderr.write(result.stderr);
    exitCode = result.exitCode;
    return;
  }
  File('build/vicodin.js').copySync('$output/vicodin.js');
  stdout.writeln('Built Vicodin $version in $output');
}
