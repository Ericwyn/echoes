import 'package:drift/drift.dart';
import '../models/download_task.dart';
import '../models/song.dart';
import '../sources/database/app_database.dart';

/// 下载任务仓库（Drift CRUD）
class DownloadRepository {
  final AppDatabase _db;

  DownloadRepository(this._db);

  /// 创建下载任务
  Future<void> createTask(DownloadTask task) async {
    await _db
        .into(_db.downloadTasks)
        .insert(
          DownloadTasksCompanion.insert(
            id: task.id,
            libraryId: task.libraryId,
            songId: task.songId,
            title: task.title,
            artist: Value(task.artist),
            album: Value(task.album),
            coverArt: Value(task.coverArt),
            duration: Value(task.duration),
            suffix: Value(task.suffix),
            bitRate: Value(task.bitRate),
            contentType: Value(task.contentType),
            serverPath: Value(task.serverPath),
            albumId: Value(task.albumId),
            artistId: Value(task.artistId),
            starred: Value(task.starred),
            filePath: Value(task.filePath),
            fileSize: Value(task.fileSize),
            status: Value(task.status.name),
            progress: Value(task.progress),
            errorMessage: Value(task.errorMessage),
            createdAt: task.createdAt,
            completedAt: Value(task.completedAt),
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }

  /// 查询所有任务（按创建时间倒序）
  Future<List<DownloadTask>> getAllTasks() async {
    final rows = await (_db.select(
      _db.downloadTasks,
    )..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();
    return rows.map(_rowToTask).toList();
  }

  /// 查询指定音乐库的任务
  Future<List<DownloadTask>> getTasksByLibrary(
    String libraryId, {
    bool completedOnly = false,
  }) async {
    final query = _db.select(_db.downloadTasks)
      ..where((t) => t.libraryId.equals(libraryId))
      ..orderBy([
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.asc(t.id),
      ]);
    if (completedOnly) {
      query.where((t) => t.status.isIn(['completed', 'archived']));
    }
    return (await query.get()).map(_rowToTask).toList();
  }

  /// 按 songId + libraryId 查询
  Future<DownloadTask?> getTaskBySongId(String songId, String libraryId) async {
    final row =
        await (_db.select(_db.downloadTasks)..where(
              (t) => t.songId.equals(songId) & t.libraryId.equals(libraryId),
            ))
            .getSingleOrNull();
    return row != null ? _rowToTask(row) : null;
  }

  // Only the caller that still owns this paused/failed row may restart it.
  Future<int> restart(DownloadTask task, Song song) {
    return (_db.update(_db.downloadTasks)..where(
          (t) =>
              t.id.equals(task.id) &
              t.libraryId.equals(task.libraryId) &
              t.songId.equals(song.id) &
              t.status.equals(task.status.name),
        ))
        .write(
          DownloadTasksCompanion(
            title: Value(song.title),
            artist: Value(song.artist),
            album: Value(song.album),
            artistId: Value(song.artistId),
            albumId: Value(song.albumId),
            starred: Value(song.starred),
            serverPath: Value(song.path),
            coverArt: Value(song.coverArt ?? task.coverArt),
            duration: Value(song.duration),
            suffix: Value(song.suffix ?? task.suffix),
            bitRate: Value(song.bitRate),
            contentType: Value(song.contentType),
            fileSize: Value(song.size),
            filePath: const Value(null),
            completedAt: const Value(null),
            errorMessage: const Value(null),
            status: const Value('pending'),
            progress: const Value(0),
          ),
        );
  }

  Future<void> restoreCompleted(String libraryId, {String? taskId}) async {
    final query = _db.update(_db.downloadTasks)
      ..where(
        (t) => t.libraryId.equals(libraryId) & t.status.equals('archived'),
      );
    if (taskId != null) query.where((t) => t.id.equals(taskId));
    await query.write(const DownloadTasksCompanion(status: Value('completed')));
  }

  Future<void> saveFavorite(String libraryId, String songId, bool value) async {
    await (_db.update(_db.downloadTasks)..where(
          (t) => t.libraryId.equals(libraryId) & t.songId.equals(songId),
        ))
        .write(DownloadTasksCompanion(starred: Value(value)));
  }

  Future<void> savePlaybackMetadata(String libraryId, Song song) =>
      _db.transaction(() async {
        final task = await getTaskBySongId(song.id, libraryId);
        if (task == null || task.status != DownloadTaskStatus.completed) return;
        final path = song.path ?? task.serverPath;
        final albumId = song.albumId ?? task.albumId;
        final artistId = song.artistId ?? task.artistId;
        if (task.serverPath == path &&
            task.albumId == albumId &&
            task.artistId == artistId &&
            task.starred == song.starred) {
          return;
        }
        await (_db.update(_db.downloadTasks)..where(
              (t) =>
                  t.id.equals(task.id) &
                  t.status.isIn(['completed', 'archived']),
            ))
            .write(
              DownloadTasksCompanion(
                serverPath: Value(path),
                artistId: Value(artistId),
                albumId: Value(albumId),
                starred: Value(song.starred),
              ),
            );
      });

  /// Intermediate checkpoints are not list mutations. The UI observes progress
  /// through the throttled stream; terminal status writes still notify Drift.
  Future<int> checkpoint(String id, double progress) => _db.customUpdate(
    "UPDATE download_tasks SET progress=? WHERE id=? AND status='downloading'",
    variables: [Variable(progress), Variable(id)],
    updates: const {},
  );

  /// 更新任务状态和进度
  Future<int> updateTask({
    DownloadTaskStatus? onlyIf,
    required String taskId,
    DownloadTaskStatus? status,
    double? progress,
    String? coverArt,
    String? filePath,
    int? fileSize,
    String? errorMessage,
    int? completedAt,
  }) async {
    final query = _db.update(_db.downloadTasks)
      ..where((t) => t.id.equals(taskId));
    if (onlyIf != null) query.where((t) => t.status.equals(onlyIf.name));
    return query.write(
      DownloadTasksCompanion(
        status: status != null ? Value(status.name) : const Value.absent(),
        progress: progress != null ? Value(progress) : const Value.absent(),
        coverArt: coverArt != null ? Value(coverArt) : const Value.absent(),
        filePath: filePath != null ? Value(filePath) : const Value.absent(),
        fileSize: fileSize != null ? Value(fileSize) : const Value.absent(),
        errorMessage:
            errorMessage != null ||
                status == DownloadTaskStatus.downloading ||
                status == DownloadTaskStatus.completed
            ? Value(errorMessage)
            : const Value.absent(),
        completedAt: completedAt != null
            ? Value(completedAt)
            : const Value.absent(),
      ),
    );
  }

  /// 删除任务
  Future<void> deleteTask(String taskId) async {
    await (_db.delete(
      _db.downloadTasks,
    )..where((t) => t.id.equals(taskId))).go();
  }

  Future<DownloadTask?> getTask(String id, String libraryId) async {
    final row =
        await (_db.select(_db.downloadTasks)
              ..where((t) => t.id.equals(id) & t.libraryId.equals(libraryId)))
            .getSingleOrNull();
    return row == null ? null : _rowToTask(row);
  }

  Future<void> changeStatus(
    String libraryId,
    List<DownloadTaskStatus> from,
    DownloadTaskStatus to,
  ) async {
    await (_db.update(_db.downloadTasks)..where(
          (t) =>
              t.libraryId.equals(libraryId) &
              t.status.isIn(from.map((s) => s.name)),
        ))
        .write(DownloadTasksCompanion(status: Value(to.name)));
  }

  // Archiving removes history only. The same row still indexes the local file.
  Future<void> clearCompleted(String libraryId) async {
    await (_db.update(_db.downloadTasks)..where(
          (t) => t.libraryId.equals(libraryId) & t.status.equals('completed'),
        ))
        .write(const DownloadTasksCompanion(status: Value('archived')));
  }

  Future<List<DownloadTask>> getPendingTasks(
    String libraryId,
    int limit,
  ) async {
    final rows =
        await (_db.select(_db.downloadTasks)
              ..where(
                (t) =>
                    t.libraryId.equals(libraryId) & t.status.equals('pending'),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)])
              ..limit(limit))
            .get();
    return rows.map(_rowToTask).toList();
  }

  Stream<List<DownloadTask>> watchTasks(String libraryId) {
    return (_db.select(_db.downloadTasks)
          ..where(
            (t) =>
                t.libraryId.equals(libraryId) &
                t.status.equals('archived').not(),
          )
          ..orderBy([
            (t) => OrderingTerm.desc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .watch()
        .map((rows) => rows.map(_rowToTask).toList());
  }

  Stream<int> watchCompletedCount(String libraryId) {
    final table = _db.downloadTasks;
    final count = table.id.count();
    return (_db.selectOnly(table)
          ..addColumns([count])
          ..where(
            table.libraryId.equals(libraryId) &
                table.status.isIn(['completed', 'archived']),
          ))
        .watchSingle()
        .map((row) => row.read(count) ?? 0)
        .distinct();
  }

  DownloadTask _rowToTask(DownloadTaskData row) {
    return DownloadTask(
      id: row.id,
      libraryId: row.libraryId,
      songId: row.songId,
      title: row.title,
      artist: row.artist,
      album: row.album,
      coverArt: row.coverArt,
      duration: row.duration,
      suffix: row.suffix,
      bitRate: row.bitRate,
      contentType: row.contentType,
      serverPath: row.serverPath,
      albumId: row.albumId,
      artistId: row.artistId,
      starred: row.starred,
      filePath: row.filePath,
      fileSize: row.fileSize,
      status: row.status == 'archived'
          ? DownloadTaskStatus.completed
          : DownloadTaskStatusExt.fromString(row.status),
      progress: row.progress,
      errorMessage: row.errorMessage,
      createdAt: row.createdAt,
      completedAt: row.completedAt,
    );
  }
}
