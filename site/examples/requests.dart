import 'package:vicodin/vicodin.dart';

class Database {}

class Request {
  Request(this.id);
  final String id;
}

class Transaction {
  Transaction(this.db, this.request);
  final Database db;
  final Request request;
}

Future<void> runRequests(bool failFirst) async {
  final app = Component([
    Module((r) {
      r.singleton<Database>((_) => Database());
      r.scoped<Transaction>(
        (c) => Transaction(c(), c()),
        dispose: (tx) => print('Closed transaction ${tx.request.id}'),
      );
    }),
  ]);

  Future<void> handle(String id, int delay) async {
    await app.withBound(Request(id), (scope) async {
      final tx = scope.resolve<Transaction>();
      final shared = identical(tx.db, app.resolve<Database>());
      print('Request $id · shared database = $shared');
      await Future<void>.delayed(Duration(milliseconds: delay));
      if (failFirst && id == 'A') throw StateError('Request A failed');
      print('Finished request ${tx.request.id}');
    });
  }

  try {
    await Future.wait([handle('A', 1100), handle('B', 450)]);
  } on StateError catch (error) {
    print(error);
  } finally {
    await app.dispose();
    print('App disposed');
  }
}

Future<void> main() => runRequests(false);
