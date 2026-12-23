import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:echoes/core/services/linux_mpris_service.dart';
import 'package:echoes/core/utils/lrc_parser.dart';
import 'package:echoes/data/models/lyrics.dart';
import 'package:echoes/data/models/lyrics_line.dart';
import 'package:echoes/data/models/song.dart';
import 'package:echoes/data/models/structured_lyrics.dart';
import 'package:echoes/data/repositories/lyrics_repository.dart';
import 'package:echoes/providers/lyrics_cover_provider.dart';
import 'package:echoes/providers/player_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show LoopMode, ProcessingState;
import 'package:mocktail/mocktail.dart';

import '../../features/player/test_player_notifier.dart';

class _LyricsRepository extends Mock implements LyricsRepository {}

const _busName = 'org.mpris.MediaPlayer2.echoes';
const _objectPath = '/org/mpris/MediaPlayer2';
const _playerInterface = 'org.mpris.MediaPlayer2.Player';
const _propertiesInterface = 'org.freedesktop.DBus.Properties';

void main() {
  test(
    'publishes timed LRC once and leaves fallback available without it',
    () async {
      final service = LinuxMprisService(commands: _RecordingPlaybackCommands());
      final client = DBusClient.session();
      addTearDown(service.dispose);
      addTearDown(client.close);
      await service.updateSnapshot(_snapshot());
      await service.start();
      final changes = <Map<String, DBusValue>>[];
      final subscription =
          DBusSignalStream(
            client,
            sender: _busName,
            interface: _propertiesInterface,
            name: 'PropertiesChanged',
            path: DBusObjectPath(_objectPath),
            signature: DBusSignature('sa{sv}as'),
          ).listen((signal) {
            final metadata = signal.values[1].asStringVariantDict()['Metadata'];
            if (metadata != null) changes.add(metadata.asStringVariantDict());
          });
      addTearDown(subscription.cancel);
      expect(await _getLyrics(client), isNull);
      final timed = StructuredLyrics(
        synced: true,
        offsetMs: -150,
        lines: [
          LyricsLine(value: 'untimed'),
          LyricsLine(startMs: 100, value: '第一行'),
          LyricsLine(startMs: 5150, value: ''),
          LyricsLine(startMs: 62157, value: '第二行\r\n续行\x00'),
        ],
      );
      const expected = '[00:00.000]第一行\n[00:05.000]\n[01:02.007]第二行 续行\n';
      await service.updateLyrics(timed);
      await service.updateLyrics(timed);
      await service.updateSnapshot(
        _snapshot(position: const Duration(seconds: 21)),
      );
      expect(await _getLyrics(client), expected);
      await pumpEventQueue();
      expect(changes.single['xesam:asText']!.asString(), expected);
      await service.updateLyrics(LrcParser.parse('plain text'));
      expect(await _getLyrics(client), isNull);
      await service.updateLyrics(LrcParser.parse('[00:00.00]  '));
      expect(await _getLyrics(client), isNull);
      await service.updateLyrics(timed);
      await service.updateSnapshot(_snapshot(libraryId: 'other'));
      expect(await _getLyrics(client), isNull);
    },
  );

  test(
    'shares the panel provider and discards late lyrics after a skip',
    () async {
      PlayerState track(String id) => PlayerState(
        currentSong: Song(id: id, title: id),
      );
      Lyrics lyrics(String text) => Lyrics(
        sourceId: 'test',
        entries: [LrcParser.parse('plain'), LrcParser.parse('[00:01.23]$text')],
      );
      final player = TestPlayerNotifier(track('first'));
      final repo = _LyricsRepository();
      final late = Completer<Lyrics?>();
      final current = Completer<Lyrics?>();
      for (final id in ['first', 'skipped', 'current']) {
        when(
          () => repo.getLyrics(
            songId: id,
            title: id,
            artist: '',
            album: null,
            duration: null,
          ),
        ).thenAnswer(
          (_) async => switch (id) {
            'first' => lyrics('first'),
            'skipped' => await late.future,
            _ => await current.future,
          },
        );
      }
      final container = ProviderContainer(
        overrides: [
          playerProvider.overrideWith((_) => player),
          lyricsRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      final service = LinuxMprisService(commands: player);
      final client = DBusClient.session();
      addTearDown(service.dispose);
      addTearDown(client.close);
      final remove = player.addListener(
        (state) => unawaited(service.updateSnapshot(player.snapshot)),
      );
      addTearDown(remove);
      await service.start();
      await container.read(currentLyricsProvider.future);
      final subscription = bindLinuxMprisLyrics(container, service);
      addTearDown(subscription.close);
      expect(await _getLyrics(client), '[00:01.230]first\n');
      player.emit(track('skipped'));
      await container.pump();
      expect(await _getLyrics(client), isNull);
      player.emit(track('current'));
      await container.pump();
      current.complete(lyrics('current'));
      await container.read(currentLyricsProvider.future);
      expect(await _getLyrics(client), '[00:01.230]current\n');
      late.complete(lyrics('skipped'));
      await pumpEventQueue();
      expect(await _getLyrics(client), '[00:01.230]current\n');
      verify(
        () => repo.getLyrics(
          songId: 'current',
          title: 'current',
          artist: '',
          album: null,
          duration: null,
        ),
      ).called(1);
      player.emit(PlayerState());
      expect(await _getLyrics(client), isNull);
    },
  );

  test(
    'publishes MPRIS state and routes remote transport/seek commands',
    () async {
      final commands = _RecordingPlaybackCommands();
      final service = LinuxMprisService(commands: commands);
      final client = DBusClient.session();
      await service.updateSnapshot(_snapshot());
      await service.start();

      try {
        final initial = await _getPlayerProperties(client);
        expect(initial['PlaybackStatus']!.asString(), 'Paused');
        expect(initial['CanSeek']!.asBoolean(), isTrue);
        final metadata = initial['Metadata']!.asStringVariantDict();
        expect(metadata['xesam:title']!.asString(), 'Echo Song');
        expect(metadata['mpris:length']!.asInt64(), 180000000);
        expect(
          metadata['mpris:trackid']!.asObjectPath().value,
          startsWith('$_objectPath/Track/'),
        );

        await client.callMethod(
          destination: _busName,
          path: DBusObjectPath(_objectPath),
          interface: _playerInterface,
          name: 'Next',
          replySignature: DBusSignature(''),
        );
        expect(commands.nextCount, 1);

        await client.callMethod(
          destination: _busName,
          path: DBusObjectPath(_objectPath),
          interface: _playerInterface,
          name: 'Seek',
          values: <DBusValue>[const DBusInt64(15000000)],
          replySignature: DBusSignature(''),
        );
        expect(commands.seeks, <Duration>[const Duration(seconds: 35)]);

        await service.updateSnapshot(_snapshot(isPlaying: true));
        final playing = await _getPlayerProperties(client);
        expect(playing['PlaybackStatus']!.asString(), 'Playing');
      } finally {
        await client.close();
        await service.dispose();
      }
    },
  );

  for (final playbackRequested in <bool>[true, false]) {
    test(
      'keeps MPRIS CanPlay stable while ${playbackRequested ? 'playing' : 'paused'} tracks change and buffer',
      () async {
        final firstSong = Song(id: 'first', title: 'First song');
        final secondSong = Song(id: 'second', title: 'Second song');
        final first = PlayerState(
          currentSong: firstSong,
          queue: <Song>[firstSong, secondSong],
          isPlaying: playbackRequested,
          processingState: ProcessingState.ready,
          duration: const Duration(minutes: 3),
        );
        final second = first.copyWith(
          currentSong: secondSong,
          currentIndex: 1,
          position: Duration.zero,
        );
        PlaybackSnapshot snapshot(PlayerState state) =>
            PlaybackSnapshot.fromState(
              state,
              playbackRequested: playbackRequested,
            );

        final service = LinuxMprisService(
          commands: _RecordingPlaybackCommands(),
        );
        final client = DBusClient.session();
        await service.updateSnapshot(snapshot(first));
        await service.start();
        final changes = <Map<String, DBusValue>>[];
        final subscription =
            DBusSignalStream(
              client,
              sender: _busName,
              interface: _propertiesInterface,
              name: 'PropertiesChanged',
              path: DBusObjectPath(_objectPath),
              signature: DBusSignature('sa{sv}as'),
            ).listen((signal) {
              if (signal.values[0].asString() == _playerInterface) {
                changes.add(signal.values[1].asStringVariantDict());
              }
            });

        try {
          await pumpEventQueue();
          expect(
            (await _getPlayerProperties(client))['CanPlay']!.asBoolean(),
            isTrue,
          );
          changes.clear();
          for (final state in <PlayerState>[
            first.copyWith(isChangingSource: true, isPlaying: false),
            second.copyWith(
              processingState: ProcessingState.loading,
              isPlaying: false,
            ),
            second.copyWith(
              processingState: ProcessingState.buffering,
              isPlaying: false,
            ),
            second,
          ]) {
            final next = snapshot(state);
            if (state.isLoading) {
              // UI play-button disabling is independent of MPRIS availability.
              expect(next.canPlay, isFalse);
            }
            await service.updateSnapshot(next);
            final properties = await _getPlayerProperties(client);
            expect(properties['CanPlay']!.asBoolean(), isTrue);
            expect(
              properties['PlaybackStatus']!.asString(),
              playbackRequested ? 'Playing' : 'Paused',
            );
            expect(
              properties['Metadata']!
                  .asStringVariantDict()['xesam:title']!
                  .asString(),
              state.currentSong!.title,
            );
          }
          await pumpEventQueue();
          expect(
            changes.any((change) => change.containsKey('Metadata')),
            isTrue,
          );
          expect(
            changes.where((change) => change.containsKey('CanPlay')),
            isEmpty,
          );

          // Real removal must still hide an unavailable player, and returning
          // from an empty session must publish the inverse capability change.
          await service.updateSnapshot(
            PlaybackSnapshot.fromState(PlayerState()),
          );
          final empty = await _getPlayerProperties(client);
          expect(empty['CanPlay']!.asBoolean(), isFalse);
          expect(empty['Metadata']!.asStringVariantDict(), isEmpty);
          expect(empty['PlaybackStatus']!.asString(), 'Stopped');
          await service.updateSnapshot(snapshot(second));
          expect(
            (await _getPlayerProperties(client))['CanPlay']!.asBoolean(),
            isTrue,
          );
          await pumpEventQueue();
          expect(
            changes
                .where((change) => change.containsKey('CanPlay'))
                .map((change) => change['CanPlay']!.asBoolean()),
            <bool>[false, true],
          );
        } finally {
          await subscription.cancel();
          await client.close();
          await service.dispose();
        }
      },
    );
  }

  test('publishes MPRIS CanPlay when starting with a loading track', () async {
    final loading = PlaybackSnapshot.fromState(
      PlayerState(
        currentSong: Song(id: 'loading', title: 'Loading song'),
        processingState: ProcessingState.loading,
      ),
      playbackRequested: true,
    );
    expect(loading.canPlay, isFalse);
    final service = LinuxMprisService(commands: _RecordingPlaybackCommands());
    final client = DBusClient.session();
    await service.updateSnapshot(loading);
    await service.start();
    try {
      final properties = await _getPlayerProperties(client);
      expect(properties['CanPlay']!.asBoolean(), isTrue);
      expect(properties['PlaybackStatus']!.asString(), 'Playing');
    } finally {
      await client.close();
      await service.dispose();
    }
  });

  test('does not advertise MPRIS CanPlay before a track is selected', () async {
    final service = LinuxMprisService(commands: _RecordingPlaybackCommands());
    final client = DBusClient.session();
    await service.start();
    try {
      final properties = await _getPlayerProperties(client);
      expect(properties['CanPlay']!.asBoolean(), isFalse);
      expect(properties['Metadata']!.asStringVariantDict(), isEmpty);
    } finally {
      await client.close();
      await service.dispose();
    }
  });

  test('reports repeat mode independently from shuffle', () async {
    final service = LinuxMprisService(commands: _RecordingPlaybackCommands());
    final client = DBusClient.session();
    await service.updateSnapshot(
      _snapshot(loopMode: LoopMode.all, shuffleEnabled: true),
    );
    await service.start();

    try {
      final properties = await _getPlayerProperties(client);
      expect(properties['Shuffle']!.asBoolean(), isTrue);
      expect(properties['LoopStatus']!.asString(), 'Playlist');
    } finally {
      await client.close();
      await service.dispose();
    }
  });

  test(
    'MPRIS Shuffle and LoopStatus writes use independent commands',
    () async {
      final commands = _RecordingPlaybackCommands();
      final service = LinuxMprisService(commands: commands);
      final client = DBusClient.session();
      await service.updateSnapshot(_snapshot(loopMode: LoopMode.all));
      await service.start();

      try {
        await _setPlayerProperty(client, 'Shuffle', const DBusBoolean(true));
        expect(commands.shuffleChanges, <bool>[true]);
        expect(commands.loopModeChanges, isEmpty);
        expect(commands.playbackModeChanges, isEmpty);

        await _setPlayerProperty(
          client,
          'LoopStatus',
          const DBusString('Track'),
        );
        expect(commands.loopModeChanges, <LoopMode>[LoopMode.one]);
        expect(commands.shuffleChanges, <bool>[true]);
        expect(commands.playbackModeChanges, isEmpty);
      } finally {
        await client.close();
        await service.dispose();
      }
    },
  );

  test('track IDs distinguish ambiguous library and entry ID pairs', () async {
    final commands = _RecordingPlaybackCommands();
    final service = LinuxMprisService(commands: commands);
    final client = DBusClient.session();
    await service.updateSnapshot(
      _snapshot(libraryId: 'library:part', entryId: 'entry'),
    );
    await service.start();

    try {
      final firstProperties = await _getPlayerProperties(client);
      final firstTrackId = firstProperties['Metadata']!
          .asStringVariantDict()['mpris:trackid']!
          .asObjectPath();

      await service.updateSnapshot(
        _snapshot(libraryId: 'library', entryId: 'part:entry'),
      );
      final secondProperties = await _getPlayerProperties(client);
      final secondTrackId = secondProperties['Metadata']!
          .asStringVariantDict()['mpris:trackid']!
          .asObjectPath();
      expect(secondTrackId, isNot(firstTrackId));

      await client.callMethod(
        destination: _busName,
        path: DBusObjectPath(_objectPath),
        interface: _playerInterface,
        name: 'SetPosition',
        values: <DBusValue>[firstTrackId, const DBusInt64(60000000)],
        replySignature: DBusSignature(''),
      );
      expect(commands.seeks, isEmpty);
    } finally {
      await client.close();
      await service.dispose();
    }
  });

  test('SetPosition validates track identity and publishes Seeked', () async {
    final commands = _RecordingPlaybackCommands();
    final service = LinuxMprisService(commands: commands);
    final client = DBusClient.session();
    await service.updateSnapshot(_snapshot());
    await service.start();
    final seeked = Completer<DBusSignal>();
    final subscription =
        DBusSignalStream(
          client,
          sender: _busName,
          interface: _playerInterface,
          name: 'Seeked',
          path: DBusObjectPath(_objectPath),
          signature: DBusSignature('x'),
        ).listen((signal) {
          if (!seeked.isCompleted) seeked.complete(signal);
        });

    try {
      await pumpEventQueue();
      final initial = await _getPlayerProperties(client);
      final metadata = initial['Metadata']!.asStringVariantDict();
      final trackPath = metadata['mpris:trackid']!.asObjectPath();

      await client.callMethod(
        destination: _busName,
        path: DBusObjectPath(_objectPath),
        interface: _playerInterface,
        name: 'SetPosition',
        values: <DBusValue>[
          DBusObjectPath('$_objectPath/Track/stale'),
          const DBusInt64(60000000),
        ],
        replySignature: DBusSignature(''),
      );
      expect(commands.seeks, isEmpty);

      await client.callMethod(
        destination: _busName,
        path: DBusObjectPath(_objectPath),
        interface: _playerInterface,
        name: 'SetPosition',
        values: <DBusValue>[trackPath, const DBusInt64(240000000)],
        replySignature: DBusSignature(''),
      );
      expect(commands.seeks, <Duration>[const Duration(minutes: 3)]);

      final seekSignal = await seeked.future.timeout(
        const Duration(seconds: 2),
      );
      expect(seekSignal.values.single.asInt64(), 180000000);
    } finally {
      await subscription.cancel();
      await client.close();
      await service.dispose();
    }
  });

  test('normal position jumps do not publish Seeked', () async {
    final commands = _RecordingPlaybackCommands();
    final service = LinuxMprisService(commands: commands);
    final client = DBusClient.session();
    await service.updateSnapshot(_snapshot());
    await service.start();
    final seeked = <Duration>[];
    final explicitSeek = Completer<Duration>();
    final subscription =
        DBusSignalStream(
          client,
          sender: _busName,
          interface: _playerInterface,
          name: 'Seeked',
          path: DBusObjectPath(_objectPath),
          signature: DBusSignature('x'),
        ).listen((signal) {
          final position = Duration(
            microseconds: signal.values.single.asInt64(),
          );
          seeked.add(position);
          if (!explicitSeek.isCompleted) explicitSeek.complete(position);
        });

    try {
      await pumpEventQueue();
      await service.updateSnapshot(
        _snapshot(position: const Duration(seconds: 25)),
      );
      await pumpEventQueue();
      expect(seeked, isEmpty);

      await service.updateSnapshot(
        _snapshot(
          position: const Duration(seconds: 90),
          positionSeekRevision: 1,
        ),
      );
      expect(
        await explicitSeek.future.timeout(const Duration(seconds: 2)),
        const Duration(seconds: 90),
      );
      expect(seeked, <Duration>[const Duration(seconds: 90)]);
    } finally {
      await subscription.cancel();
      await client.close();
      await service.dispose();
    }
  });

  test(
    'remote command errors return a D-Bus failure and keep service alive',
    () async {
      final commands = _RecordingPlaybackCommands()..failNext = true;
      final service = LinuxMprisService(commands: commands);
      final client = DBusClient.session();
      await service.updateSnapshot(_snapshot());
      await service.start();

      try {
        await expectLater(
          client.callMethod(
            destination: _busName,
            path: DBusObjectPath(_objectPath),
            interface: _playerInterface,
            name: 'Next',
            replySignature: DBusSignature(''),
          ),
          throwsA(isA<DBusFailedException>()),
        );

        await client.callMethod(
          destination: _busName,
          path: DBusObjectPath(_objectPath),
          interface: _playerInterface,
          name: 'Next',
          replySignature: DBusSignature(''),
        );
        expect(commands.nextCount, 1);
      } finally {
        await client.close();
        await service.dispose();
      }
    },
  );

  test(
    'publishes only a resolved local artwork URI and clears stale art',
    () async {
      final commands = _RecordingPlaybackCommands();
      final service = LinuxMprisService(
        commands: commands,
        artworkResolver: (_) async => Uri.file('/tmp/echo-cover.png'),
      );
      final client = DBusClient.session();
      await service.updateSnapshot(_snapshot());
      await service.start();

      try {
        await pumpEventQueue();
        final withArtwork = await _getPlayerProperties(client);
        final metadata = withArtwork['Metadata']!.asStringVariantDict();
        expect(
          metadata['mpris:artUrl']!.asString(),
          'file:///tmp/echo-cover.png',
        );
        expect(
          metadata['mpris:artUrl']!.asString(),
          isNot(contains('example.invalid')),
        );

        await service.updateSnapshot(_snapshot(artworkReference: null));
        final withoutArtwork = await _getPlayerProperties(client);
        expect(
          withoutArtwork['Metadata']!.asStringVariantDict().containsKey(
            'mpris:artUrl',
          ),
          isFalse,
        );
      } finally {
        await client.close();
        await service.dispose();
      }
    },
  );

  test(
    'ignores artwork that arrives after the current track changed',
    () async {
      final commands = _RecordingPlaybackCommands();
      final lateArtwork = Completer<Uri?>();
      final service = LinuxMprisService(
        commands: commands,
        artworkResolver: (snapshot) => snapshot.songId == 'old-song'
            ? lateArtwork.future
            : Future<Uri?>.value(Uri.file('/tmp/current-cover.png')),
      );
      final client = DBusClient.session();
      await service.updateSnapshot(
        _snapshot(songId: 'old-song', entryId: 'old-entry'),
      );
      await service.start();

      try {
        await service.updateSnapshot(
          _snapshot(songId: 'new-song', entryId: 'new-entry'),
        );
        await pumpEventQueue();
        lateArtwork.complete(Uri.file('/tmp/old-cover.png'));
        await pumpEventQueue();

        final properties = await _getPlayerProperties(client);
        final metadata = properties['Metadata']!.asStringVariantDict();
        expect(
          metadata['mpris:artUrl']!.asString(),
          'file:///tmp/current-cover.png',
        );
      } finally {
        if (!lateArtwork.isCompleted) lateArtwork.complete(null);
        await client.close();
        await service.dispose();
      }
    },
  );

  test(
    'library identity separates an otherwise identical track and artwork',
    () async {
      final commands = _RecordingPlaybackCommands();
      final oldArtwork = Completer<Uri?>();
      final service = LinuxMprisService(
        commands: commands,
        artworkResolver: (snapshot) => snapshot.libraryId == 'library-a'
            ? oldArtwork.future
            : Future<Uri?>.value(Uri.file('/tmp/library-b-cover.png')),
      );
      final client = DBusClient.session();
      await service.updateSnapshot(_snapshot(libraryId: 'library-a'));
      await service.start();

      try {
        await pumpEventQueue();
        final firstProperties = await _getPlayerProperties(client);
        final firstMetadata = firstProperties['Metadata']!
            .asStringVariantDict();
        final firstTrackId = firstMetadata['mpris:trackid']!.asObjectPath();

        await service.updateSnapshot(_snapshot(libraryId: 'library-b'));
        await pumpEventQueue();
        oldArtwork.complete(Uri.file('/tmp/library-a-cover.png'));
        await pumpEventQueue();

        final secondProperties = await _getPlayerProperties(client);
        final secondMetadata = secondProperties['Metadata']!
            .asStringVariantDict();
        expect(
          secondMetadata['mpris:trackid']!.asObjectPath(),
          isNot(firstTrackId),
        );
        expect(
          secondMetadata['mpris:artUrl']!.asString(),
          'file:///tmp/library-b-cover.png',
        );
      } finally {
        if (!oldArtwork.isCompleted) oldArtwork.complete(null);
        await client.close();
        await service.dispose();
      }
    },
  );
}

Future<String?> _getLyrics(DBusClient client) async {
  final properties = await _getPlayerProperties(client);
  return properties['Metadata']!
      .asStringVariantDict()['xesam:asText']
      ?.asString();
}

Future<Map<String, DBusValue>> _getPlayerProperties(DBusClient client) async {
  final result = await client.callMethod(
    destination: _busName,
    path: DBusObjectPath(_objectPath),
    interface: _propertiesInterface,
    name: 'GetAll',
    values: <DBusValue>[const DBusString(_playerInterface)],
    replySignature: DBusSignature('a{sv}'),
  );
  return result.returnValues.single.asStringVariantDict();
}

Future<void> _setPlayerProperty(
  DBusClient client,
  String name,
  DBusValue value,
) async {
  await client.callMethod(
    destination: _busName,
    path: DBusObjectPath(_objectPath),
    interface: _propertiesInterface,
    name: 'Set',
    values: <DBusValue>[
      const DBusString(_playerInterface),
      DBusString(name),
      DBusVariant(value),
    ],
    replySignature: DBusSignature(''),
  );
}

PlaybackSnapshot _snapshot({
  bool isPlaying = false,
  String? libraryId,
  LoopMode loopMode = LoopMode.all,
  bool shuffleEnabled = false,
  String? artworkReference = 'https://example.invalid/cover.jpg',
  String songId = 'song-1',
  String entryId = 'entry-1',
  Duration position = const Duration(seconds: 20),
  int positionSeekRevision = 0,
}) => PlaybackSnapshot(
  libraryId: libraryId,
  songId: songId,
  entryId: entryId,
  title: 'Echo Song',
  artist: 'Echo Artist',
  album: 'Echo Album',
  artworkReference: artworkReference,
  position: position,
  positionSeekRevision: positionSeekRevision,
  duration: const Duration(minutes: 3),
  isPlaying: isPlaying,
  playbackRequested: isPlaying,
  isStopped: false,
  isLoading: false,
  hasError: false,
  canPlay: true,
  canPause: isPlaying,
  canGoNext: true,
  canGoPrevious: true,
  canSeek: true,
  volume: 0.75,
  isMuted: false,
  loopMode: loopMode,
  shuffleEnabled: shuffleEnabled,
);

class _RecordingPlaybackCommands implements PlaybackCommands {
  int nextCount = 0;
  final List<Duration> seeks = <Duration>[];
  final List<PlaybackMode> playbackModeChanges = <PlaybackMode>[];
  final List<LoopMode> loopModeChanges = <LoopMode>[];
  final List<bool> shuffleChanges = <bool>[];
  bool failNext = false;

  @override
  Future<void> next() async {
    if (failNext) {
      failNext = false;
      throw StateError('Simulated playback command failure');
    }
    nextCount++;
  }

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> togglePlayPause() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> previous() async {}

  @override
  Future<void> setUserVolume(double volume) async {}

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> setPlaybackMode(
    PlaybackMode mode, {
    bool persist = true,
  }) async => playbackModeChanges.add(mode);

  @override
  Future<void> cycleLoopMode() async {}

  @override
  Future<void> setLoopMode(LoopMode mode) async => loopModeChanges.add(mode);

  @override
  Future<void> setShuffleEnabled(bool enabled) async =>
      shuffleChanges.add(enabled);

  @override
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {}

  @override
  Future<void> playPreviewSong(Song song) async {}

  @override
  Future<void> playNext(Song song) async {}

  @override
  void addToQueue(Song song) {}

  @override
  void addAllToQueue(List<Song> songs) {}

  @override
  Future<void> cyclePlaybackMode() async {}

  @override
  Future<void> clearQueue() async {}

  @override
  Future<void> skipToQueueEntry(String entryId) async {}

  @override
  void removeQueueEntry(String entryId) {}

  @override
  void reorderQueue(int oldIndex, int newIndex) {}
}
