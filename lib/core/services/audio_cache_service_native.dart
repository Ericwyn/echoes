import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../data/models/audio_quality.dart';
import '../../data/repositories/audio_cache_repository.dart';
import '../../data/sources/database/app_database.dart';
import '../utils/download_path_utils.dart';
import '../utils/logger.dart';
import 'audio_file_validation.dart';

class AudioCacheService {
  static const _tag = 'CACHE_SVC';

  final AudioCacheRepository _repository;
  final AppDatabase _db;
  final int maxCacheSizeBytes;
  final int protectionThreshold;
  final void Function()? onFilesChanged;

  AudioCacheService({
    required AudioCacheRepository repository,
    required AppDatabase db,
    this.maxCacheSizeBytes = 2 * 1024 * 1024 * 1024,
    this.protectionThreshold = 5,
    this.onFilesChanged,
  }) : _repository = repository,
       _db = db;

  Future<Directory> getAudioCacheDir() async {
    final cacheDir = await getApplicationCacheDirectory();
    return Directory(p.join(cacheDir.path, 'echo_audio_cache'));
  }

  Future<AudioCacheEntry?> lookupCacheEntry({
    bool exact = false,
    required String songId,
    required String libraryId,
    required AudioQualityLevel quality,
  }) async {
    var entry = await _repository.getCacheEntry(
      songId: songId,
      libraryId: libraryId,
      quality: quality,
    );

    if (!exact) {
      entry ??= await _repository.getAnyCacheEntry(
        songId: songId,
        libraryId: libraryId,
      );
    }

    if (entry == null || !entry.isComplete) return null;
    if (!await _isManagedAudioFilePath(entry.filePath)) {
      Logger.warnWithTag(
        _tag,
        'ignoring unmanaged cache entry path=${entry.filePath}',
      );
      await _repository.deleteEntry(entry.id);
      return null;
    }

    final file = File(entry.filePath);
    if ((await file.stat()).size != entry.fileSize || entry.fileSize <= 0) {
      await _repository.deleteEntry(entry.id);
      return null;
    }

    return entry;
  }

  Future<void> recordCachePlayback(String id) =>
      _repository.updatePlayStats(id);

  // Serialize index changes and eviction. Count file deltas between periodic
  // disk reconciliations; never charge permanent downloads against this limit.
  int? _bytes;
  DateTime? _lastScan;
  Future<void> _tail = Future.value();
  Future<void> _serialize(Future<void> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.catchError((Object e) {
      _bytes = null;
    });
    return result;
  }

  Future<void> registerCache({
    required String songId,
    required String libraryId,
    required String filePath,
    required int fileSize,
    required AudioQualityLevel quality,
    Set<String> activeSongIds = const {},
  }) async {
    final entry = AudioCacheEntry(
      id: const Uuid().v4(),
      libraryId: libraryId,
      songId: songId,
      quality: quality,
      filePath: filePath,
      fileSize: fileSize,
      cachedAt: DateTime.now().millisecondsSinceEpoch,
      isComplete: true,
    );

    await _serialize(() async {
      final previous = await _repository.getCacheEntry(
        songId: songId,
        libraryId: libraryId,
        quality: quality,
      );
      // LockCachingAudioSource publishes independently of the prefetcher.
      // Check its output too before making it available to native handoff.
      await validateAudioFile(File(filePath), expectedSize: fileSize);
      await _repository.registerCache(entry);
      if (_bytes != null) {
        _bytes =
            _bytes! +
            fileSize -
            (previous?.filePath == filePath ? previous!.fileSize : 0);
      }
      onFilesChanged?.call();
      await _evict({songId, ...activeSongIds});
    });
  }

  Future<String> getCacheFilePath({
    required String songId,
    required String libraryId,
    required AudioQualityLevel quality,
  }) async {
    final rootDir = await getAudioCacheDir();
    final cachePath = buildCacheFilePath(
      rootDir: rootDir.path,
      libraryId: libraryId,
      songId: songId,
      qualityName: quality.name,
    );

    final cacheDir = Directory(p.dirname(cachePath));
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }

    return cachePath;
  }

  Future<void> evictIfNeeded({Set<String>? activeSongIds}) =>
      _serialize(() => _evict(activeSongIds));

  Future<void> _evict(Set<String>? activeSongIds) async {
    // Disabling caching keeps existing files until the user clears them.
    if (maxCacheSizeBytes <= 0) return;
    if (_bytes != null &&
        _bytes! <= maxCacheSizeBytes &&
        _lastScan != null &&
        DateTime.now().difference(_lastScan!) < const Duration(minutes: 30)) {
      return;
    }
    // Recheck actual usage before deleting anything, including temporary files.
    var totalSize = await getAudioCacheSize();
    _lastScan = DateTime.now();
    _bytes = totalSize;
    if (totalSize <= maxCacheSizeBytes) return;

    Logger.infoWithTag(
      _tag,
      'eviction triggered: diskSize=$totalSize limit=$maxCacheSizeBytes'
      '${activeSongIds != null ? ' activeSongs=${activeSongIds.length}' : ''}',
    );

    final targetSize = (maxCacheSizeBytes * 0.8).toInt();
    final cacheDirPath = (await getAudioCacheDir()).path;
    final downloadDirPaths = await _getDownloadDirPaths();

    totalSize = await _cleanOrphanFiles(totalSize);
    _bytes = totalSize;
    if (totalSize <= targetSize) {
      Logger.infoWithTag(_tag, 'orphan cleanup sufficient');
      return;
    }

    final lowFreqEntries = await _repository.getEvictablEntries(
      protectionThreshold: protectionThreshold,
    );
    totalSize = await _evictEntries(
      lowFreqEntries,
      totalSize,
      targetSize,
      cacheDirPath,
      downloadDirPaths,
      activeSongIds,
    );

    if (totalSize > targetSize) {
      Logger.infoWithTag(
        _tag,
        'phase 1 insufficient, falling back to pure LRU eviction',
      );
      final allEntries = await _repository.getAllEntriesByLRU();
      totalSize = await _evictEntries(
        allEntries,
        totalSize,
        targetSize,
        cacheDirPath,
        downloadDirPaths,
        activeSongIds,
      );
    }

    _bytes = totalSize;
    onFilesChanged?.call();
    Logger.infoWithTag(
      _tag,
      'eviction complete: diskSize=$totalSize target=$targetSize',
    );
  }

  Future<int> _cleanOrphanFiles(int currentSize) async {
    try {
      final cacheDir = await getAudioCacheDir();
      if (!await cacheDir.exists()) return currentSize;

      final allEntries = await _repository.getAllEntries();
      final registeredPaths = allEntries.map((entry) => entry.filePath).toSet();

      var cleaned = 0;
      var cleanedBytes = 0;

      await for (final entity in cacheDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        if (registeredPaths.contains(entity.path)) continue;
        try {
          // A just-renamed file may be waiting for its DB publication.
          if (DateTime.now().difference(await entity.lastModified()) <
              const Duration(days: 1)) {
            continue;
          }
          final size = await entity.length();
          await entity.delete();
          cleanedBytes += size;
          cleaned++;
        } catch (e) {
          Logger.warnWithTag(
            _tag,
            'failed to delete orphan: ${entity.path}',
            e,
          );
        }
      }

      if (cleaned > 0) {
        Logger.infoWithTag(
          _tag,
          'orphan cleanup: deleted $cleaned files, freed $cleanedBytes bytes',
        );
      }

      return currentSize - cleanedBytes;
    } catch (e) {
      Logger.warnWithTag(_tag, 'orphan cleanup failed', e);
      return currentSize;
    }
  }

  Future<int> _evictEntries(
    List<AudioCacheEntry> entries,
    int totalSize,
    int targetSize,
    String cacheDirPath,
    List<String> downloadDirPaths,
    Set<String>? activeSongIds,
  ) async {
    for (final entry in entries) {
      if (totalSize <= targetSize) break;

      if (activeSongIds != null && activeSongIds.contains(entry.songId)) {
        Logger.infoWithTag(_tag, 'skip evict (active): ${entry.songId}');
        continue;
      }

      if (downloadDirPaths.any(
        (rootDir) =>
            isPathWithinRoot(rootDir: rootDir, candidatePath: entry.filePath),
      )) {
        Logger.infoWithTag(
          _tag,
          'skip evict (downloaded): ${entry.songId} path=${entry.filePath}',
        );
        continue;
      }

      if (!isPathWithinRoot(
        rootDir: cacheDirPath,
        candidatePath: entry.filePath,
      )) {
        Logger.warnWithTag(
          _tag,
          'drop unmanaged cache entry without deleting file path=${entry.filePath}',
        );
        await _repository.deleteEntry(entry.id);
        continue;
      }

      try {
        final file = File(entry.filePath);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (e) {
        Logger.warn('Failed to delete cache file: ${entry.filePath}', e);
        continue;
      }

      await _repository.deleteEntry(entry.id);
      totalSize -= entry.fileSize;

      Logger.info('Evicted cache: ${entry.songId} (${entry.quality.name})');
    }

    return totalSize;
  }

  Future<List<String>> _getDownloadDirPaths() async {
    final roots = <String>[];

    try {
      if (!kIsWeb && Platform.isAndroid) {
        final musicDirs = await getExternalStorageDirectories(
          type: StorageDirectory.music,
        );
        final musicDir =
            musicDirs?.firstOrNull?.path ?? '/storage/emulated/0/Music';
        roots.add(p.join(musicDir, 'Echoes'));

        const legacyPublicMusicDir = '/storage/emulated/0/Music/Echoes';
        if (!roots.any((root) => p.equals(root, legacyPublicMusicDir))) {
          roots.add(legacyPublicMusicDir);
        }

        return roots;
      }

      final appDir = await getApplicationDocumentsDirectory();
      roots.add(p.join(appDir.path, 'echo_downloads'));
      return roots;
    } catch (_) {
      return roots;
    }
  }

  Future<int> getAudioCacheSize() async {
    final dir = await getAudioCacheDir();
    return _getDirectorySize(dir);
  }

  Future<void> clearAllAudioCache() => _clearAudioFiles(null);

  Future<void> clearAudioCacheByLibrary(String libraryId) =>
      _clearAudioFiles(libraryId);

  Future<void> _clearAudioFiles(String? libraryId) => _serialize(() async {
    final root = await getAudioCacheDir();
    final dir = libraryId == null
        ? root
        : Directory(
            p.join(
              root.path,
              sanitizeDownloadPathSegment(libraryId, fallback: 'library'),
            ),
          );
    // Do not recursively delete the directory out from under a running writer.
    if (await FileSystemEntity.type(dir.path, followLinks: false) ==
        FileSystemEntityType.directory) {
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        try {
          if (entity.path.endsWith('.part') &&
              DateTime.now().difference(await entity.lastModified()) <
                  const Duration(days: 1)) {
            continue;
          }
          if (entity.path.endsWith('.mime') &&
              await File('${p.withoutExtension(entity.path)}.part').exists()) {
            continue;
          }
          await entity.delete();
        } on FileSystemException catch (e) {
          Logger.warnWithTag(_tag, 'cache file could not be cleared', e);
        }
      }
    }
    if (libraryId == null) {
      await _repository.clearAll();
    } else {
      await _repository.clearByLibrary(libraryId);
    }
    _bytes = null;
    onFilesChanged?.call();
  });

  /// Resolves the directory where [DefaultCacheManager] stores cached images.
  ///
  /// `cached_network_image` relies on `flutter_cache_manager`, whose
  /// `IOFileSystem` roots the store at `getTemporaryDirectory()/<cacheKey>`.
  /// The default cache key is `libCachedImageData`. Measuring or clearing any
  /// other location (e.g. the application cache dir) silently reports 0 B and
  /// deletes nothing — notably on Linux, where the temporary dir (`/tmp` or
  /// `$TMPDIR`) differs from the XDG application cache dir.
  Future<Directory> _imageCacheDir() async {
    final tempDir = await getTemporaryDirectory();
    return Directory(p.join(tempDir.path, DefaultCacheManager.key));
  }

  Future<int> getImageCacheSize() async {
    try {
      return await _getDirectorySize(await _imageCacheDir());
    } catch (e) {
      Logger.warnWithTag(_tag, 'failed to calculate image cache size', e);
      return 0;
    }
  }

  Future<void> clearImageCache() async {
    try {
      // Clear through the manager so its backing DB/index is reset too, then
      // remove any residual files on disk as a safety net.
      await DefaultCacheManager().emptyCache();

      final imageCacheDir = await _imageCacheDir();
      if (await imageCacheDir.exists()) {
        await imageCacheDir.delete(recursive: true);
      }

      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      Logger.infoWithTag(_tag, 'image cache cleared');
    } catch (e) {
      Logger.warnWithTag(_tag, 'failed to clear image cache', e);
    }
  }

  Future<int> getLyricsCacheCount() async {
    try {
      final rows = await _db.select(_db.lyricsCache).get();
      return rows.length;
    } catch (e) {
      Logger.warnWithTag(_tag, 'failed to count lyrics cache', e);
      return 0;
    }
  }

  Future<void> clearLyricsCache() async {
    try {
      await _db.delete(_db.lyricsCache).go();
      Logger.infoWithTag(_tag, 'lyrics cache cleared');
    } catch (e) {
      Logger.warnWithTag(_tag, 'failed to clear lyrics cache', e);
    }
  }

  Future<int> getTotalCacheSize() async {
    return getAudioCacheSize();
  }

  Future<void> clearAll() async {
    await clearAllAudioCache();
  }

  Future<void> clearByLibrary(String libraryId) async {
    await clearAudioCacheByLibrary(libraryId);
  }

  Future<bool> _isManagedAudioFilePath(String filePath) async {
    final cacheDirPath = (await getAudioCacheDir()).path;
    if (isPathWithinRoot(rootDir: cacheDirPath, candidatePath: filePath)) {
      return true;
    }

    final downloadDirPaths = await _getDownloadDirPaths();
    return downloadDirPaths.any(
      (downloadDirPath) =>
          isPathWithinRoot(rootDir: downloadDirPath, candidatePath: filePath),
    );
  }

  Future<int> _getDirectorySize(Directory dir) async {
    if (!await dir.exists()) return 0;

    var totalSize = 0;
    try {
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          try {
            totalSize += await entity.length();
          } catch (_) {
            // Ignore unreadable files while scanning cache size.
          }
        }
      }
    } catch (e) {
      Logger.warnWithTag(_tag, 'error scanning directory: ${dir.path}', e);
    }

    return totalSize;
  }
}
