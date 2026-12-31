import 'dart:async';
import 'dart:convert';

import 'package:azlistview/azlistview.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/logger.dart';
import '../data/models/album.dart';
import '../data/models/artist.dart';
import '../data/models/song.dart';
import '../data/sources/database/app_database.dart';
import '../data/sources/database/database_provider.dart';
import '../features/library/utils/library_sorting.dart';
import '../utils/az_item.dart';
import '../utils/pinyin_helper.dart';
import 'library_provider.dart';

const libraryWorkerThreshold = 500;

/// Store only sort metadata and original offsets. Returned rows always reference
/// the current provider snapshot (including refreshed artwork and favorites).
class LibraryIndex {
  const LibraryIndex(this.pinyin, this.order);
  final List<String> pinyin;
  final List<int> order;

  List<AzItem<T>> items<T>(List<T> source) => [
    for (final index in order)
      AzItem(
        data: source[index],
        tag: PinyinUtils.initialFromPinyin(pinyin[index]),
        namePinyin: pinyin[index],
      ),
  ];
}

String _name(Object item) => switch (item) {
  Song s => s.title,
  Album a => a.name,
  Artist a => a.name,
  _ => throw ArgumentError('Unsupported catalog type'),
};

// Run JSON parsing, cache validation, transliteration and sorting together off
// the UI isolate. Exact title/order checks avoid reusing stale row offsets.
(LibraryIndex, String?) _indexNames((List<String>, String?) input) {
  final (names, raw) = input;
  if (raw != null) {
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final order = List<int>.from(data['order'] as List);
      final pinyin = List<String>.from(data['pinyin'] as List);
      if (data['version'] == 1 &&
          listEquals(names, data['names'] as List) &&
          pinyin.length == names.length &&
          order.length == names.length &&
          order.every((i) => i >= 0 && i < names.length) &&
          order.toSet().length == names.length) {
        return (LibraryIndex(pinyin, order), null);
      }
    } on Object {
      // Derived data is disposable; rebuild a malformed or obsolete index.
    }
  }
  final rows = List.generate(
    names.length,
    (i) => AzItem.named(i, names[i]),
    growable: false,
  );
  final pinyin = rows.map((row) => row.namePinyin).toList(growable: false);
  SuspensionUtil.sortListBySuspensionTag(rows);
  final order = rows.map((row) => row.data).toList(growable: false);
  return (
    LibraryIndex(pinyin, order),
    jsonEncode({
      'version': 1,
      'names': names,
      'pinyin': pinyin,
      'order': order,
    }),
  );
}

final libraryIndexStoreProvider = Provider<LibraryIndexStore>(
  (ref) => LibraryIndexStore(kIsWeb ? null : ref.watch(appDatabaseProvider)),
);

class LibraryIndexStore {
  LibraryIndexStore(this._db);
  final AppDatabase? _db;
  // Coalesce sync-time warmup with the first view. No global strong reference
  // to a complete catalog survives disposal of its provider.
  final _pending = Expando<(String, Future<LibraryIndex>)>();
  final _latest = <(String, String), Object>{};

  void warm(String libraryId, List<Object> rows) {
    if (rows.length < libraryWorkerThreshold) return;
    unawaited(
      load(libraryId, rows).then<void>(
        (_) {},
        onError: (Object error) {
          Logger.warnWithTag('INDEX', 'index warmup failed', error);
        },
      ),
    );
  }

  Future<LibraryIndex> load(String libraryId, List<Object> rows) {
    final current = _pending[rows];
    if (current != null && current.$1 == libraryId) return current.$2;
    final result = _load(libraryId, rows);
    _pending[rows] = (libraryId, result);
    return result;
  }

  Future<LibraryIndex> _load(String id, List<Object> rows) async {
    final kind = rows is List<Song>
        ? 'songs'
        : rows is List<Album>
        ? 'albums'
        : 'artists';
    final db = id.isEmpty ? null : _db;
    final key = (id, kind);
    final ticket = _latest[key] = Object();
    try {
      String? raw;
      if (db != null) {
        try {
          raw =
              (await db
                      .customSelect(
                        'SELECT payload FROM library_indexes WHERE library_id = ? AND kind = ?',
                        variables: [Variable(id), Variable(kind)],
                      )
                      .getSingleOrNull())
                  ?.read<String>('payload');
        } catch (error) {
          Logger.warnWithTag('INDEX', 'index read failed', error);
        }
      }
      final names = rows.map(_name).toList(growable: false);
      final (index, encoded) = await compute(_indexNames, (
        names,
        raw,
      ), debugLabel: 'index-$kind');
      if (encoded != null && db != null && identical(_latest[key], ticket)) {
        try {
          // A library may have been deleted while the worker was running.
          await db.customStatement(
            '''INSERT OR REPLACE INTO library_indexes (library_id, kind, payload)
            SELECT id, ?, ? FROM music_libraries WHERE id = ?''',
            [kind, encoded, id],
          );
        } catch (error) {
          Logger.warnWithTag('INDEX', 'index write failed', error);
        }
      }
      return index;
    } finally {
      if (identical(_latest[key], ticket)) _latest.remove(key);
    }
  }
}

final catalogIndexProvider = FutureProvider.autoDispose
    .family<LibraryIndex, List<Object>>((ref, rows) {
      final id =
          ref.watch(activeLibraryProvider.select((lib) => lib?.id)) ?? '';
      return ref.watch(libraryIndexStoreProvider).load(id, rows);
    });

typedef SongOrderRequest = ({
  List<Song> songs,
  SongSortOption sort,
  bool stable,
});
List<int> _songOrder((SongOrderRequest, List<String>?) input) {
  final (request, pinyin) = input;
  final songs = request.songs;
  final compare = songComparator(
    request.sort,
    cachedPinyin: pinyin == null
        ? null
        : {
            for (var i = 0; i < songs.length; i++)
              songs[i].title: pinyin[i].toLowerCase(),
          },
  );
  final order = List.generate(songs.length, (i) => i, growable: false);
  order.sort((a, b) {
    final result = compare(songs[a], songs[b]);
    return result == 0 && request.stable ? a.compareTo(b) : result;
  });
  return order;
}

// Each request is bound to one list identity and sort option. Riverpod drops
// obsolete results on a library change or rapid re-sorting.
final songOrderProvider = FutureProvider.autoDispose
    .family<List<int>, SongOrderRequest>((ref, request) async {
      final keys = request.stable
          ? null
          : await ref.watch(catalogIndexProvider(request.songs).future);
      return compute(_songOrder, (
        request,
        keys?.pinyin,
      ), debugLabel: 'song-order');
    });
