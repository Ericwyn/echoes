import 'package:echoes/core/theme/app_theme.dart';
import 'package:echoes/data/models/lyrics_line.dart';
import 'package:echoes/data/models/song.dart';
import 'package:echoes/data/models/structured_lyrics.dart';
import 'package:echoes/features/player/widgets/mini_player.dart';
import 'package:echoes/features/player/widgets/playback_controls.dart';
import 'package:echoes/features/player/widgets/player_scrubber.dart';
import 'package:echoes/features/player/widgets/synced_lyrics_view.dart';
import 'package:echoes/providers/palette_provider.dart';
import 'package:echoes/providers/player_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_player_notifier.dart';

void main() {
  final song = Song(id: 'same', title: 'Duplicate');
  final initial = PlayerState(
    currentSong: song,
    queue: [song, song],
    currentIndex: 1,
    duration: const Duration(minutes: 3),
  );
  Widget app(TestPlayerNotifier player, Widget child) => ProviderScope(
    overrides: [
      playerProvider.overrideWith((ref) => player),
      playerSurfaceMediaVisualsProvider.overrideWithValue(null),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );

  testWidgets(
    'lyrics rebuild only at line boundaries and catch up when shown',
    (tester) async {
      final player = TestPlayerNotifier(initial);
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      final lyrics = StructuredLyrics(
        synced: true,
        offsetMs: 300,
        lines: [
          LyricsLine(startMs: 0, value: 'First'),
          LyricsLine(startMs: 1000, value: 'Second'),
          LyricsLine(startMs: 2000, value: 'Third'),
        ],
      );
      await tester.pumpWidget(
        app(
          player,
          ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, enabled, child) =>
                TickerMode(enabled: enabled, child: child!),
            child: SyncedLyricsView(lyrics: lyrics),
          ),
        ),
      );
      await tester.pumpAndSettle();
      SyncedLyricsSurface surface() =>
          tester.widget(find.byType(SyncedLyricsSurface));
      final first = surface();
      for (var ms = 100; ms < 1300; ms += 100) {
        player.emit(initial.copyWith(position: Duration(milliseconds: ms)));
        await tester.pump();
        expect(surface(), same(first));
      }
      player.emit(
        initial.copyWith(position: const Duration(milliseconds: 1300)),
      );
      await tester.pumpAndSettle();
      expect(surface().lineIndex, 1);
      visible.value = false;
      await tester.pump();
      final hidden = surface();
      player.emit(initial.copyWith(position: const Duration(seconds: 3)));
      await tester.pump();
      expect(surface(), same(hidden));
      visible.value = true;
      await tester.pumpAndSettle();
      expect(surface().lineIndex, 2);
      player.emit(initial);
      await tester.pumpAndSettle();
      expect(surface().lineIndex, 0);
    },
  );

  testWidgets(
    'mini player reuses queue identities and isolates progress ticks',
    (tester) async {
      final player = TestPlayerNotifier(initial);
      await tester.pumpWidget(app(player, const MiniPlayer()));
      MiniPlayerView view() => tester.widget(find.byType(MiniPlayerView));
      final before = view();
      expect(before.playerState.playbackQueue, same(initial.playbackQueue));
      player.emit(initial.copyWith(position: const Duration(seconds: 10)));
      await tester.pump();
      expect(view(), same(before));
      player.emit(initial.copyWith(isPlaying: true));
      await tester.pump();
      expect(view().playerState.isPlaying, isTrue);
      expect(view().playerState.playbackQueue, same(initial.playbackQueue));
    },
  );

  testWidgets('progress follows inactive windows but pauses when hidden', (
    tester,
  ) async {
    final player = TestPlayerNotifier(initial);
    await tester.pumpWidget(app(player, const ProgressBar()));
    EchoPlayerScrubber scrubber() =>
        tester.widget(find.byType(EchoPlayerScrubber));
    final change = tester.binding.handleAppLifecycleStateChanged;
    addTearDown(() => change(AppLifecycleState.resumed));
    change(AppLifecycleState.inactive);
    player.emit(initial.copyWith(position: const Duration(seconds: 1)));
    await tester.pump();
    expect(scrubber().value, 1000);
    change(AppLifecycleState.hidden);
    await tester.pump();
    final hidden = scrubber();
    player.emit(initial.copyWith(position: const Duration(seconds: 4)));
    await tester.pump();
    expect(scrubber(), same(hidden));
    change(AppLifecycleState.inactive);
    change(AppLifecycleState.resumed);
    await tester.pump();
    expect(scrubber().value, 4000);
  });
}
