import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// Copies legacy desktop data once, without deleting the rollback originals.
/// A failed/interrupted migration is retried; published destinations always win.
class DesktopStorageMigration {
  DesktopStorageMigration({
    required this.destination,
    required this.legacyDocuments,
    required this.legacySupport,
  });

  final Directory destination;
  final Directory legacyDocuments;
  final Directory legacySupport;

  Future<void> migrate() async {
    await destination.create(recursive: true);
    final lock = await File(
      p.join(destination.path, '.migration.lock'),
    ).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      final marker = File(p.join(destination.path, '.migration-v1-complete'));
      if (await marker.exists()) return;

      await _copyDatabase();
      final preferences = File(
        p.join(legacySupport.path, 'shared_preferences.json'),
      );
      final targetPreferences = File(
        p.join(destination.path, 'shared_preferences.json'),
      );
      if (await preferences.exists() && !await targetPreferences.exists()) {
        // Do not publish malformed settings or silently start with defaults.
        final decoded = jsonDecode(await preferences.readAsString());
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Legacy preferences must be a JSON map.');
        }
        await _copyFile(preferences, targetPreferences);
      }
      await _copyLogs();
      await marker.writeAsString('2.1.0\n', flush: true);
    } finally {
      // Closing also releases the lock, including on migration failure.
      await lock.close();
    }
  }

  Future<void> _copyDatabase() async {
    final source = File(p.join(legacyDocuments.path, 'db.sqlite'));
    final target = File(p.join(destination.path, 'db.sqlite'));
    if (await target.exists() || !await source.exists()) return;

    final temporary = File('${target.path}.migrating');
    if (await temporary.exists()) await temporary.delete();
    // A raw .sqlite copy can lose committed rows still in the WAL. VACUUM INTO
    // takes a consistent SQLite snapshot and leaves the original unchanged.
    final database = sqlite3.open(source.path, mode: OpenMode.readOnly);
    try {
      database.execute('PRAGMA busy_timeout = 5000');
      database.execute('VACUUM INTO ?', [temporary.path]);
    } finally {
      database.dispose();
    }
    await temporary.rename(target.path);
  }

  Future<void> _copyLogs() async {
    final source = Directory(p.join(legacySupport.path, 'playback_logs'));
    if (!await source.exists()) return;
    final target = Directory(p.join(destination.path, 'playback_logs'));
    await target.create(recursive: true);
    await for (final entry in source.list(followLinks: false)) {
      if (entry is! File || !entry.path.endsWith('.log')) continue;
      await _copyFile(entry, File(p.join(target.path, p.basename(entry.path))));
    }
  }

  Future<void> _copyFile(File source, File target) async {
    if (await target.exists()) return;
    final temporary = File('${target.path}.migrating');
    await source.copy(temporary.path);
    await temporary.rename(target.path);
  }
}
