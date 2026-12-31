import 'package:echoes/data/models/download_task.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DownloadTask downloading({int? duration}) => DownloadTask(
    id: 'task-1',
    libraryId: 'lib-1',
    songId: 'song-1',
    title: 'Test Song',
    duration: duration,
    status: DownloadTaskStatus.downloading,
    progress: 0.5,
    createdAt: 1700000000,
  );

  test(
    'completing a download preserves identity and stores its local file',
    () {
      final task = downloading(duration: 245);
      final completed = task.copyWith(
        status: DownloadTaskStatus.completed,
        progress: 1,
        filePath: '/path/to/file.flac',
        completedAt: 1700001000,
      );
      expect(completed.id, task.id);
      expect(completed.libraryId, task.libraryId);
      expect(completed.songId, task.songId);
      expect(completed.title, task.title);
      expect(completed.duration, task.duration);
      expect(completed.status, DownloadTaskStatus.completed);
      expect(completed.progress, 1);
      expect(completed.filePath, '/path/to/file.flac');
      expect(completed.completedAt, 1700001000);
    },
  );

  test('missing duration is distinct from a known time', () {
    expect(downloading().durationString, '--:--');
    expect(downloading(duration: 245).durationString, '04:05');
  });

  test(
    'stored task states round-trip and unknown states fall back to pending',
    () {
      for (final status in DownloadTaskStatus.values) {
        expect(DownloadTaskStatusExt.fromString(status.name), status);
      }
      expect(
        DownloadTaskStatusExt.fromString('unknown_value'),
        DownloadTaskStatus.pending,
      );
    },
  );
}
