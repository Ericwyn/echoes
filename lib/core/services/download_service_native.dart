import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../../data/models/audio_quality.dart';
import '../../data/models/download_task.dart';
import '../../data/repositories/cover_repository.dart';
import '../../data/models/song.dart';
import '../../data/repositories/download_repository.dart';
import '../../data/sources/subsonic_api_client.dart';
import '../utils/cover_ref_security.dart';
import '../utils/logger.dart';
import 'audio_cache_service.dart';
import 'audio_file_validation.dart';
import 'download_transfer.dart';
import 'cover_cache_policy.dart';
import 'storage_permission_service.dart';
import '../utils/download_path_utils.dart';

/// 下载服务 — 队列管理 + 并发控制
class DownloadService {
  static const _logTag = 'DOWNLOAD';
  final Dio _dio;
  final SubsonicApiClient _apiClient;
  final DownloadRepository _repository;
  final CoverRepository Function() _coverRepository;
  final Future<Song?> Function(String)? _refreshSong;
  final AudioCacheService Function() _cacheService;
  final int maxConcurrent;

  final _activeDownloads = <String, CancelToken>{};
  final _coverEnsuring = <String>{};
  final _progressController = StreamController<Map<String, double>>.broadcast();
  final _progress = <String, double>{};
  bool _queuePaused = false;
  int _pauseGeneration = 0;

  final String libraryId;
  final void Function()? onFilesChanged;
  bool _disposed = false;
  bool _scheduling = false;
  bool _reschedule = false;
  Timer? _emitTimer;
  final _workers = <String, Future<void>>{};
  late final Future<void> initialized;

  DownloadService({
    required Dio dio,
    required SubsonicApiClient apiClient,
    required DownloadRepository repository,
    required CoverRepository Function() coverRepository,
    required AudioCacheService Function() cacheService,
    Future<Song?> Function(String)? refreshSong,
    required this.libraryId,
    this.onFilesChanged,
    Future<void>? previousShutdown,
    this.maxConcurrent = 3,
  }) : _dio = dio,
       _apiClient = apiClient,
       _repository = repository,
       _refreshSong = refreshSong,
       _coverRepository = coverRepository,
       _cacheService = cacheService {
    initialized = _recover(previousShutdown);
  }

  bool get _current =>
      !_disposed && libraryId.isNotEmpty && _apiClient.library?.id == libraryId;
  Future<void> _recover(Future<void>? previous) async {
    await previous;
    if (!_current) return;
    try {
      // No worker of an older service may still be writing the same partial.
      await _repository.changeStatus(libraryId, [
        DownloadTaskStatus.downloading,
      ], DownloadTaskStatus.pending);
      _processQueue();
    } catch (e) {
      Logger.warnWithTag(_logTag, 'download recovery failed', e);
    }
  }

  Stream<Map<String, double>> get progressStream => _progressController.stream;
  int get activeCount => _activeDownloads.length;

  Future<void> enqueue(Song song, {required String libraryId}) async {
    await initialized;
    if (!_current || libraryId != this.libraryId) return;
    if (Platform.isAndroid &&
        !await StoragePermissionService.ensureStoragePermission()) {
      throw Exception('需要存储权限才能下载音乐');
    }
    final existing = await _repository.getTaskBySongId(song.id, libraryId);
    if (!_current) return;
    if (existing != null) {
      if (existing.status == DownloadTaskStatus.completed) {
        if (await getDownloadedPath(song.id, libraryId) != null) {
          if (_current) {
            await _repository.restoreCompleted(libraryId, taskId: existing.id);
          }
          return;
        }
        if (!_current) return;
        await _repository.deleteTask(existing.id);
      } else {
        if (existing.status == DownloadTaskStatus.failed ||
            existing.status == DownloadTaskStatus.paused) {
          await _resume(existing.id, song);
        }
        return;
      }
    }
    if (!_current) return;
    // Existing paused rows stay paused; a new explicit download can run.
    _queuePaused = false;
    await _repository.createTask(
      DownloadTask(
        id: const Uuid().v4(),
        libraryId: libraryId,
        songId: song.id,
        title: song.title,
        artist: song.artist,
        album: song.album,
        coverArt: song.coverArt,
        duration: song.duration,
        suffix: song.suffix,
        bitRate: song.bitRate,
        contentType: song.contentType,
        fileSize: song.size,
        serverPath: song.path,
        artistId: song.artistId,
        albumId: song.albumId,
        starred: song.starred,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    _processQueue();
  }

  Future<void> enqueueBatch(
    List<Song> songs, {
    required String libraryId,
  }) async {
    for (final song in songs) {
      if (!_current) break;
      await enqueue(song, libraryId: libraryId);
    }
  }

  Future<void> pause(String taskId) async {
    await initialized;
    if (!_current) return;
    final task = await _repository.getTask(taskId, libraryId);
    if (!_current ||
        task == null ||
        (task.status != DownloadTaskStatus.pending &&
            task.status != DownloadTaskStatus.downloading)) {
      return;
    }
    _activeDownloads[taskId]?.cancel('paused');
    await _repository.updateTask(
      taskId: taskId,
      onlyIf: DownloadTaskStatus.pending,
      status: DownloadTaskStatus.paused,
    );
    await _workers[taskId];
    await _repository.updateTask(
      taskId: taskId,
      onlyIf: DownloadTaskStatus.downloading,
      status: DownloadTaskStatus.paused,
    );
  }

  Future<void> resume(String taskId) => _resume(taskId, null);

  final _restarting = <String>{};
  Future<void> _resume(String taskId, Song? fresh) async {
    if (!_restarting.add(taskId)) return;
    try {
      await _resumeOnce(taskId, fresh);
    } finally {
      _restarting.remove(taskId);
    }
  }

  Future<void> _resumeOnce(String taskId, Song? fresh) async {
    final generation = _pauseGeneration;
    await initialized;
    await _workers[taskId];
    if (!_current) return;
    final task = await _repository.getTask(taskId, libraryId);
    if (!_current ||
        task == null ||
        (task.status != DownloadTaskStatus.paused &&
            task.status != DownloadTaskStatus.failed)) {
      return;
    }
    if (fresh == null &&
        task.status == DownloadTaskStatus.failed &&
        _refreshSong != null) {
      try {
        fresh = await _refreshSong(
          task.songId,
        ).timeout(const Duration(seconds: 6));
      } on Exception {
        /* Retry the existing request if metadata is offline. */
      }
    }
    if (!_current ||
        generation != _pauseGeneration ||
        (fresh != null && fresh.id != task.songId)) {
      return;
    }
    if (fresh != null) {
      if (fresh.size != task.fileSize ||
          (fresh.suffix != null && fresh.suffix != task.suffix) ||
          fresh.path != task.serverPath) {
        final oldPath = await _getSavePath(
          libraryId,
          task.songId,
          task.suffix ?? 'mp3',
        );
        if (!_current) return;
        await _deleteIfPresent(File('$oldPath.part.etag'));
        await _deleteIfPresent(File('$oldPath.part'));
      }
      if (!_current || generation != _pauseGeneration) return;
      await _repository.restart(task, fresh);
    } else {
      await _repository.updateTask(
        taskId: taskId,
        onlyIf: task.status,
        status: DownloadTaskStatus.pending,
      );
    }
    if (generation != _pauseGeneration) return;
    _queuePaused = false;
    _processQueue();
  }

  Future<void> cancel(String taskId) async {
    await pause(taskId);
    if (!_current) return;
    final task = await _repository.getTask(taskId, libraryId);
    if (task == null || !_current) return;
    final path = await _getSavePath(
      task.libraryId,
      task.songId,
      task.suffix ?? 'mp3',
    );
    final filePath = task.filePath;
    if (filePath != null && await _isManagedDownloadFilePath(filePath)) {
      await _deleteIfPresent(File(filePath));
    }
    await _deleteIfPresent(File('$path.part'));
    await _deleteIfPresent(File('$path.part.etag'));
    await _repository.deleteTask(task.id);
    if (_current) onFilesChanged?.call();
  }

  Future<void> _deleteIfPresent(File file) async {
    if (await file.exists()) await file.delete();
  }

  Future<void> restoreCompleted() async {
    if (_current) await _repository.restoreCompleted(libraryId);
  }

  Future<void> clearCompleted() async {
    if (_current) await _repository.clearCompleted(libraryId);
  }

  Future<void> pauseAll() async {
    await initialized;
    if (!_current) return;
    _pauseGeneration++;
    _queuePaused = true;
    for (final token in _activeDownloads.values.toList()) {
      token.cancel('paused');
    }
    await Future.wait(_workers.values.toList());
    await _repository.changeStatus(libraryId, [
      DownloadTaskStatus.downloading,
      DownloadTaskStatus.pending,
    ], DownloadTaskStatus.paused);
  }

  Future<void> resumeAll() async {
    await initialized;
    if (!_current) return;
    await _repository.changeStatus(libraryId, [
      DownloadTaskStatus.paused,
    ], DownloadTaskStatus.pending);
    _queuePaused = false;
    _processQueue();
  }

  Future<bool> isDownloaded(String songId, String libraryId) async =>
      await getDownloadedPath(songId, libraryId) != null;

  Future<String?> getDownloadedPath(String songId, String libraryId) async {
    if (!_current || libraryId != this.libraryId) return null;
    final task = await _repository.getTaskBySongId(songId, libraryId);
    final path = task?.filePath;
    if (task?.status != DownloadTaskStatus.completed ||
        path == null ||
        !await _isManagedDownloadFilePath(path)) {
      return null;
    }
    return await _intact(task!) && _current ? path : null;
  }

  Future<bool> _intact(DownloadTask task) async {
    final stat = await File(task.filePath!).stat();
    return stat.type == FileSystemEntityType.file &&
        stat.size > 0 &&
        (task.fileSize == null || task.fileSize == stat.size);
  }

  void _processQueue() async {
    if (_scheduling) {
      _reschedule = true;
      return;
    }
    if (!_current || _queuePaused || activeCount >= maxConcurrent) return;
    _scheduling = true;
    try {
      final pending = await _repository.getPendingTasks(
        libraryId,
        maxConcurrent,
      );
      for (final task in pending) {
        if (!_current || _queuePaused || activeCount >= maxConcurrent) break;
        if (_activeDownloads.containsKey(task.id)) continue;
        final token = CancelToken();
        _activeDownloads[task.id] = token;
        _workers[task.id] = _startDownload(task, token)
            .catchError((Object e) {
              Logger.warnWithTag(
                _logTag,
                'failed to update download ${task.id}',
                e,
              );
            })
            .whenComplete(() {
              _workers.remove(task.id);
              _activeDownloads.remove(task.id);
              _progress.remove(task.id);
              _emitProgress();
              _processQueue();
            });
      }
    } catch (e) {
      Logger.warnWithTag(_logTag, 'failed to process download queue', e);
    } finally {
      _scheduling = false;
      if (_reschedule) {
        _reschedule = false;
        _processQueue();
      }
    }
  }

  void _emitProgress() {
    if (_disposed) return;
    _emitTimer ??= Timer(const Duration(milliseconds: 150), () {
      _emitTimer = null;
      if (!_disposed) _progressController.add(Map.of(_progress));
    });
  }

  // A cached stream is not necessarily the original, even when labeled
  // original (e.g. forced transcoding). Require source size and format too.
  Future<int?> _copyOriginal(DownloadTask task, File partial) async {
    if ((task.fileSize ?? 0) <= 0 || task.suffix == null) return null;
    try {
      final entry = await _cacheService().lookupCacheEntry(
        songId: task.songId,
        libraryId: libraryId,
        quality: AudioQualityLevel.original,
        exact: true,
      );
      if (entry == null ||
          entry.fileSize != task.fileSize ||
          entry.filePath == partial.path) {
        return null;
      }
      await _deleteIfPresent(File('${partial.path}.etag'));
      await File(entry.filePath).copy(partial.path);
      return await validateAudioFile(
        partial,
        expectedSize: task.fileSize,
        originalSuffix: task.suffix,
        requireKnownFormat: true,
      );
    } on Exception {
      return null;
    }
  }

  Future<void> _startDownload(DownloadTask task, CancelToken token) async {
    bool owns() =>
        _current &&
        task.libraryId == libraryId &&
        !token.isCancelled &&
        !_queuePaused;
    var bucket = 0;
    Future<void> writes = Future.value();
    void report(int received, int total) {
      if (!owns()) return;
      final value = (received / total).clamp(0.0, 1.0);
      _progress[task.id] = value;
      _emitProgress();
      final next = (value * 10).floor();
      if (next <= bucket || next >= 10) return;
      bucket = next;
      writes = writes
          .then((_) async {
            if (owns()) {
              await _repository.checkpoint(task.id, value);
            }
          })
          .catchError((Object e) {
            Logger.warnWithTag(_logTag, 'progress save failed', e);
          });
    }

    final claimed = await _repository.updateTask(
      taskId: task.id,
      onlyIf: DownloadTaskStatus.pending,
      status: DownloadTaskStatus.downloading,
      progress: 0,
    );
    if (claimed != 1) return;
    try {
      if (!owns()) return;
      final path = await _getSavePath(
        libraryId,
        task.songId,
        task.suffix ?? 'mp3',
      );
      final partial = File('$path.part');
      await partial.parent.create(recursive: true);
      if (!owns()) return;
      int? size = await _copyOriginal(task, partial);
      for (var attempt = 0; size == null && owns(); attempt++) {
        try {
          final url = _apiClient.getDownloadUrl(task.songId);
          final addresses = _apiClient.library!.addresses;
          if (url.isEmpty ||
              (addresses.isNotEmpty &&
                  !addresses.any(
                    (a) => a.url == _apiClient.dio.options.baseUrl,
                  ))) {
            throw TimeoutException('音乐库地址尚未就绪');
          }
          size = await transferOriginal(
            dio: _dio,
            url: url,
            partial: partial,
            token: token,
            suffix: task.suffix,
            originalSize: task.fileSize,
            onProgress: report,
          );
        } catch (e) {
          if (!owns()) return;
          final transient =
              e is TimeoutException ||
              e is SocketException ||
              e is HttpException ||
              e is DioException &&
                  (e.response == null ||
                      (e.response?.statusCode ?? 0) >= 500 ||
                      e.response?.statusCode == 429);
          if (e is FormatException) {
            await _deleteIfPresent(partial);
            await _deleteIfPresent(File('${partial.path}.etag'));
          }
          if (!transient || attempt >= 2) rethrow;
          await Future.any([
            token.whenCancel,
            Future<void>.delayed(Duration(seconds: 1 << attempt)),
          ]);
        }
      }
      await writes;
      if (!owns() || size == null) return;
      await partial.rename(path);
      // Finish the publication even if a pause arrived during the rename.
      // A replacement service waits for this worker before reclaiming jobs.
      final completed = await _repository.updateTask(
        taskId: task.id,
        onlyIf: DownloadTaskStatus.downloading,
        status: DownloadTaskStatus.completed,
        progress: 1,
        filePath: path,
        fileSize: size,
        completedAt: DateTime.now().millisecondsSinceEpoch,
      );
      if (completed == 1 && _current) onFilesChanged?.call();
    } catch (e) {
      await writes;
      if (!owns()) return;
      Logger.warnWithTag(
        _logTag,
        'download failed task=${task.id} type=${e.runtimeType}',
      );
      await _repository.updateTask(
        taskId: task.id,
        onlyIf: DownloadTaskStatus.downloading,
        status: DownloadTaskStatus.failed,
        progress: _progress[task.id] ?? 0,
        errorMessage: e is FormatException ? e.message : '下载失败，请重试',
      );
    } finally {
      if (token.isCancelled) {
        await writes;
        await _repository.updateTask(
          taskId: task.id,
          onlyIf: DownloadTaskStatus.downloading,
          status: _disposed
              ? DownloadTaskStatus.pending
              : DownloadTaskStatus.paused,
          progress: _progress[task.id] ?? 0,
        );
      }
    }
  }

  /// 获取文件保存路径
  /// Android: External Music app directory / Echoes / {libraryId} / {songId}.suffix
  /// iOS: Documents / echo_downloads / {libraryId} / {songId}.suffix
  Future<String> _getSavePath(
    String libraryId,
    String songId,
    String suffix,
  ) async {
    final rootDir = await _getDownloadRootDir();
    return buildDownloadFilePath(
      rootDir: rootDir.path,
      libraryId: libraryId,
      songId: songId,
      suffix: suffix,
    );
  }

  /// 获取下载根目录
  Future<Directory> _getDownloadRootDir() async {
    if (!kIsWeb && Platform.isAndroid) {
      final musicDirs = await getExternalStorageDirectories(
        type: StorageDirectory.music,
      );
      final musicDir =
          musicDirs?.firstOrNull?.path ?? '/storage/emulated/0/Music';
      return Directory(p.join(musicDir, 'Echoes'));
    }
    final appDir = await getApplicationDocumentsDirectory();
    return Directory(p.join(appDir.path, 'echo_downloads'));
  }

  /// 获取下载目录路径（供 UI 展示）
  Future<String> getDownloadDir() async {
    final dir = await _getDownloadRootDir();
    return dir.path;
  }

  Future<bool> _isManagedDownloadFilePath(String filePath) async {
    final rootDirs = await _getManagedDownloadRootPaths();
    return rootDirs.any(
      (rootDir) => isPathWithinRoot(rootDir: rootDir, candidatePath: filePath),
    );
  }

  Future<List<String>> _getManagedDownloadRootPaths() async {
    final rootDirs = <String>[(await _getDownloadRootDir()).path];

    if (!kIsWeb && Platform.isAndroid) {
      const legacyPublicMusicDir = '/storage/emulated/0/Music/Echoes';
      if (!rootDirs.any((rootDir) => p.equals(rootDir, legacyPublicMusicDir))) {
        rootDirs.add(legacyPublicMusicDir);
      }
    }

    return rootDirs;
  }

  /// 为历史已完成任务补齐封面缓存（可在列表渲染时触发）
  Future<void> ensureTaskCoverCached(DownloadTask task) async {
    if (!_current ||
        task.libraryId != libraryId ||
        task.status != DownloadTaskStatus.completed) {
      return;
    }
    if (_coverEnsuring.contains(task.id)) return;

    _coverEnsuring.add(task.id);
    try {
      final currentCover = task.coverArt?.trim();
      Logger.infoWithTag(
        _logTag,
        'ensureCover start title="${task.title}" songId=${task.songId} coverRef=${currentCover ?? "-"}',
      );
      final resolvedCoverRef = await _resolvePreferredCoverRef(task);
      if (_current &&
          resolvedCoverRef != null &&
          resolvedCoverRef != currentCover) {
        await _repository.updateTask(
          taskId: task.id,
          coverArt: resolvedCoverRef,
        );
        Logger.infoWithTag(
          _logTag,
          'ensureCover done title="${task.title}" songId=${task.songId} cover=$resolvedCoverRef',
        );
      } else {
        Logger.debugWithTag(
          _logTag,
          'ensureCover unchanged title="${task.title}" songId=${task.songId} cover=${currentCover ?? "-"}',
        );
      }
    } catch (e) {
      Logger.warnWithTag(
        _logTag,
        'ensureCover failed title="${task.title}" songId=${task.songId}',
        e,
      );
    } finally {
      _coverEnsuring.remove(task.id);
    }
  }

  Future<String?> _resolvePreferredCoverRef(DownloadTask task) async {
    final rawCoverRef = task.coverArt?.trim();
    final hasRawCoverRef = rawCoverRef != null && rawCoverRef.isNotEmpty;
    final artist = (task.artist ?? '').trim();
    final album = task.album?.trim();

    // Trusted URLs are kept for external providers, but Subsonic cover URLs
    // are migrated back to their stable coverArt id.
    if (hasRawCoverRef && isTrustedCoverUrlRef(rawCoverRef)) {
      final trustedUrl = extractTrustedCoverUrl(rawCoverRef);
      final trustedUri = Uri.tryParse(trustedUrl ?? '');
      final subsonicCoverArtId = trustedUri == null
          ? null
          : CoverCachePolicy.subsonicCoverArtIdFromUrl(trustedUri);
      return subsonicCoverArtId ?? rawCoverRef;
    }

    final coverLookupId =
        (hasRawCoverRef && isSafeServerCoverArtId(rawCoverRef))
        ? rawCoverRef
        : task.songId;

    Logger.infoWithTag(
      _logTag,
      'cover resolve start title="${task.title}" songId=${task.songId} lookupId=$coverLookupId',
    );

    String? startAfterSourceId;
    while (true) {
      if (!_current) return null;
      final result = await _coverRepository().getCoverUrlWithSource(
        artist: artist,
        album: album,
        coverArtId: coverLookupId,
        size: 800,
        startAfterSourceId: startAfterSourceId,
      );

      if (result == null) {
        Logger.infoWithTag(
          _logTag,
          'cover resolve miss title="${task.title}" songId=${task.songId}',
        );
        return null;
      }

      if (result.sourceId == 'subsonic') {
        final isDefault = await _isLikelyDefaultNavidromeCover(result.url);
        if (isDefault) {
          Logger.infoWithTag(
            _logTag,
            'cover resolve skip source=subsonic title="${task.title}" songId=${task.songId} reason=navidrome_default',
          );
          startAfterSourceId = result.sourceId;
          continue;
        }
        final stableCoverArtId = sanitizeServerCoverArtId(coverLookupId);
        if (stableCoverArtId != null) return stableCoverArtId;
      }

      Logger.infoWithTag(
        _logTag,
        'cover resolve hit source=${result.sourceId} title="${task.title}" songId=${task.songId} url=${result.url}',
      );
      final trustedCoverRef = tryToTrustedCoverUrlRef(result.url);
      if (trustedCoverRef != null) {
        return trustedCoverRef;
      }

      Logger.warnWithTag(
        _logTag,
        'skip unsafe cover url source=${result.sourceId} title="${task.title}" songId=${task.songId} url=${result.url}',
      );
      return null;
    }
  }

  Future<bool> _isLikelyDefaultNavidromeCover(String coverUrl) async {
    try {
      final response = await _dio.head(
        coverUrl,
        options: Options(
          followRedirects: false,
          validateStatus: (status) => status != null && status >= 200,
          receiveTimeout: const Duration(seconds: 10),
          sendTimeout: const Duration(seconds: 10),
        ),
      );

      final marker = [
        response.headers.value('location'),
        response.headers.value(Headers.contentTypeHeader),
        response.realUri.toString(),
      ].whereType<String>().join(' ').toLowerCase();

      final statusCode = response.statusCode ?? 0;
      final looksUnavailable = statusCode >= 400;
      final looksDefault =
          looksUnavailable ||
          marker.contains('placeholder') ||
          marker.contains('default') ||
          marker.contains('fallback') ||
          marker.contains('nocover');

      Logger.debugWithTag(
        _logTag,
        'cover inspect status=$statusCode default=$looksDefault unavailable=$looksUnavailable marker="$marker" url=$coverUrl',
      );
      return looksDefault;
    } catch (e) {
      Logger.warnWithTag(_logTag, 'cover inspect failed url=$coverUrl', e);
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // 本地文件扫描
  // ---------------------------------------------------------------------------

  // Only our own stale temporary files are safe to auto-delete. An unindexed
  // final file may be a user's download from an earlier app version.
  Stream<File> _stalePartials() async* {
    if (!_current) return;
    final root = await _getDownloadRootDir();
    final dir = Directory(
      p.join(
        root.path,
        sanitizeDownloadPathSegment(libraryId, fallback: 'library'),
      ),
    );
    if (await FileSystemEntity.type(dir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    final protected = <String>{};
    for (final t in await _repository.getTasksByLibrary(libraryId)) {
      if (t.status == DownloadTaskStatus.completed) continue;
      final path = buildDownloadFilePath(
        rootDir: root.path,
        libraryId: libraryId,
        songId: t.songId,
        suffix: t.suffix ?? 'mp3',
      );
      protected.addAll(['$path.part', '$path.part.etag']);
    }
    await for (final f in dir.list(followLinks: false)) {
      if (!_current || activeCount > 0) return;
      if (f is! File ||
          protected.contains(f.path) ||
          (!f.path.endsWith('.part') && !f.path.endsWith('.part.etag'))) {
        continue;
      }
      if ((await f.stat()).modified.isBefore(cutoff)) yield f;
    }
  }

  Future<({int valid, int missing, int orphan})> scanLocalFiles() async {
    final tasks = await _repository.getTasksByLibrary(libraryId);
    int valid = 0, missing = 0;
    for (final task in tasks) {
      if (!_current) break;
      if (task.status != DownloadTaskStatus.completed) continue;
      if (task.filePath != null && await _intact(task)) {
        valid++;
      } else {
        missing++;
        await _repository.updateTask(
          taskId: task.id,
          status: DownloadTaskStatus.failed,
          errorMessage: '本地文件已被删除',
        );
      }
    }
    return (
      valid: valid,
      missing: missing,
      orphan: await _stalePartials().length,
    );
  }

  Future<int> cleanOrphanFiles() async {
    int cleaned = 0;
    await for (final file in _stalePartials()) {
      if (activeCount > 0 || !_current) break;
      try {
        await file.delete();
        cleaned++;
      } on FileSystemException {
        continue;
      }
    }
    return cleaned;
  }

  /// 获取下载统计
  Future<({int totalFiles, int totalSizeBytes, int missingFiles})>
  getDownloadStats() async {
    final allTasks = await _repository.getTasksByLibrary(libraryId);
    final completedTasks = allTasks
        .where((t) => t.status == DownloadTaskStatus.completed)
        .toList();

    int totalFiles = 0;
    int totalSizeBytes = 0;
    int missingFiles = 0;

    for (final task in completedTasks) {
      if (task.filePath != null && await _intact(task)) {
        totalFiles++;
        totalSizeBytes += task.fileSize ?? 0;
      } else {
        missingFiles++;
      }
    }

    return (
      totalFiles: totalFiles,
      totalSizeBytes: totalSizeBytes,
      missingFiles: missingFiles,
    );
  }

  // ---------------------------------------------------------------------------
  // 播放器联动
  // ---------------------------------------------------------------------------

  /// 获取所有已下载且文件完整的任务（供播放器使用）
  Future<List<DownloadTask>> getDownloadedTasks({String? libraryId}) async {
    if (!_current || (libraryId != null && libraryId != this.libraryId)) {
      return [];
    }
    final tasks = await _repository.getTasksByLibrary(
      this.libraryId,
      completedOnly: true,
    );
    final roots = await _getManagedDownloadRootPaths();
    // Keep the DB order even when filesystem calls finish out of order. Do not
    // fan out thousands of stat requests or queue more work after a switch.
    final valid = List<bool>.filled(tasks.length, false);
    var cursor = 0;
    Future<void> checkFiles() async {
      while (_current && cursor < tasks.length) {
        final index = cursor++;
        final task = tasks[index];
        final path = task.filePath;
        if (path == null ||
            !roots.any(
              (root) => isPathWithinRoot(rootDir: root, candidatePath: path),
            )) {
          continue;
        }
        valid[index] = await _intact(task);
      }
    }

    await Future.wait(
      List.generate(tasks.length.clamp(0, 8), (_) => checkFiles()),
    );
    if (!_current) return [];
    return [
      for (var i = 0; i < tasks.length; i++)
        if (valid[i]) tasks[i],
    ];
  }

  Future<void> dispose() async {
    _disposed = true;
    _emitTimer?.cancel();
    _pauseGeneration++;
    _queuePaused = true;
    for (final token in _activeDownloads.values) {
      token.cancel('Service disposed');
    }
    await initialized;
    await Future.wait(_workers.values.toList());
    _dio.close(force: true);
    _progressController.close();
  }
}
