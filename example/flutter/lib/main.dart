import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:vicodin/vicodin.dart';

class UserId {
  const UserId(this.id);
  final int id;
}

class ProfileViewModel {
  ProfileViewModel(this.user, this.source);
  final UserId user;
  final String source;

  Future<void> close() async => debugPrint('Closed profile ${user.id}');
}

void main() {
  final app = Component([
    Module((r) {
      r.value('Demo');
      r.scoped<ProfileViewModel>(
        (c) => ProfileViewModel(c(), c()),
        dispose: (model) => model.close(),
      );
    }),
  ]);
  runApp(MaterialApp(home: ProfileDemo(component: app)));
}

class ProfileDemo extends StatefulWidget {
  const ProfileDemo({required this.component, super.key});
  final Component component;

  @override
  State<ProfileDemo> createState() => _ProfileDemoState();
}

class _ProfileDemoState extends State<ProfileDemo> {
  int userId = 1;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Profiles')),
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ProfileScreen(
            // Use stable values. Allocating a new UserId object on each build
            // should not itself trigger disposal.
            key: ValueKey((widget.component, userId)),
            component: widget.component,
            userId: UserId(userId),
          ),
          FilledButton(
            onPressed: () => setState(() => userId = userId == 1 ? 2 : 1),
            child: const Text('Switch user'),
          ),
        ],
      ),
    ),
  );
}

class _ProfileScreen extends StatefulWidget {
  const _ProfileScreen({
    required this.component,
    required this.userId,
    required super.key,
  });

  final Component component;
  final UserId userId;

  @override
  State<_ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<_ProfileScreen> {
  late final scope = widget.component.bind<UserId>(widget.userId);
  late final viewModel = scope.resolve<ProfileViewModel>();

  @override
  Widget build(BuildContext context) =>
      Text('${viewModel.source} profile #${viewModel.user.id}');

  @override
  void dispose() {
    // Flutter cannot await State.dispose. Report errors from asynchronous
    // cleanup. An exclusive resource needs an owner that can await handover.
    unawaited(
      scope.dispose().catchError((Object error, StackTrace stack) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }),
    );
    super.dispose();
  }
}
