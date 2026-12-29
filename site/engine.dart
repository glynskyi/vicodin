// Browser bridge. Each example is also a standalone Dart program.
import 'dart:async';
import 'dart:js_interop';

import 'package:vicodin/vicodin.dart';

import 'examples/requests.dart' as requests;
import 'examples/sessions.dart' as sessions;
import 'examples/startup.dart' as startup;
import 'examples/validation.dart' as validation;

@JS('attachVicodin')
external void _attach(JSFunction run);

sessions.Sessions? _sessions;

Future<JSBoolean> _run(String example, bool option, JSFunction output) async {
  void write(String line) => output.callAsFunction(null, line.toJS);

  try {
    await runZoned(
      () async {
        switch (example) {
          case 'validation':
            await validation.checkGraph(option);
          case 'requests':
            await requests.runRequests(option);
          case 'sessions':
            final account = _sessions ??= sessions.Sessions();
            await account.switchTo(option ? 'Leo' : 'Maya');
          case 'close':
            final account = _sessions;
            _sessions = null;
            await account?.close();
          case 'startup':
            await startup.startApp(option ? 1200 : 200);
          default:
            throw ArgumentError.value(example);
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => write(line),
      ),
    );
    return true.toJS;
  } on ResolutionError catch (error) {
    if (example != 'validation' || option) rethrow;
    write(error.toString());
    return false.toJS;
  }
}

void main() {
  _attach(
    ((String name, bool option, JSFunction output) => _run(
      name,
      option,
      output,
    ).toJS).toJS,
  );
}
