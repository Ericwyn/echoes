import 'dart:ffi';
import 'dart:io';
import 'package:sqlite3/open.dart';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:echoes/data/models/song.dart';
import 'package:echoes/data/sources/database/app_database.dart';
import 'package:echoes/data/sources/local_storage.dart';
import 'package:echoes/providers/player/playback_queue_state.dart';
import 'package:echoes/providers/player/playback_session_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() {
    if (Platform.isLinux) {
      open.overrideFor(
        OperatingSystem.linux,
        () => DynamicLibrary.open('libsqlite3.so.0'),
      );
    }
  });
  late AppDatabase db;
  late PlaybackSessionStore store;
  late PlaybackQueueState queue;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = PlaybackSessionStore(db);
    final song = Song(id: 'duplicate', title: 'Song');
    queue = PlaybackQueueState.fromSongs([song, song], currentIndex: 0);
  });
  tearDown(() => db.close());

  test(
    'v4 upgrade preserves existing data and deleting a library clears only its records',
    () async {
      await db.close();
      db = AppDatabase.forTesting(
        NativeDatabase.memory(
          setup: (sqlite) {
            sqlite.execute(
              'CREATE TABLE music_libraries (id TEXT PRIMARY KEY)',
            );
            sqlite.execute("INSERT INTO music_libraries VALUES ('a'), ('b')");
            sqlite.execute('CREATE TABLE download_tasks (id TEXT PRIMARY KEY)');
            sqlite.execute('PRAGMA user_version = 4');
          },
        ),
      );
      store = PlaybackSessionStore(db);
      await store.save('a', queue, {});
      await store.save('b', queue, {});
      await db.customStatement(
        "INSERT INTO library_indexes VALUES ('a','songs','[]')",
      );
      await db.customStatement("DELETE FROM music_libraries WHERE id = 'a'");
      expect(await store.read('a'), isNull);
      expect((await store.read('b'))!.queue!.length, 2);
      expect(
        await db.customSelect('SELECT * FROM library_indexes').get(),
        isEmpty,
      );
      expect(
        (await db.customSelect('SELECT id FROM music_libraries').getSingle())
            .read<String>('id'),
        'b',
      );
    },
  );

  test(
    'cursor writes leave queue untouched, including duplicate track selection',
    () async {
      await store.save('a', queue, {'positionMs': 12});
      await db.customStatement(
        "CREATE TRIGGER reject_replace BEFORE INSERT ON playback_queues BEGIN SELECT RAISE(ABORT, 'unexpected queue rewrite'); END",
      );
      await store.save('a', queue.selectIndex(1), {
        'positionMs': 8765,
        'loopMode': 'off',
      });
      final saved = (await PlaybackSessionStore(db).read('a'))!;
      expect(saved.fields['positionMs'], 8765);
      expect(saved.fields['loopMode'], 'off');
      expect(saved.queue!.currentEntryId, queue.playOrder.last);
      expect(saved.queue!.baseOrder, queue.baseOrder);
      expect(await store.read('b'), isNull);
    },
  );

  test(
    'only a committed replacement clears the legacy session; failed writes roll back',
    () async {
      await LocalStorage.savePlaybackSession({
        'version': 2,
        ...queue.toJson(),
      }, libraryId: 'a');
      final old = (await store.read('a'))!;
      expect(old.fields['entries'], isNotEmpty);
      await db.customStatement(
        "CREATE TRIGGER reject_save BEFORE INSERT ON playback_cursors BEGIN SELECT RAISE(ABORT,'test'); END",
      );
      await expectLater(store.save('a', queue, {}), throwsA(anything));
      expect(await LocalStorage.getPlaybackSession(libraryId: 'a'), isNotNull);
      expect(
        await db.customSelect('SELECT * FROM playback_queues').get(),
        isEmpty,
      );
      await db.customStatement('DROP TRIGGER reject_save');
      await store.save('a', queue, {});
      expect(await LocalStorage.getPlaybackSession(libraryId: 'a'), isNull);
      final changed = queue.updateEntrySong(
        queue.currentEntryId!,
        Song(id: 'duplicate', title: 'Updated'),
      );
      await store.save('a', changed, {});
      await store.save('b', queue, {});
      expect((await store.read('a'))!.queue!.currentSong!.title, 'Updated');
      await store.clear('a');
      expect(await store.read('a'), isNull);
      expect((await store.read('b'))!.queue!.currentSong!.title, 'Song');
    },
  );

  test('preferences fallback ignores cursors from an old generation', () async {
    final fallback = PlaybackSessionStore(null);
    await fallback.save(null, queue, {'positionMs': 10});
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('playback_session_v2');
    await fallback.save(null, queue.selectIndex(1), {'positionMs': 20});
    expect(prefs.getString('playback_session_v2'), raw);
    expect((await fallback.read(null))!.fields['positionMs'], 20);
    await fallback.save(null, queue.removeAt(1), {'positionMs': 30});
    expect((await fallback.read(null))!.fields['positionMs'], 30);
    expect(
      jsonDecode(prefs.getString('playback_session_v2')!)['entries'],
      hasLength(1),
    );
    await fallback.clear(null);
    expect(prefs.containsKey('playback_session_v2_cursor'), false);
  });

  test('large queues round trip in the worker and survive reopening', () async {
    final large = PlaybackQueueState.fromSongs(
      List.generate(5000, (i) => Song(id: '$i', title: 'Track $i')),
      currentIndex: 1024,
    );
    final cursor = {
      'mode': 'repeatAll',
      'loopMode': 'all',
      'shuffleEnabled': false,
      'positionMs': 15000,
      'isPlaying': true,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    await store.save('a', large, cursor);
    await db.customStatement(
      "CREATE TRIGGER reject_update BEFORE UPDATE ON playback_queues BEGIN SELECT RAISE(ABORT, 'unexpected queue update'); END",
    );
    await db.customStatement(
      "CREATE TRIGGER reject_insert BEFORE INSERT ON playback_queues BEGIN SELECT RAISE(ABORT, 'unexpected queue insert'); END",
    );
    await store.save('a', large, {...cursor, 'positionMs': 30000});
    final sizes = await db.customSelect('''
      SELECT length(cast(q.payload as blob)) AS queue_size,
        length(cast(c.payload as blob)) AS cursor_size
      FROM playback_queues q JOIN playback_cursors c USING (library_id,generation)
    ''').getSingle();
    expect(sizes.read<int>('cursor_size'), lessThan(512));
    expect(sizes.read<int>('queue_size'), greaterThan(128 * 1024));
    // Compare the serialized payloads, not physical SQLite page writes.
    expect(
      sizes.read<int>('cursor_size') * 1000,
      lessThan(sizes.read<int>('queue_size')),
    );
    final saved = (await PlaybackSessionStore(db).read('a'))!;
    expect(saved.fields['positionMs'], 30000);
    expect(saved.queue!.currentIndex, 1024);
    expect(saved.queue!.playOrder, large.playOrder);
  });
}
