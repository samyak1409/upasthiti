import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:upasthiti/data/repository.dart';

Future<Repository> openTestRepo() {
  sqfliteFfiInit();
  return Repository.open(inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
}
