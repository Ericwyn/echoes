import '../../data/models/download_task.dart';
import '../../data/models/song.dart';

/// The local index is sufficient to start playback without a server round trip.
List<Song> downloadPlaybackQueue(
  Iterable<DownloadTask> tasks,
  String libraryId,
) => [
  for (final task in tasks)
    if (task.libraryId == libraryId &&
        task.status == DownloadTaskStatus.completed &&
        (task.filePath?.isNotEmpty ?? false))
      task.toSong(),
];
