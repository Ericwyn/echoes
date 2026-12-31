import 'package:drift/drift.dart';

import 'connection/connection.dart';
import 'tables/music_libraries_table.dart';
import 'tables/server_addresses_table.dart';
import 'tables/lyrics_provider_configs_table.dart';
import 'tables/cover_provider_configs_table.dart';
import 'tables/lyrics_cache_table.dart';
import 'tables/download_tasks_table.dart';
import 'tables/audio_cache_table.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    MusicLibraries,
    ServerAddresses,
    LyricsProviderConfigs,
    CoverProviderConfigs,
    LyricsCache,
    DownloadTasks,
    AudioCacheEntries,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(openConnection());
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createPlaybackAndIndexTables();
      await _insertDefaultProviderConfigs();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(lyricsProviderConfigs);
        await m.createTable(coverProviderConfigs);
        await m.createTable(lyricsCache);
        await _insertDefaultProviderConfigs();
      }
      if (from < 3) {
        await m.createTable(downloadTasks);
        await m.createTable(audioCacheEntries);
      }
      if (from < 4) {
        // Add bitRate and contentType columns to downloadTasks
        // Use try-catch to handle cases where columns already exist
        try {
          await customStatement(
            'ALTER TABLE download_tasks ADD COLUMN bit_rate INTEGER',
          );
        } catch (_) {
          // Column may already exist
        }
        try {
          await customStatement(
            'ALTER TABLE download_tasks ADD COLUMN content_type TEXT',
          );
        } catch (_) {
          // Column may already exist
        }
      }
      if (from < 5) await _createPlaybackAndIndexTables();
      // Before v3 createTable above already installs the current schema.
      if (from >= 3 && from < 6) {
        await m.addColumn(downloadTasks, downloadTasks.serverPath);
        await m.addColumn(downloadTasks, downloadTasks.albumId);
        await m.addColumn(downloadTasks, downloadTasks.artistId);
        await m.addColumn(downloadTasks, downloadTasks.starred);
      }
    },
  );

  // Private SQL tables: no generated DAOs or changes to the existing models.
  Future<void> _createPlaybackAndIndexTables() async {
    for (final table in ['playback_queues', 'playback_cursors']) {
      await customStatement('''
        CREATE TABLE IF NOT EXISTS $table (
          library_id TEXT PRIMARY KEY NOT NULL,
          generation TEXT NOT NULL,
          payload TEXT NOT NULL
        )
      ''');
    }
    await customStatement('''
      CREATE TABLE IF NOT EXISTS library_indexes (
        library_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY (library_id, kind)
      )
    ''');
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS clear_library_playback_and_indexes
      AFTER DELETE ON music_libraries BEGIN
        DELETE FROM playback_cursors WHERE library_id = OLD.id;
        DELETE FROM playback_queues WHERE library_id = OLD.id;
        DELETE FROM library_indexes WHERE library_id = OLD.id;
      END
    ''');
  }

  Future<void> _insertDefaultProviderConfigs() async {
    final lyricsDefaults = [
      LyricsProviderConfigsCompanion.insert(
        id: 'lyrics_subsonic',
        sourceId: 'subsonic',
        priority: 0,
      ),
      LyricsProviderConfigsCompanion.insert(
        id: 'lyrics_lrclib',
        sourceId: 'lrclib',
        priority: 1,
      ),
      LyricsProviderConfigsCompanion.insert(
        id: 'lyrics_netease',
        sourceId: 'netease',
        priority: 2,
      ),
    ];

    for (final config in lyricsDefaults) {
      await into(lyricsProviderConfigs).insertOnConflictUpdate(config);
    }

    final coverDefaults = [
      CoverProviderConfigsCompanion.insert(
        id: 'cover_subsonic',
        sourceId: 'subsonic',
        priority: 0,
      ),
      CoverProviderConfigsCompanion.insert(
        id: 'cover_musicbrainz',
        sourceId: 'musicbrainz',
        priority: 1,
      ),
      CoverProviderConfigsCompanion.insert(
        id: 'cover_fanart',
        sourceId: 'fanart',
        priority: 2,
      ),
    ];

    for (final config in coverDefaults) {
      await into(coverProviderConfigs).insertOnConflictUpdate(config);
    }
  }
}
