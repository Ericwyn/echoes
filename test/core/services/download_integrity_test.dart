import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:echoes/core/services/audio_cache_service_native.dart';
import 'package:echoes/core/services/download_service_native.dart';
import 'package:echoes/data/models/audio_quality.dart';
import 'package:echoes/data/models/download_task.dart';
import 'package:echoes/data/models/music_library.dart';
import 'package:echoes/data/models/song.dart';
import 'package:echoes/data/repositories/audio_cache_repository.dart';
import 'package:echoes/data/repositories/cover_repository.dart';
import 'package:echoes/data/repositories/download_repository.dart';
import 'package:echoes/data/sources/database/app_database.dart';
import 'package:echoes/data/sources/subsonic_api_client.dart';
import 'package:echoes/providers/api_provider.dart';
import 'package:echoes/providers/audio_cache_provider.dart';
import 'package:echoes/providers/lyrics_cover_provider.dart';
import 'package:echoes/providers/download_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/open.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getApplicationCachePath() async => root;
}

class _CountingCache extends AudioCacheService {
  _CountingCache({required super.repository, required super.db});
  int scans = 0;
  @override
  Future<int> getAudioCacheSize() async {
    scans++;
    return super.getAudioCacheSize();
  }
}

void main() {
  setUpAll(() {
    if (Platform.isLinux) {
      open.overrideFor(
        OperatingSystem.linux,
        () => DynamicLibrary.open('libsqlite3.so.0'),
      );
    }
  });
  late Directory root;
  late AppDatabase db;
  late DownloadRepository jobs;
  late AudioCacheRepository repo;
  late _CountingCache cache;
  late DownloadService downloads;
  late HttpServer server;
  late SubsonicApiClient api;
  final audio = [...'fLaC'.codeUnits, ...List.filled(996, 0)];
  final song = Song(
    id: 'song',
    title: 'Song',
    suffix: 'flac',
    size: audio.length,
  );
  File output() => File('${root.path}/echo_downloads/A/song.flac');
  Future<DownloadTask> waitFor(DownloadTaskStatus status) async =>
      (await jobs
              .watchTasks('A')
              .firstWhere(
                (list) => list.length == 1 && list.single.status == status,
              )
              .timeout(const Duration(seconds: 6)))
          .single;
  Future<void> seed(
    String id,
    AudioQualityLevel quality,
    List<int> bytes,
  ) async {
    final path = await cache.getCacheFilePath(
      songId: id,
      libraryId: 'A',
      quality: quality,
    );
    await File(path).writeAsBytes(bytes);
    await cache.registerCache(
      songId: id,
      libraryId: 'A',
      quality: quality,
      filePath: path,
      fileSize: bytes.length,
    );
  }

  DownloadService start([
    Dio? transport,
    Future<Song?> Function(String)? refresh,
  ]) {
    return DownloadService(
      dio: transport ?? Dio(),
      refreshSong: refresh,
      apiClient: api,
      repository: jobs,
      coverRepository: () => CoverRepository(sources: []),
      cacheService: () => cache,
      libraryId: 'A',
    );
  }

  setUp(() async {
    final previous = PathProviderPlatform.instance;
    root = await Directory.systemTemp.createTemp('echo-download-test-');
    PathProviderPlatform.instance = _Paths(root.path);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    jobs = DownloadRepository(db);
    repo = AudioCacheRepository(db);
    cache = _CountingCache(repository: repo, db: db);
    api =
        SubsonicApiClient(
          dio: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:${server.port}')),
        )..setLibrary(
          MusicLibrary(
            id: 'A',
            name: 'Test',
            apiKey: 'test',
            authType: MusicLibraryAuthType.apiKey,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
        );
    downloads = start();
    await downloads.initialized;
    addTearDown(() async {
      await downloads.dispose();
      await server.close(force: true);
      await db.close();
      PathProviderPlatform.instance = previous;
      await root.delete(recursive: true);
    });
  });
  test(
    'cache probes are read only; re-publication preserves identity, plays and scan budget',
    () async {
      await seed('song', AudioQualityLevel.dataSaver, audio);
      Future<AudioCacheEntry?> lookup({bool exact = false}) =>
          cache.lookupCacheEntry(
            libraryId: 'A',
            songId: 'song',
            quality: AudioQualityLevel.original,
            exact: exact,
          );
      expect(await lookup(exact: true), isNull);
      final item = (await lookup())!;
      expect(item.quality, AudioQualityLevel.dataSaver);
      for (var i = 0; i < 4; i++) {
        await lookup();
      }
      expect((await lookup())!.playCount, 0);
      await Future.wait([
        cache.recordCachePlayback(item.id),
        cache.recordCachePlayback(item.id),
      ]);
      await seed('song', AudioQualityLevel.dataSaver, audio);
      await seed('other', AudioQualityLevel.original, audio);
      expect((await lookup())!.id, item.id);
      expect((await lookup())!.playCount, 2);
      expect(cache.scans, 1);
    },
  );
  test(
    'original download ignores low quality; archiving keeps playback, count and file',
    () async {
      await seed('song', AudioQualityLevel.dataSaver, [...audio]..last = 9);
      var requests = 0;
      server.listen((r) async {
        requests++;
        r.response.headers.contentType = ContentType('audio', 'flac');
        r.response.add(audio);
        await r.response.close();
      });
      await downloads.enqueue(song, libraryId: 'A');
      await waitFor(DownloadTaskStatus.completed);
      expect(requests, 1);
      expect(await output().readAsBytes(), audio);
      await downloads.clearCompleted();
      expect(await jobs.watchTasks('A').first, isEmpty);
      expect(await jobs.watchCompletedCount('A').first, 1);
      expect(await downloads.getDownloadedPath('song', 'A'), output().path);
      expect((await downloads.getDownloadedTasks()).single.songId, 'song');
      expect(await downloads.cleanOrphanFiles(), 0);
      expect(await output().exists(), isTrue);
      await downloads.enqueue(song, libraryId: 'A');
      expect((await jobs.watchTasks('A').first).single.filePath, output().path);
      await downloads.clearCompleted();
      await downloads.restoreCompleted();
      expect((await jobs.watchTasks('A').first).single.songId, 'song');
      expect(requests, 1);
    },
  );
  test(
    'a forced conversion labeled original and a 200 login page cannot become FLAC',
    () async {
      await seed('song', AudioQualityLevel.original, [
        ...'ID3'.codeUnits,
        ...List.filled(997, 0),
      ]);
      server.listen((r) async {
        r.response.headers.contentType = ContentType('audio', 'flac');
        r.response.write('<html>login</html>');
        await r.response.close();
      });
      await downloads.enqueue(song, libraryId: 'A');
      await waitFor(DownloadTaskStatus.failed);
      expect(await File('${output().path}.part').exists(), isFalse);
      expect(await output().exists(), isFalse);
      expect(await downloads.getDownloadedPath('song', 'A'), isNull);
    },
  );
  test(
    'interrupted tasks resume only in their own library, with verified Range',
    () async {
      await downloads.dispose();
      for (final library in ['A', 'B']) {
        await jobs.createTask(
          DownloadTask(
            id: library,
            libraryId: library,
            songId: 'song',
            title: 'Song',
            suffix: 'flac',
            status: DownloadTaskStatus.downloading,
            createdAt: 1,
          ),
        );
      }
      final partial = File('${output().path}.part');
      await partial.parent.create(recursive: true);
      await partial.writeAsBytes(audio.take(400).toList());
      await File('${partial.path}.etag').writeAsString('"abc"');
      var requests = 0;
      server.listen((r) async {
        requests++;
        r.response.headers.contentType = ContentType('audio', 'flac');
        expect(r.headers.value('range'), 'bytes=400-');
        expect(r.headers.value('if-range'), '"abc"');
        r.response.statusCode = 206;
        r.response.headers.set('content-range', 'bytes 400-999/1000');
        r.response.headers.set('etag', '"abc"');
        r.response.add(audio.sublist(400));
        await r.response.close();
      });
      downloads = start();
      await waitFor(DownloadTaskStatus.completed);
      expect(await output().readAsBytes(), audio);
      expect(await partial.exists(), isFalse);
      expect(
        (await jobs.getTaskBySongId('song', 'B'))!.status,
        DownloadTaskStatus.downloading,
      );
      expect(await downloads.getDownloadedPath('song', 'B'), isNull);
      expect(requests, 1);
    },
  );
  test(
    'active partial survives cleanup; ignoring Range restarts instead of appending',
    () async {
      final audio = [...'fLaC'.codeUnits, ...List.filled(262140, 0)];
      final half = Completer<void>();
      var requests = 0;
      server.listen((r) async {
        requests++;
        r.response.headers.contentType = ContentType('audio', 'flac');
        r.response.headers.set('etag', '"v1"');
        r.response.bufferOutput = false;
        r.response.contentLength = audio.length;
        if (requests == 1) {
          r.response.add(audio.sublist(0, 131072));
          await r.response.flush();
          half.complete();
          return;
        }
        expect(r.headers.value('range'), 'bytes=131072-');
        r.response.add(audio);
        await r.response.close();
      });
      await downloads.enqueue(
        song.copyWith(size: audio.length),
        libraryId: 'A',
      );
      await half.future.timeout(const Duration(seconds: 3));
      final partial = File('${output().path}.part');
      for (var i = 0; i < 100 && (await partial.stat()).size != 131072; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await partial.length(), 131072);
      expect((await downloads.scanLocalFiles()).orphan, 0);
      expect(await downloads.cleanOrphanFiles(), 0);
      final task = await waitFor(DownloadTaskStatus.downloading);
      await downloads.pause(task.id).timeout(const Duration(seconds: 3));
      expect((await waitFor(DownloadTaskStatus.paused)).progress, .5);
      await downloads.resume(task.id);
      await waitFor(DownloadTaskStatus.completed);
      expect(await output().readAsBytes(), audio);
      expect(requests, 2);
    },
  );
  test(
    '100 response chunks persist only nine intermediate progress updates',
    () async {
      await downloads.dispose();
      final transport = Dio();
      transport.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final chunks = Stream<Uint8List>.fromIterable([
              for (int i = 0; i < 100; i++)
                Uint8List.fromList(audio.sublist(i * 10, i * 10 + 10)),
            ]);
            handler.resolve(
              Response<ResponseBody>(
                requestOptions: options,
                statusCode: 200,
                headers: Headers.fromMap({
                  'content-type': ['audio/flac'],
                  'content-length': ['1000'],
                }),
                data: ResponseBody(chunks, 200),
              ),
            );
          },
        ),
      );
      await db.customStatement('CREATE TABLE progress_writes(value REAL)');
      await db.customStatement('''
      CREATE TRIGGER count_intermediate AFTER UPDATE OF progress ON download_tasks
      WHEN NEW.progress>0 AND NEW.progress<1 BEGIN
        INSERT INTO progress_writes VALUES (NEW.progress);
      END
    ''');
      downloads = start(transport);
      await downloads.enqueue(song, libraryId: 'A');
      await waitFor(DownloadTaskStatus.completed);
      expect(
        await db.customSelect('SELECT value FROM progress_writes').get(),
        hasLength(9),
      );
    },
  );

  test(
    'verified cached original works offline and stale partial cleanup is scoped',
    () async {
      await seed('song', AudioQualityLevel.original, audio);
      await downloads.enqueue(song, libraryId: 'A');
      await waitFor(DownloadTaskStatus.completed);
      expect(await output().readAsBytes(), audio);
      final stale = File('${output().parent.path}/abandoned.mp3.part');
      final recent = File('${output().parent.path}/recent.mp3.part');
      final foreign = File('${root.path}/echo_downloads/B/foreign.mp3.part');
      await foreign.parent.create(recursive: true);
      for (final file in [stale, recent, foreign]) {
        await file.writeAsBytes(audio);
        if (file != recent) {
          await file.setLastModified(
            DateTime.now().subtract(const Duration(days: 2)),
          );
        }
      }
      expect(await downloads.cleanOrphanFiles(), 1);
      expect(await foreign.exists(), isTrue);
      expect(await recent.exists(), isTrue);
      final active = File(
        '${(await cache.getAudioCacheDir()).path}/stream.cache.part',
      );
      await active.writeAsBytes(audio);
      await cache.clearAllAudioCache();
      expect(await active.exists(), isTrue);
      expect(await downloads.getDownloadedPath('song', 'A'), output().path);
    },
  );
  test('unverified 206 is discarded, not joined to stale audio', () async {
    final partial = File('${output().path}.part');
    await partial.parent.create(recursive: true);
    await partial.writeAsBytes([...audio.take(399), 1]);
    await File('${partial.path}.etag').writeAsString('"old"');
    final ranges = <String?>[];
    server.listen((r) async {
      ranges.add(r.headers.value('range'));
      r.response.headers.contentType = ContentType('audio', 'flac');
      if (ranges.length == 1) {
        r.response.statusCode = 206;
        r.response.headers.set('content-range', 'bytes 400-999/1000');
        r.response.add(audio.sublist(400));
      } else {
        r.response.add(audio);
      }
      await r.response.close();
    });
    await downloads.enqueue(song, libraryId: 'A');
    await waitFor(DownloadTaskStatus.completed);
    expect(ranges, ['bytes=400-', null]);
    expect(await output().readAsBytes(), audio);
  });

  for (final fromPage in [false, true]) {
    test(
      'new size replaces failed snapshot on ${fromPage ? "manual retry" : "re-enqueue"}',
      () async {
        await downloads.dispose();
        final fresh = song.copyWith(
          path: 'server/file.flac',
          artistId: 'artist',
          albumId: 'album',
          starred: true,
        );
        downloads = start(null, (_) async => fresh);
        server.listen((r) async {
          r.response.headers.contentType = ContentType('audio', 'flac');
          r.response.add(audio);
          await r.response.close();
        });
        await downloads.enqueue(song.copyWith(size: 990), libraryId: 'A');
        final failed = await waitFor(DownloadTaskStatus.failed);
        if (fromPage) {
          await downloads.resume(failed.id);
        } else {
          await downloads.enqueue(fresh, libraryId: 'A');
        }
        final result = await waitFor(DownloadTaskStatus.completed);
        expect(result.fileSize, 1000);
        expect(result.filePath, output().path);
        expect(result.toSong().path, fresh.path);
        expect(result.toSong().artistId, 'artist');
        expect(result.toSong().albumId, 'album');
        expect(result.toSong().starred, isTrue);
        await jobs.saveFavorite('A', song.id, false);
        expect(
          (await downloads.getDownloadedTasks()).single.toSong().starred,
          isFalse,
        );
      },
    );
  }

  test(
    'checkpoints persist without waking task lists; a state change still wakes them',
    () async {
      await jobs.createTask(
        DownloadTask(
          id: 'id',
          libraryId: 'A',
          songId: 'x',
          title: 'Song',
          createdAt: 1,
          status: DownloadTaskStatus.downloading,
        ),
      );
      final events = <DownloadTaskStatus>[];
      final ready = Completer<void>(), paused = Completer<void>();
      final sub = jobs.watchTasks('A').listen((list) {
        events.add(list.single.status);
        if (!ready.isCompleted) ready.complete();
        if (list.single.status == DownloadTaskStatus.paused) paused.complete();
      });
      addTearDown(sub.cancel);
      await ready.future;
      await jobs.checkpoint('id', .5);
      expect((await jobs.getTask('id', 'A'))!.progress, .5);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await jobs.updateTask(taskId: 'id', status: DownloadTaskStatus.paused);
      await paused.future.timeout(const Duration(seconds: 2));
      expect(events, [
        DownloadTaskStatus.downloading,
        DownloadTaskStatus.paused,
      ]);
    },
  );

  test(
    'changing cache and cover settings preserves download workers',
    () async {
      await downloads.dispose();
      final container = ProviderContainer(
        overrides: [
          downloadRepositoryProvider.overrideWithValue(jobs),
          subsonicApiClientProvider.overrideWithValue(api),
          audioCacheServiceProvider.overrideWith(
            (_) => _CountingCache(repository: repo, db: db),
          ),
          coverRepositoryProvider.overrideWith(
            (_) => CoverRepository(sources: []),
          ),
        ],
      );
      final service = container.read(downloadServiceProvider);
      await service.initialized;
      container.invalidate(audioCacheServiceProvider);
      container.invalidate(coverRepositoryProvider);
      await container.pump();
      expect(container.read(downloadServiceProvider), same(service));
      container.dispose();
    },
  );

  test(
    'v5 migration keeps local files distinct and can backfill archived metadata',
    () async {
      final legacy = AppDatabase.forTesting(
        NativeDatabase.memory(
          setup: (sqlite) {
            sqlite.execute(
              """CREATE TABLE download_tasks(id TEXT PRIMARY KEY, library_id TEXT, song_id TEXT, title TEXT, artist TEXT, album TEXT,cover_art TEXT,duration INTEGER,suffix TEXT,bit_rate INTEGER,content_type TEXT,file_path TEXT,file_size INTEGER,status TEXT,progress REAL,error_message TEXT,created_at INTEGER,completed_at INTEGER)""",
            );
            sqlite.execute(
              "INSERT INTO download_tasks(id,library_id,song_id,title,file_path,status,progress,created_at) VALUES ('a','A','song','Song','/device/song.flac','archived',1,1)",
            );
            sqlite.execute('PRAGMA user_version=5');
          },
        ),
      );
      addTearDown(legacy.close);
      final store = DownloadRepository(legacy);
      final before = (await store.getTask('a', 'A'))!;
      expect(before.toSong().path, isNull);
      await store.savePlaybackMetadata(
        'A',
        song.copyWith(
          path: 'server/song.flac',
          starred: true,
          artistId: 'artist',
        ),
      );
      final after = (await store.getTask('a', 'A'))!;
      expect(after.filePath, '/device/song.flac');
      expect(after.toSong().path, 'server/song.flac');
      expect(after.starred, isTrue);
      expect(after.artistId, 'artist');
      expect(await store.watchTasks('A').first, isEmpty);
    },
  );

  test(
    'bounded local checks preserve database order and skip missing files',
    () async {
      await output().parent.create(recursive: true);
      for (var i = 0; i < 20; i++) {
        final file = File('${output().parent.path}/$i.flac');
        if (i != 12) await file.writeAsBytes(audio);
        await jobs.createTask(
          DownloadTask(
            id: '$i',
            libraryId: 'A',
            songId: '$i',
            title: 'Song',
            createdAt: i,
            status: DownloadTaskStatus.completed,
            filePath: file.path,
            fileSize: 1000,
          ),
        );
      }
      expect((await downloads.getDownloadedTasks()).map((t) => t.songId), [
        for (var i = 19; i >= 0; i--)
          if (i != 12) '$i',
      ]);
    },
  );
}
