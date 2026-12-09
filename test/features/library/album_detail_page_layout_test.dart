import 'dart:async';

import 'package:dio/dio.dart';
import 'package:echoes/core/network/address_pool.dart';
import 'package:echoes/core/network/connectivity_monitor.dart';
import 'package:echoes/core/design/components/echo_page_route.dart';
import 'package:echoes/core/theme/app_theme.dart';
import 'package:echoes/data/models/album.dart';
import 'package:echoes/data/models/artist.dart';
import 'package:echoes/data/models/song.dart';
import 'package:echoes/data/repositories/music_repository.dart';
import 'package:echoes/features/library/pages/album_detail_page.dart';
import 'package:echoes/features/library/pages/artist_detail_page.dart';
import 'package:echoes/features/library/widgets/media_detail_components.dart';
import 'package:echoes/providers/api_provider.dart';
import 'package:echoes/providers/music_provider.dart';
import 'package:echoes/widgets/song_list_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'compact album header leaves three tracks visible at first paint',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final connectivityMonitor = ConnectivityMonitor(AddressPool(Dio()));
      addTearDown(connectivityMonitor.stop);

      final songs = List<Song>.generate(
        5,
        (index) => Song(
          id: 'song-${index + 1}',
          title: '第 ${index + 1} 首歌曲',
          artist: '测试歌手',
          album: '紧凑专辑',
          albumId: 'album-1',
          track: index + 1,
          duration: 180,
        ),
      );
      final album = Album(
        id: 'album-1',
        name: '紧凑专辑',
        artist: '测试歌手',
        songCount: songs.length,
        duration: 900,
        year: 2026,
        genre: '流行',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            connectivityMonitorProvider.overrideWithValue(connectivityMonitor),
            albumDetailProvider(album.id).overrideWith(
              (ref) async => AlbumDetail(album: album, songs: songs),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: 44, bottom: 34),
              ),
              child: AlbumDetailPage(albumId: album.id),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.getSize(find.byType(MediaDetailArtwork)).shortestSide, 112);

      final thirdTrack = find.ancestor(
        of: find.text('第 3 首歌曲'),
        matching: find.byType(SongListItem),
      );
      expect(thirdTrack, findsOneWidget);

      const miniPlayerAndNavigationHeight = 182.0;
      final visibleBottom =
          tester.view.physicalSize.height - miniPlayerAndNavigationHeight;
      expect(
        tester.getRect(thirdTrack).bottom,
        lessThanOrEqualTo(visibleBottom),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('desktop forward restores album detail sort selection', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final connectivityMonitor = ConnectivityMonitor(AddressPool(Dio()));
    addTearDown(connectivityMonitor.stop);
    final songs = <Song>[
      Song(
        id: 'zulu-track',
        title: 'Zulu track',
        artist: 'Test artist',
        album: 'History album',
        albumId: 'album-history',
        track: 1,
        duration: 180,
      ),
      Song(
        id: 'alpha-track',
        title: 'Alpha track',
        artist: 'Test artist',
        album: 'History album',
        albumId: 'album-history',
        track: 2,
        duration: 181,
      ),
    ];
    final album = Album(
      id: 'album-history',
      name: 'History album',
      artist: 'Test artist',
      songCount: songs.length,
      duration: 361,
    );
    late EchoPageRoute<void> albumRoute;
    const albumPage = AlbumDetailPage(albumId: 'album-history');

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          connectivityMonitorProvider.overrideWithValue(connectivityMonitor),
          albumDetailProvider(album.id).overrideWith(
            (ref) async => AlbumDetail(album: album, songs: songs),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: <Widget>[
                  TextButton(
                    key: const ValueKey<String>('open-album-history-route'),
                    onPressed: () {
                      albumRoute = EchoPageRoute<void>(
                        context: context,
                        builder: (_) => albumPage,
                      );
                      Navigator.of(context).push<void>(albumRoute);
                    },
                    child: const Text('Open album'),
                  ),
                  TextButton(
                    key: const ValueKey<String>('forward-album-history-route'),
                    onPressed: () => Navigator.of(
                      context,
                    ).push<void>(albumRoute.recreate(context)),
                    child: const Text('Forward album'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('open-album-history-route')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('歌曲排序：默认顺序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字母 A-Z'));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('forward-album-history-route')),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('歌曲排序：字母 A-Z'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Alpha track')).dy,
      lessThan(tester.getTopLeft(find.text('Zulu track')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('album artist opens the matching artist detail page', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final connectivityMonitor = ConnectivityMonitor(AddressPool(Dio()));
    addTearDown(connectivityMonitor.stop);
    final album = Album(
      id: 'album-artist',
      name: '歌手入口专辑',
      artist: '入口歌手',
      artistId: 'artist-entry',
      songCount: 1,
      duration: 180,
    );
    final song = Song(
      id: 'song-artist',
      title: '入口歌曲',
      artist: '入口歌手',
      artistId: 'artist-entry',
      album: album.name,
      albumId: album.id,
      duration: 180,
    );
    final artist = Artist(id: 'artist-entry', name: '入口歌手');

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          connectivityMonitorProvider.overrideWithValue(connectivityMonitor),
          albumDetailProvider(album.id).overrideWith(
            (ref) async => AlbumDetail(album: album, songs: <Song>[song]),
          ),
          artistDetailProvider(artist.id).overrideWith(
            (ref) async => ArtistDetail(
              artist: artist,
              albums: <Album>[album],
              songs: <Song>[song],
            ),
          ),
          topSongsByArtistProvider(
            artist.name,
          ).overrideWith((ref) async => <Song>[]),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: AlbumDetailPage(albumId: album.id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('查看歌手：入口歌手'));
    await tester.pumpAndSettle();

    final artistPage = tester.widget<ArtistDetailPage>(
      find.byType(ArtistDetailPage),
    );
    expect(artistPage.artistId, artist.id);
    expect(tester.takeException(), isNull);
  });

  testWidgets('artist top songs loading stays compact in the header', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final connectivityMonitor = ConnectivityMonitor(AddressPool(Dio()));
    addTearDown(connectivityMonitor.stop);
    final topSongs = Completer<List<Song>>();
    final artist = Artist(id: 'artist-loading', name: '加载歌手');
    final song = Song(
      id: 'song-loading',
      title: '立即可听的歌曲',
      artist: artist.name,
      artistId: artist.id,
      album: '加载专辑',
      albumId: 'album-loading',
      duration: 180,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          connectivityMonitorProvider.overrideWithValue(connectivityMonitor),
          artistDetailProvider(artist.id).overrideWith(
            (ref) async => ArtistDetail(
              artist: artist,
              albums: const <Album>[],
              songs: <Song>[song],
            ),
          ),
          topSongsByArtistProvider(
            artist.name,
          ).overrideWith((ref) => topSongs.future),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: ArtistDetailPage(artistId: artist.id),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('热门歌曲加载中'), findsOneWidget);
    expect(find.text('热门歌曲'), findsNothing);
    expect(find.text('所有歌曲'), findsOneWidget);
    expect(find.text(song.title), findsOneWidget);

    topSongs.complete(const <Song>[]);
    await tester.pumpAndSettle();
    expect(find.text('热门歌曲加载中'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
