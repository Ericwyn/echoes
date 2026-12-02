import 'dart:async';

import 'package:echoes/data/models/song.dart';
import 'package:echoes/providers/palette_provider.dart';
import 'package:echoes/providers/player_appearance_provider.dart';
import 'package:echoes/providers/player_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:palette_generator/palette_generator.dart';

import '../features/player/test_player_notifier.dart';

void main() {
  test(
    'navigation uses real cover colour and resets on missing, empty or failed extraction',
    () async {
      final enabled = StateProvider<bool>((ref) => true);
      final generation = StateProvider<int>((ref) => 0);
      final palette = _palette(const Color(0xFFFFD263));
      final player = TestPlayerNotifier(
        PlayerState(
          currentSong: Song(id: 'cover', title: 'Cover'),
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          playerProvider.overrideWith((ref) => player),
          dynamicPlayerBackgroundProvider.overrideWith(
            (ref) => _DynamicBackground(ref.watch(enabled)),
          ),
          currentSongPaletteProvider.overrideWith((ref) async {
            return switch (ref.watch(generation)) {
              0 => palette,
              1 => null,
              2 => PaletteGenerator.fromColors(<PaletteColor>[]),
              _ => throw StateError('cover unavailable'),
            };
          }),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        desktopNavigationAccentProvider,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);
      expect(subscription.read(), isNull);
      await container.pump();
      final accent = EchoMediaVisuals.fromPalette(palette).stageBase;
      expect(subscription.read(), accent);
      container.read(enabled.notifier).state = false;
      await container.pump();
      expect(subscription.read(), isNull);
      container.read(enabled.notifier).state = true;
      await container.pump();
      await container.read(currentSongPaletteProvider.future);
      await container.pump();
      expect(subscription.read(), accent);
      for (final value in <int>[1, 2, 3]) {
        container.read(generation.notifier).state = value;
        await container.pump();
        expect(subscription.read(), isNull);
      }
      container.read(generation.notifier).state = 0;
      await container.pump();
      await container.read(currentSongPaletteProvider.future);
      await container.pump();
      expect(subscription.read(), accent);
      player.emit(PlayerState());
      await container.pump();
      expect(subscription.read(), isNull);
    },
  );

  test(
    'loading a new cover does not retain the old track or accept stale extraction',
    () async {
      final player = TestPlayerNotifier(
        PlayerState(
          currentSong: Song(id: 'first', title: 'First'),
        ),
      );
      final pending = <String, Completer<PaletteGenerator?>>{
        for (final id in <String>['first', 'stale', 'last'])
          id: Completer<PaletteGenerator?>(),
      };
      final container = ProviderContainer(
        overrides: <Override>[
          playerProvider.overrideWith((ref) => player),
          dynamicPlayerBackgroundProvider.overrideWith(
            (ref) => _DynamicBackground(true),
          ),
          currentSongPaletteProvider.overrideWith(
            (ref) => pending[ref.watch(playerProvider).currentSong!.id]!.future,
          ),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        desktopNavigationAccentProvider,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);
      pending['first']!.complete(_palette(const Color(0xFFFFD263)));
      await container.pump();
      expect(subscription.read(), isNotNull);
      player.emit(
        PlayerState(
          currentSong: Song(id: 'stale', title: 'Stale'),
        ),
      );
      await container.pump();
      expect(subscription.read(), isNull);
      player.emit(
        PlayerState(
          currentSong: Song(id: 'last', title: 'Last'),
        ),
      );
      await container.pump();
      pending['stale']!.complete(_palette(const Color(0xFF7F2546)));
      await container.pump();
      expect(subscription.read(), isNull);
      final last = _palette(const Color(0xFF58A8E8));
      pending['last']!.complete(last);
      await container.pump();
      expect(subscription.read(), EchoMediaVisuals.fromPalette(last).stageBase);
    },
  );

  test('disabled navigation does not start palette extraction', () async {
    var loads = 0;
    final container = ProviderContainer(
      overrides: <Override>[
        dynamicPlayerBackgroundProvider.overrideWith(
          (ref) => _DynamicBackground(false),
        ),
        currentSongPaletteProvider.overrideWith((ref) async {
          loads++;
          return _palette(Colors.orange);
        }),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(desktopNavigationAccentProvider), isNull);
    await container.pump();
    expect(loads, 0);
  });
}

PaletteGenerator _palette(Color color) =>
    PaletteGenerator.fromColors(<PaletteColor>[PaletteColor(color, 100)]);

class _DynamicBackground extends StateNotifier<bool>
    implements DynamicPlayerBackgroundNotifier {
  _DynamicBackground(super.state);
  @override
  Future<void> ready = Future<void>.value();
  @override
  Future<void> setEnabled(bool enabled) async => state = enabled;
}
