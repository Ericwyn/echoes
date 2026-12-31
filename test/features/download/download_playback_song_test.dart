import 'package:echoes/core/utils/cover_ref_security.dart';
import 'package:echoes/data/models/download_task.dart';
import 'package:echoes/features/download/download_playback_song.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'offline queue keeps local artwork and excludes unfinished or foreign tasks with the same song id',
    () {
      final artwork = toTrustedCoverUrlRef('https://art.example/cover.jpg');
      DownloadTask task(String library) => DownloadTask(
        id: 'task-$library',
        libraryId: library,
        songId: 'same',
        title: 'Song $library',
        coverArt: artwork,
        createdAt: 1,
        filePath: '/$library/song.flac',
        status: DownloadTaskStatus.completed,
      );
      final songs = downloadPlaybackQueue([
        task('B'),
        task('A'),
        task('A').copyWith(status: DownloadTaskStatus.failed),
      ], 'A');
      expect(songs.single.title, 'Song A');
      expect(songs.single.artworkReference, artwork);
      expect(
        songs.single.path,
        isNull,
        reason: 'Legacy device paths must never be used as Navidrome paths',
      );
    },
  );
}
