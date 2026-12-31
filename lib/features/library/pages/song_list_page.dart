import 'dart:async';
import 'dart:math' as math;

import 'package:azlistview/azlistview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../../core/design/echo_design.dart';
import '../../../core/utils/logger.dart';
import '../../../data/models/song.dart';
import '../../../data/sources/local_storage.dart';
import '../../../providers/library_index_provider.dart';
import '../../../providers/music_provider.dart';
import '../../../providers/navigation_provider.dart';
import '../../../providers/player_provider.dart';
import '../../../utils/az_item.dart';
import '../utils/library_sorting.dart';
import '../widgets/library_collection_components.dart';
import '../../player/widgets/song_options_sheet.dart';
import '../../../widgets/song_list_item.dart';
import '../../../widgets/visible_remote_retry_scope.dart';

final allSongsSortOptionProvider = StateProvider<SongSortOption?>(
  (ref) => null,
);

class SongListPage extends ConsumerStatefulWidget {
  const SongListPage({super.key});

  @override
  ConsumerState<SongListPage> createState() => _SongListPageState();
}

class _SongListPageState extends ConsumerState<SongListPage> {
  List<AzItem<Song>> _azSongs = [];
  List<Song> _displaySongs = [];
  SongSortOption _sortOption = SongSortOption.alphabeticalAsc;
  List<Song>? _sourceSongs;
  SongSortOption? _processedSort;
  List<String> _indexTags = const [];
  late final ItemPositionsListener _itemPositionsListener;
  final _coverWindow = ValueNotifier<(int, int)>((0, -1));
  bool _sortSelectionChanged = false;

  @override
  void initState() {
    super.initState();
    _itemPositionsListener = ItemPositionsListener.create();
    _itemPositionsListener.itemPositions.addListener(_onItemPositionsChanged);
    final remembered = ref.read(allSongsSortOptionProvider);
    if (remembered != null) {
      _sortOption = remembered;
    } else {
      unawaited(_restoreSortOption());
    }
  }

  Future<void> _restoreSortOption() async {
    try {
      final stored = await LocalStorage.getAllSongsSortOption();
      if (!mounted || _sortSelectionChanged) return;
      final restored = parseAllSongsSortOption(stored);
      ref.read(allSongsSortOptionProvider.notifier).state = restored;
      Logger.infoWithTag(
        'LIBRARY',
        'all_songs_sort restored=${restored.name} stored=$stored',
      );
      if (restored == _sortOption) return;
      setState(() => _sortOption = restored);
    } catch (error) {
      Logger.warnWithTag('LIBRARY', 'all_songs_sort restore failed', error);
    }
  }

  @override
  void dispose() {
    _itemPositionsListener.itemPositions.removeListener(
      _onItemPositionsChanged,
    );
    _coverWindow.dispose();
    super.dispose();
  }

  void _onItemPositionsChanged() {
    if (!mounted || _displaySongs.isEmpty) return;
    final positions = _itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return;

    var minVisibleIndex = _displaySongs.length;
    var maxVisibleIndex = -1;
    for (final p in positions) {
      if (p.itemTrailingEdge <= 0 || p.itemLeadingEdge >= 1) continue;
      minVisibleIndex = math.min(minVisibleIndex, p.index);
      maxVisibleIndex = math.max(maxVisibleIndex, p.index);
    }
    if (maxVisibleIndex < minVisibleIndex) return;

    final visibleCount = maxVisibleIndex - minVisibleIndex + 1;
    // Preload roughly one viewport of covers around the visible range.
    final extraTotal = math.max(1, visibleCount);
    final extraBefore = extraTotal ~/ 2;
    final extraAfter = extraTotal - extraBefore;

    final nextStart = math.max(0, minVisibleIndex - extraBefore);
    final nextEnd = math.min(
      _displaySongs.length - 1,
      maxVisibleIndex + extraAfter,
    );

    _coverWindow.value = (nextStart, nextEnd);
  }

  void _processSongs(List<Song> songs, LibraryIndex? index, List<int>? order) {
    // The provider publishes replacement snapshots. A partial metadata hash
    // would miss e.g. cover-only changes and hold on to stale Song objects.
    if (identical(songs, _sourceSongs) && _sortOption == _processedSort) return;
    if (_sortOption.usesAlphabeticalIndexBar) {
      _azSongs =
          index?.items(songs) ??
          songs.map((song) => AzItem.named(song, song.title)).toList();
      if (index == null) SuspensionUtil.sortListBySuspensionTag(_azSongs);
      SuspensionUtil.setShowSuspensionStatus(_azSongs);
      _indexTags = SuspensionUtil.getTagIndexList(_azSongs);
      _displaySongs = _azSongs.map((item) => item.data).toList();
    } else {
      _displaySongs = order == null
          ? sortSongs(songs, _sortOption)
          : [for (final i in order) songs[i]];
      _azSongs = const [];
    }
    _sourceSongs = songs;
    _processedSort = _sortOption;
  }

  Future<void> _showSortSheet() async {
    final selected = await showEchoBottomSheet<SongSortOption>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheetContext) => EchoBottomSheet(
        title: '歌曲排序',
        subtitle: '当前：${_sortOption.label}',
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.62,
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: selectableSongSortOptionsWithoutDefault.length,
            itemBuilder: (context, index) {
              final option = selectableSongSortOptionsWithoutDefault[index];
              return EchoActionRow(
                icon: option == _sortOption ? AppIcons.check : AppIcons.sort,
                title: option.label,
                selected: option == _sortOption,
                onPressed: () => Navigator.of(sheetContext).pop(option),
              );
            },
          ),
        ),
      ),
    );
    if (!mounted || selected == null || selected == _sortOption) return;
    setState(() {
      _sortSelectionChanged = true;
      _sortOption = selected;
    });
    ref.read(allSongsSortOptionProvider.notifier).state = selected;
    try {
      await LocalStorage.setAllSongsSortOption(selected.name);
      Logger.infoWithTag('LIBRARY', 'all_songs_sort saved=${selected.name}');
    } catch (error) {
      Logger.warnWithTag('LIBRARY', 'all_songs_sort save failed', error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final songsAsync = ref.watch(allSongsProvider);
    final loadFailed = ref.watch(allSongsLoadFailedProvider);
    final songCount = songsAsync.valueOrNull?.length;

    return VisibleRemoteRetryScope(
      branchIndex: catalogBranchIndex,
      debugLabel: 'song_list_page',
      shouldRetry: (ref) => loadFailed || songsAsync.hasError,
      onRetry: (ref) => ref.invalidate(allSongsProvider),
      child: EchoScaffold(
        topBar: EchoTopBar.back(
          context: context,
          title: '所有歌曲',
          subtitle: songCount == null
              ? _sortOption.label
              : '$songCount 首 · ${_sortOption.label}',
          actions: <Widget>[
            EchoIconButton(
              icon: AppIcons.sort,
              label: '歌曲排序：${_sortOption.label}',
              onPressed: () => unawaited(_showSortSheet()),
            ),
          ],
        ),
        body: songsAsync.when(
          data: (songs) {
            if (songs.isEmpty) {
              if (loadFailed) {
                return EchoErrorState(
                  title: '歌曲加载失败',
                  description: '请检查网络或服务器状态后重试。',
                  actionLabel: '重试',
                  onAction: () => ref.invalidate(allSongsProvider),
                );
              }
              return const EchoEmptyState(
                title: '暂无歌曲',
                description: '同步音乐库后，歌曲会显示在这里。',
                icon: AppIcons.music,
              );
            }

            LibraryIndex? index;
            List<int>? order;
            if (songs.length >= libraryWorkerThreshold) {
              if (_sortOption.usesAlphabeticalIndexBar) {
                final result = ref.watch(catalogIndexProvider(songs));
                if (result.isLoading) {
                  return const EchoMediaListSkeleton(count: 10);
                }
                index = result.valueOrNull;
              } else {
                final result = ref.watch(
                  songOrderProvider((
                    songs: songs,
                    sort: _sortOption,
                    stable: false,
                  )),
                );
                if (result.isLoading) {
                  return const EchoMediaListSkeleton(count: 10);
                }
                order = result.valueOrNull;
              }
            }
            _processSongs(songs, index, order);
            return _buildSongCollection();
          },
          loading: () => const EchoMediaListSkeleton(count: 10),
          error: (error, stackTrace) => EchoErrorState(
            title: '歌曲加载失败',
            description: '请检查网络或服务器状态后重试。',
            actionLabel: '重试',
            onAction: () => ref.invalidate(allSongsProvider),
          ),
        ),
      ),
    );
  }

  Widget _buildSongCollection() {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: _sortOption.usesAlphabeticalIndexBar
            ? EchoAzIndexReveal(
                builder: (context, opacity, _) => AzListView(
                  key: const PageStorageKey<String>(
                    'echo-all-songs-alphabetical-scroll',
                  ),
                  data: _azSongs,
                  itemCount: _azSongs.length,
                  padding: EdgeInsets.only(
                    bottom:
                        context.echoSpacing.xxl +
                        context.echoShellBottomObstruction,
                  ),
                  itemPositionsListener: _itemPositionsListener,
                  itemBuilder: (context, index) => _buildSongListItem(index),
                  indexBarData: _indexTags,
                  indexBarWidth: 24,
                  indexBarMargin: EdgeInsetsDirectional.only(
                    end: context.echoSpacing.xxs,
                  ),
                  indexBarOptions: echoIndexBarOptions(
                    context,
                    opacity: opacity,
                  ),
                ),
              )
            : ScrollablePositionedList.builder(
                key: const PageStorageKey<String>(
                  'echo-all-songs-sorted-scroll',
                ),
                itemCount: _displaySongs.length,
                padding: EdgeInsets.only(
                  bottom:
                      context.echoSpacing.xxl +
                      context.echoShellBottomObstruction,
                ),
                itemPositionsListener: _itemPositionsListener,
                itemBuilder: (context, index) => _buildSongListItem(index),
              ),
      ),
    );
  }

  Widget _buildSongListItem(int index) {
    final song = _displaySongs[index];
    // A new window shouldn't rebuild the scaffold, index or unchanged rows.
    // Keep the two variants only for the lifetime of this mounted list item.
    final padding = EdgeInsetsDirectional.fromSTEB(
      context.echoPageHorizontalPadding,
      context.echoSpacing.xs,
      _sortOption.usesAlphabeticalIndexBar
          ? 44
          : context.echoPageHorizontalPadding,
      context.echoSpacing.xs,
    );
    Widget row(bool load) => SongListItem(
      song: song,
      index: index,
      variant: SongListItemVariant.standard,
      // Null means "use song.artworkReference". An empty reference explicitly
      // requests a placeholder without starting a network load.
      coverArtId: load ? song.artworkReference : '',
      contentPadding: padding,
      onTap: () {
        ref
            .read(playbackCommandsProvider)
            .playQueue(_displaySongs, startIndex: index);
      },
      onLongPress: () {
        showSongOptionsSheet(context: context, song: song);
      },
    );
    Widget? loaded, placeholder;
    return ValueListenableBuilder<(int, int)>(
      valueListenable: _coverWindow,
      builder: (_, range, _) {
        if (index >= range.$1 && index <= range.$2) return loaded ??= row(true);
        return placeholder ??= row(false);
      },
    );
  }
}
