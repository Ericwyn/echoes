import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import '../../../../core/storage/app_storage_native.dart';

LazyDatabase _createConnection() {
  return LazyDatabase(() async {
    final dbFolder = await AppStorage.getDatabaseDirectory();
    final file = File(p.join(dbFolder.path, 'db.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

LazyDatabase openConnection() => _createConnection();
