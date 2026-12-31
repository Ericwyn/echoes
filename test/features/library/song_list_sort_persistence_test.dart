import 'package:dio/dio.dart';
import 'package:echoes/core/network/address_pool.dart';
import 'package:echoes/core/network/connectivity_monitor.dart';
import 'package:echoes/core/theme/app_theme.dart';
import 'package:echoes/data/models/song.dart';
import 'package:echoes/features/library/pages/song_list_page.dart';
import 'package:echoes/features/library/utils/library_sorting.dart';
import 'package:echoes/providers/api_provider.dart';
import 'package:echoes/providers/music_provider.dart';
import 'package:echoes/widgets/cover_art_image.dart';
import 'package:echoes/widgets/song_list_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('invalid saved all-songs sort falls back to alphabetical order', () {
    expect(
      parseAllSongsSortOption('removed-option'),
      SongSortOption.alphabeticalAsc,
    );
    expect(
      parseAllSongsSortOption(SongSortOption.updatedDesc.name),
      SongSortOption.updatedDesc,
    );
  });

  testWidgets('cover window keeps remote artwork off distant cached rows', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final monitor = ConnectivityMonitor(AddressPool(Dio()));
    addTearDown(monitor.stop);
    final songs = List.generate(
      200,
      (i) => Song(id: '$i', title: 'Song $i', duration: i, coverArt: 'art-$i'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectivityMonitorProvider.overrideWithValue(monitor),
          allSongsProvider.overrideWith((ref) async => songs),
          allSongsSortOptionProvider.overrideWith(
            (ref) => SongSortOption.durationAsc,
          ),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SongListPage()),
      ),
    );
    await tester.pumpAndSettle();
    final rows = find.byType(SongListItem, skipOffstage: false);
    final mounted = tester.widgetList<SongListItem>(rows).toList();
    expect(mounted.first.coverArtId, 'art-0');
    expect(mounted.last.coverArtId, isEmpty);
    final lastCover = find.descendant(
      of: rows.last,
      matching: find.byType(CoverArtImage, skipOffstage: false),
      skipOffstage: false,
    );
    expect(tester.widget<CoverArtImage>(lastCover).coverArtId, isEmpty);
    final before = mounted[3];
    await tester.drag(rows.at(3), const Offset(0, -155));
    await tester.pumpAndSettle();
    final after = tester
        .widgetList<SongListItem>(rows)
        .firstWhere((row) => row.index == 3);
    expect(after, same(before));
    expect(tester.takeException(), isNull);
  });

  testWidgets('all-songs sort survives leaving and reopening the page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final connectivityMonitor = ConnectivityMonitor(AddressPool(Dio()));
    addTearDown(connectivityMonitor.stop);

    final songs = <Song>[
      Song(id: 'short', title: 'Short', duration: 30),
      Song(id: 'long', title: 'Long', duration: 300),
    ];

    Widget buildPage() => ProviderScope(
      overrides: <Override>[
        connectivityMonitorProvider.overrideWithValue(connectivityMonitor),
        allSongsProvider.overrideWith((ref) async => songs),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const SongListPage()),
    );

    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('歌曲排序：字母 A-Z'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('时长从长到短'));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('歌曲排序：时长从长到短'), findsOneWidget);
    expect(
      (await SharedPreferences.getInstance()).getString(
        'all_songs_sort_option',
      ),
      SongSortOption.durationDesc.name,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('歌曲排序：时长从长到短'), findsOneWidget);
    expect(
      find.byKey(const PageStorageKey<String>('echo-all-songs-sorted-scroll')),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('歌曲排序：时长从长到短'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字母 A-Z'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const PageStorageKey<String>('echo-all-songs-alphabetical-scroll'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('歌曲排序：字母 A-Z'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('时长从长到短'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const PageStorageKey<String>('echo-all-songs-sorted-scroll')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
