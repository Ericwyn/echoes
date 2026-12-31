import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart' show compute;
import 'package:uuid/uuid.dart';

import '../../data/sources/database/app_database.dart';
import '../../data/sources/local_storage.dart';
import 'playback_queue_state.dart';

String _encodeQueue(PlaybackQueueState queue) =>
    jsonEncode(queue.toJson()..remove('currentEntryId'));

PlaybackQueueState? _decodeQueue((String, String?) input) {
  final map = jsonDecode(input.$1) as Map<String, dynamic>;
  map['currentEntryId'] = input.$2;
  return PlaybackQueueState.fromJson(map);
}

/// Owned by one player. The player's serialized save loop keeps writes in order.
/// Library IDs and generations guard against mixing cursors and queue snapshots.
class PlaybackSessionStore {
  PlaybackSessionStore(this._db);
  final AppDatabase? _db;
  PlaybackQueueState? _committed;
  String? _library;
  String? _generation;

  Future<void> save(
    String? libraryId,
    PlaybackQueueState queue,
    Map<String, dynamic> fields,
  ) async {
    final id = libraryId?.trim() ?? '';
    if (queue.isEmpty) return clear(id);
    final cursor = <String, dynamic>{
      ...fields,
      'version': 2,
      'libraryId': id.isEmpty ? null : id,
      'currentEntryId': queue.currentEntryId,
    };
    final previous = _committed;
    // Cursor-only moves share all immutable collections, including across
    // duplicate songs. revision alone cannot detect metadata replacements.
    final same =
        _library == id &&
        previous != null &&
        identical(queue.entries, previous.entries) &&
        identical(queue.baseOrder, previous.baseOrder) &&
        identical(queue.playOrder, previous.playOrder);
    final db = _db;
    if (same) {
      if (db == null || id.isEmpty) {
        await LocalStorage.savePlaybackCursor(id, _generation!, cursor);
      } else {
        final count = await db.customUpdate(
          'UPDATE playback_cursors SET payload = ? WHERE library_id = ? AND generation = ?',
          variables: [
            Variable(jsonEncode(cursor)),
            Variable(id),
            Variable(_generation!),
          ],
        );
        if (count != 1) {
          throw StateError('Playback session replaced or deleted');
        }
      }
      return;
    }
    final generation = const Uuid().v4();
    if (db == null || id.isEmpty) {
      // The web Drift connection is in-memory only. Keep a durable snapshot
      // in preferences and link the small progress record to its generation.
      await LocalStorage.savePlaybackSession({
        ...queue.toJson(),
        ...cursor,
        'generation': generation,
      }, libraryId: id);
    } else {
      final payload = queue.length >= 500
          ? await compute(
              _encodeQueue,
              queue,
              debugLabel: 'encode-playback-queue',
            )
          : _encodeQueue(queue);
      await db.transaction(() async {
        await db.customStatement(
          'INSERT OR REPLACE INTO playback_queues (library_id, generation, payload) VALUES (?, ?, ?)',
          [id, generation, payload],
        );
        await db.customStatement(
          'INSERT OR REPLACE INTO playback_cursors (library_id, generation, payload) VALUES (?, ?, ?)',
          [id, generation, jsonEncode(cursor)],
        );
      });
    }
    _committed = queue;
    _library = id;
    _generation = generation;
    // Never remove the migration source before the transaction commits.
    if (db != null && id.isNotEmpty) {
      await LocalStorage.clearPlaybackSession(libraryId: id);
    }
  }

  Future<({Map<String, dynamic> fields, PlaybackQueueState? queue})?> read(
    String? libraryId,
  ) async {
    final id = libraryId?.trim() ?? '';
    final db = _db;
    if (db != null && id.isNotEmpty) {
      final row = await db
          .customSelect(
            '''
        SELECT q.generation, q.payload AS items, c.payload AS cursor
        FROM playback_queues q JOIN playback_cursors c USING (library_id, generation)
        WHERE q.library_id = ?
      ''',
            variables: [Variable(id)],
          )
          .getSingleOrNull();
      if (row != null) {
        final fields =
            jsonDecode(row.read<String>('cursor')) as Map<String, dynamic>;
        if (fields['libraryId'] != id) {
          throw StateError('Invalid session scope');
        }
        final input = (
          row.read<String>('items'),
          fields['currentEntryId'] as String?,
        );
        final queue = input.$1.length >= 128 * 1024
            ? await compute(
                _decodeQueue,
                input,
                debugLabel: 'decode-playback-queue',
              )
            : _decodeQueue(input);
        if (queue == null) {
          throw const FormatException('Invalid stored playback queue');
        }
        _library = id;
        _generation = row.read<String>('generation');
        _committed = queue;
        return (fields: fields, queue: queue);
      }
    }
    final legacy = await LocalStorage.getPlaybackSession(libraryId: id);
    return legacy == null ? null : (fields: legacy, queue: null);
  }

  Future<void> clear(String? libraryId) async {
    final id = libraryId?.trim() ?? '';
    final db = _db;
    if (id == _library) _committed = null;
    await LocalStorage.clearPlaybackSession(libraryId: id);
    if (db != null && id.isNotEmpty) {
      await db.transaction(() async {
        await db.customStatement(
          'DELETE FROM playback_cursors WHERE library_id = ?',
          [id],
        );
        await db.customStatement(
          'DELETE FROM playback_queues WHERE library_id = ?',
          [id],
        );
      });
    }
  }
}
