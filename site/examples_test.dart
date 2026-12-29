import 'dart:async';

import 'package:test/test.dart';
import 'package:vicodin/vicodin.dart';

import 'examples/requests.dart' as requests;
import 'examples/sessions.dart' as sessions;
import 'examples/startup.dart' as startup;
import 'examples/validation.dart' as validation;

Future<List<String>> _logs(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => lines.add(line),
    ),
  );
  return lines;
}

void main() {
  test('the reported path disappears after registration', () async {
    await expectLater(
      validation.checkGraph(false),
      throwsA(
        isA<ResolutionError>().having(
          (e) => e.message,
          'path',
          contains('ProfileRepository -> ApiClient -> TokenStore'),
        ),
      ),
    );
    final lines = await _logs(() => validation.checkGraph(true));
    expect(lines.single, contains('Checked 3 registration(s), skipped 0.'));
  });

  for (final fail in [false, true]) {
    test(
      'requests release both transactions in completion order (failure $fail)',
      () async {
        final lines = await _logs(() => requests.runRequests(fail));
        expect(
          lines.where((s) => s.contains('shared database = true')),
          hasLength(2),
        );
        expect(lines.where((s) => s.startsWith('Closed')), [
          'Closed transaction B',
          'Closed transaction A',
        ]);
        expect(lines.any((s) => s.contains('Request A failed')), fail);
        expect(lines.last, 'App disposed');
      },
    );
  }

  test(
    'switching users releases the previous profile before the next',
    () async {
      expect(await _logs(sessions.main), [
        'Created profile for Maya',
        'Same model on rebuild = true',
        'Closed profile for Maya',
        'Created profile for Leo',
        'Same model on rebuild = true',
        'Closed profile for Leo',
      ]);
    },
  );

  test(
    'a short deadline shows the dependency and still reaches ready',
    () async {
      final lines = await _logs(startup.main);
      expect(lines, contains('Timed out after 200ms'));
      expect(lines, contains(contains('waiting for Database')));
      expect(lines.last, contains('Settings loaded'));
    },
  );

  test('a longer deadline finishes normally', () async {
    final lines = await _logs(() => startup.startApp(1200));
    expect(lines, ['Starting · deadline 1200ms', 'Ready · Settings loaded']);
  });
}
