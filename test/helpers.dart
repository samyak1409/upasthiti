import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:upasthiti/data/repository.dart';

Future<Repository> openTestRepo() {
  sqfliteFfiInit();
  // Each call gets its own, separate in-memory database.
  return Repository.open(inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate, singleInstance: false);
}
