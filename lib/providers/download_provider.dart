import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/services/download_service.dart';
import '../data/models/download_task.dart';
import '../data/repositories/download_repository.dart';
import '../data/sources/database/database_provider.dart';
import 'api_provider.dart';
import 'audio_cache_provider.dart';
import 'lyrics_cover_provider.dart';
import 'library_provider.dart';
import 'music_provider.dart';

/// 下载仓库 Provider
final downloadRepositoryProvider = Provider<DownloadRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return DownloadRepository(db);
});

// A provider invalidation (e.g. changing servers) cancels workers synchronously,
// but the old generation must finish closing its files before jobs are reclaimed.
class _Handoff {
  Future<void>? shutdown;
}

final _handoffProvider = Provider((_) => _Handoff());

/// 下载服务 Provider
final downloadServiceProvider = Provider<DownloadService>((ref) {
  final repository = ref.watch(downloadRepositoryProvider);
  final apiClient = ref.watch(subsonicApiClientProvider);

  // 使用独立的 Dio 实例进行下载（不走 FallbackInterceptor）
  final downloadDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 10),
    ),
  );

  final handoff = ref.watch(_handoffProvider);
  final events = ref.watch(localAudioChangesProvider);
  final service = DownloadService(
    libraryId: apiClient.library?.id ?? '',
    previousShutdown: handoff.shutdown,
    onFilesChanged: () {
      if (!events.isClosed) events.add(null);
    },
    dio: downloadDio,
    apiClient: apiClient,
    repository: repository,
    // A settings change must not dispose in-flight transfers.
    coverRepository: () => ref.read(coverRepositoryProvider),
    cacheService: () => ref.read(audioCacheServiceProvider),
    refreshSong: (id) async => ref.read(musicRepositoryProvider)?.getSong(id),
  );

  ref.onDispose(() {
    handoff.shutdown = service.dispose();
  });
  return service;
});

/// 下载任务列表 Provider（响应式监听）
final downloadTasksProvider = StreamProvider<List<DownloadTask>>((ref) {
  final repository = ref.watch(downloadRepositoryProvider);
  final id = ref.watch(activeLibraryProvider.select((l) => l?.id));
  return id == null
      ? Stream.value(const <DownloadTask>[])
      : repository.watchTasks(id);
});

/// 下载进度 Provider
final downloadProgressProvider = StreamProvider<Map<String, double>>((ref) {
  final service = ref.watch(downloadServiceProvider);
  return service.progressStream;
});

final downloadedCountProvider = StreamProvider<int>((ref) {
  final id = ref.watch(activeLibraryProvider.select((l) => l?.id));
  return id == null
      ? Stream.value(0)
      : ref.watch(downloadRepositoryProvider).watchCompletedCount(id);
});

final downloadDirectoryProvider = FutureProvider<String>(
  (ref) => ref.watch(downloadServiceProvider).getDownloadDir(),
);
