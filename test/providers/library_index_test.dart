import 'dart:ffi';
import 'dart:io';

import 'package:azlistview/azlistview.dart';
import 'package:drift/native.dart';
import 'package:echoes/data/models/song.dart';
import 'package:echoes/data/sources/database/app_database.dart';
import 'package:echoes/features/library/utils/library_sorting.dart';
import 'package:echoes/providers/library_index_provider.dart';
import 'package:echoes/utils/az_item.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/open.dart';

void main() {
  final songs = List.generate(
    750,
    (i) => Song(
      id: '$i',
      title: ['中文', '鸟', 'ABC', 'abc', '1', '#'][i % 6],
      artist: 'artist ${i % 5}',
      duration: i % 20,
    ),
  );
  setUpAll(() {
    if (Platform.isLinux) {
      open.overrideFor(
        OperatingSystem.linux,
        () => DynamicLibrary.open('libsqlite3.so.0'),
      );
    }
  });
  test(
    'sync and view share work, cached order resolves the latest objects, invalid indexes rebuild',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.customStatement(
        "INSERT INTO music_libraries (id,name,created_at,updated_at) VALUES ('a','A',0,0), ('b','B',0,0)",
      );
      final store = LibraryIndexStore(db);
      final inFlight = store.load('a', songs);
      expect(store.load('a', songs), same(inFlight));
      final index = await inFlight;
      final expected = [
        for (final song in songs) AzItem.named(song, song.title),
      ];
      SuspensionUtil.sortListBySuspensionTag(expected);
      expect(
        index.items(songs).map((e) => e.data),
        expected.map((e) => e.data),
      );
      final updated = [
        for (final song in songs) song.copyWith(coverArt: 'new'),
      ];
      final hit = await LibraryIndexStore(db).load('a', updated);
      expect(
        hit.items(updated).every((item) => item.data.coverArt == 'new'),
        true,
      );
      await db.customStatement("UPDATE library_indexes SET payload = 'broken'");
      final repaired = await LibraryIndexStore(db).load('a', songs);
      expect(repaired.order, index.order);
      final renamed = [...songs]..[0] = Song(id: '0', title: 'Zebra');
      final changed = await store.load('a', renamed);
      expect(changed.pinyin.first.toLowerCase(), 'zebra');
      await store.load('b', songs);
      expect(
        await db.customSelect('SELECT * FROM library_indexes').get(),
        hasLength(2),
      );
    },
  );
  test(
    'background sort preserves original offsets for equal playlist entries',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      for (final mode in SongSortOption.values) {
        final request = (songs: songs, sort: mode, stable: true);
        final order = await container.read(songOrderProvider(request).future);
        final cmp = songComparator(mode);
        for (var i = 1; i < order.length; i++) {
          final left = order[i - 1], right = order[i];
          final result = cmp(songs[left], songs[right]);
          expect(result < 0 || (result == 0 && left < right), isTrue);
        }
      }
    },
  );
}
