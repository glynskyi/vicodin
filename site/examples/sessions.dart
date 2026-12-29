import 'package:vicodin/vicodin.dart';

class User {
  User(this.name);
  final String name;
}

class ProfileModel {
  ProfileModel(this.user);
  final User user;
}

class Sessions {
  final app = Component([
    Module((r) {
      r.scoped<ProfileModel>(
        (c) => ProfileModel(c()),
        dispose: (model) => print('Closed profile for ${model.user.name}'),
      );
    }),
  ]);

  Component? _session;

  Future<void> switchTo(String name) async {
    await _session?.dispose();
    final next = _session = app.bind(User(name));
    final model = next.resolve<ProfileModel>();
    print('Created profile for ${model.user.name}');
    print(
      'Same model on rebuild = ${identical(model, next.resolve<ProfileModel>())}',
    );
  }

  Future<void> close() async {
    await _session?.dispose();
    await app.dispose();
  }
}

Future<void> main() async {
  final sessions = Sessions();
  try {
    await sessions.switchTo('Maya');
    await sessions.switchTo('Leo');
  } finally {
    await sessions.close();
  }
}
