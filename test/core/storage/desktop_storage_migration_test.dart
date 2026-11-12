import 'dart:ffi';
import 'dart:io';

import 'package:echoes/core/storage/desktop_storage_migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3/open.dart';

void main() {
  setUpAll(() {
    // Flutter unit tests do not load the bundled sqlite3_flutter_libs plugin.
    if (Platform.isLinux) {
      open.overrideFor(
        OperatingSystem.linux,
        () => DynamicLibrary.open('libsqlite3.so.0'),
      );
    }
  });

  late Directory temporary;
  late Directory documents;
  late Directory support;
  late Directory destination;
  late DesktopStorageMigration migration;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('echoes-migration-test-');
    documents = await Directory(p.join(temporary.path, 'Documents')).create();
    support = await Directory(p.join(temporary.path, 'old-support')).create();
    destination = Directory(p.join(temporary.path, 'config', 'echoes'));
    migration = DesktopStorageMigration(
      destination: destination,
      legacyDocuments: documents,
      legacySupport: support,
    );
  });

  tearDown(() async => temporary.delete(recursive: true));

  test(
    'fresh install creates only the new data directory and marker',
    () async {
      await migration.migrate();
      expect(await destination.exists(), isTrue);
      expect(
        await File(p.join(destination.path, 'db.sqlite')).exists(),
        isFalse,
      );
      expect(
        await File(p.join(destination.path, '.migration-v1-complete')).exists(),
        isTrue,
      );
    },
  );

  test(
    'migrates SQLite WAL rows, settings and logs, preserving originals',
    () async {
      final source = File(p.join(documents.path, 'db.sqlite'));
      final database = sqlite3.open(source.path);
      addTearDown(database.dispose);
      database.execute('PRAGMA journal_mode = WAL');
      database.execute('PRAGMA wal_autocheckpoint = 0');
      database.execute('CREATE TABLE sample (value TEXT)');
      database.execute("INSERT INTO sample VALUES ('committed in WAL')");
      final preferences = File(p.join(support.path, 'shared_preferences.json'));
      await preferences.writeAsString('{"flutter.playback_volume_v1":0.6}');
      final logs = await Directory(
        p.join(support.path, 'playback_logs'),
      ).create();
      await File(p.join(logs.path, '2026-11-12.log')).writeAsString('old log');
      // Simulate an interrupted snapshot left by a previous attempt.
      await destination.create(recursive: true);
      await File(
        p.join(destination.path, 'db.sqlite.migrating'),
      ).writeAsString('partial');

      await migration.migrate();

      final migrated = sqlite3.open(p.join(destination.path, 'db.sqlite'));
      try {
        expect(
          migrated.select('SELECT value FROM sample').single['value'],
          'committed in WAL',
        );
      } finally {
        migrated.dispose();
      }
      expect(await preferences.exists(), isTrue);
      expect(await source.exists(), isTrue);
      expect(
        await File(
          p.join(destination.path, 'shared_preferences.json'),
        ).readAsString(),
        await preferences.readAsString(),
      );
      expect(
        await File(
          p.join(destination.path, 'playback_logs', '2026-11-12.log'),
        ).readAsString(),
        'old log',
      );
    },
  );

  test(
    'existing new data wins; marker prevents stale data resurrection',
    () async {
      await destination.create(recursive: true);
      final current = File(p.join(destination.path, 'shared_preferences.json'));
      await current.writeAsString('{"flutter.volume":0.9}');
      final old = File(p.join(support.path, 'shared_preferences.json'));
      await old.writeAsString('{"flutter.volume":0.2}');
      // Even an invalid legacy database must not override an existing destination.
      await File(p.join(documents.path, 'db.sqlite')).writeAsString('legacy');
      final currentDb = File(p.join(destination.path, 'db.sqlite'));
      await currentDb.writeAsString('new database');
      final logs = await Directory(
        p.join(support.path, 'playback_logs'),
      ).create();
      await File(p.join(logs.path, 'day.log')).writeAsString('old log');
      final newLogs = await Directory(
        p.join(destination.path, 'playback_logs'),
      ).create();
      await File(p.join(newLogs.path, 'day.log')).writeAsString('new log');

      await migration.migrate();
      expect(await current.readAsString(), '{"flutter.volume":0.9}');
      expect(await currentDb.readAsString(), 'new database');
      expect(
        await File(p.join(newLogs.path, 'day.log')).readAsString(),
        'new log',
      );
      await current.delete();
      await migration.migrate();
      expect(await current.exists(), isFalse);
    },
  );

  test(
    'invalid settings fail visibly and allow retry without a completion marker',
    () async {
      final old = File(p.join(support.path, 'shared_preferences.json'));
      await old.writeAsString('invalid JSON');
      await expectLater(migration.migrate(), throwsFormatException);
      expect(
        await File(p.join(destination.path, '.migration-v1-complete')).exists(),
        isFalse,
      );
      expect(
        await File(
          p.join(destination.path, 'shared_preferences.json'),
        ).exists(),
        isFalse,
      );
      await old.writeAsString('{"flutter.theme_mode":"dark"}');
      await migration.migrate();
      expect(
        await File(
          p.join(destination.path, 'shared_preferences.json'),
        ).exists(),
        isTrue,
      );
    },
  );
}
