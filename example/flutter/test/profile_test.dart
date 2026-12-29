import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vicodin/vicodin.dart';
import 'package:vicodin_flutter_example/main.dart';

Component component(String source, List<String> events, {Future<void>? gate}) =>
    Component([
      Module((r) {
        r.scoped<ProfileViewModel>(
          (c) {
            final user = c<UserId>();
            events.add('open $source/${user.id}');
            return ProfileViewModel(user, source);
          },
          dispose: (model) async {
            await gate;
            events.add('close $source/${model.user.id}');
          },
        );
      }),
    ]);

Widget screen(Component app) => MaterialApp(home: ProfileDemo(component: app));

void main() {
  testWidgets('a rebuild preserves the model until the user or root changes', (
    tester,
  ) async {
    final events = <String>[];
    final first = component('one', events);
    final second = component('two', events);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await tester.pumpWidget(screen(first));
    await tester.pumpWidget(screen(first));
    expect(find.text('one profile #1'), findsOneWidget);
    expect(events, ['open one/1']);

    await tester.tap(find.text('Switch user'));
    await tester.pumpAndSettle();
    expect(find.text('one profile #2'), findsOneWidget);
    expect(events, ['open one/1', 'open one/2', 'close one/1']);

    await tester.pumpWidget(screen(second));
    await tester.pump();
    expect(find.text('two profile #2'), findsOneWidget);
    expect(events.last, 'close one/2');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(events.where((e) => e.startsWith('close')), [
      'close one/1',
      'close one/2',
      'close two/2',
    ]);
  });

  testWidgets('a new key does not await asynchronous cleanup', (tester) async {
    final events = <String>[];
    final gate = Completer<void>();
    final app = component('one', events, gate: gate.future);
    addTearDown(app.dispose);
    await tester.pumpWidget(screen(app));
    await tester.tap(find.text('Switch user'));
    await tester.pumpAndSettle();
    expect(events, ['open one/1', 'open one/2']);
    gate.complete();
    await tester.pump();
    expect(events.last, 'close one/1');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(events.last, 'close one/2');
  });

  testWidgets('a late cleanup failure reaches the Flutter error handler', (
    tester,
  ) async {
    final gate = Completer<void>();
    final app = component('one', [], gate: gate.future);
    addTearDown(app.dispose);
    await tester.pumpWidget(screen(app));
    await tester.pumpWidget(const SizedBox());
    final failure = StateError('offline');
    gate.completeError(failure);
    await tester.pump();
    final error = tester.takeException() as DisposalError;
    expect(error.errors.single.error, same(failure));
  });
}
