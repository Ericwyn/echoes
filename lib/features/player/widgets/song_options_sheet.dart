import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/echo_design.dart';
import '../../../core/utils/network_error_notifier.dart';
import '../../../core/utils/toast_notifier.dart';
import '../../../data/models/song.dart';
import '../../../providers/api_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/offline_download_provider.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/playlist_provider.dart';
import '../../../widgets/echo_artwork.dart';
import 'song_action.dart';
import 'song_action_factory.dart';

enum SongOptionsSheetMode { full, offlineOnly }

Future<void> showSongOptionsSheet({
  required BuildContext context,
  required Song song,
  ValueChanged<String>? onOpenArtist,
  ValueChanged<String>? onOpenAlbum,
  bool useRootNavigator = true,
  List<SongAction> extraActions = const <SongAction>[],
  SongOptionsSheetMode mode = SongOptionsSheetMode.full,
  EchoMediaVisuals? mediaVisuals,
}) async {
  await showEchoBottomSheet<void>(
    context: context,
    useRootNavigator: useRootNavigator,
    isScrollControlled: true,
    builder: (_) {
      final sheet = _SongOptionsSheet(
        hostContext: context,
        song: song,
        onOpenArtist: onOpenArtist,
        onOpenAlbum: onOpenAlbum,
        extraActions: extraActions,
        mode: mode,
      );
      if (mediaVisuals == null) return sheet;
      return EchoMediaColorScope(
        visuals: mediaVisuals,
        role: EchoMediaSurfaceRole.panel,
        child: sheet,
      );
    },
  );
}

class _SongOptionsSheet extends ConsumerWidget {
  const _SongOptionsSheet({
    required this.hostContext,
    required this.song,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.extraActions,
    required this.mode,
  });

  final BuildContext hostContext;
  final Song song;
  final ValueChanged<String>? onOpenArtist;
  final ValueChanged<String>? onOpenAlbum;
  final List<SongAction> extraActions;
  final SongOptionsSheetMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentSongId = ref.watch(
      playerProvider.select((state) => state.currentSong?.id),
    );
    final artistName = song.artist?.trim().isNotEmpty == true
        ? song.artist!.trim()
        : '未知歌手';
    final albumName = song.album?.trim().isNotEmpty == true
        ? song.album!.trim()
        : '未知专辑';
    final libraryId = ref.watch(
      authStateProvider.select((state) => state.currentLibrary?.id ?? ''),
    );
    final embedConfig = ref.watch(activeEmbedServiceConfigProvider);
    final actions = SongActionFactory.forSong(
      container: ProviderScope.containerOf(hostContext, listen: false),
      hostContext: hostContext,
      song: song,
      onOpenArtist: onOpenArtist,
      onOpenAlbum: onOpenAlbum,
      currentSongId: currentSongId,
      libraryId: libraryId,
      embedConfig: embedConfig,
      offlineOnly: mode == SongOptionsSheetMode.offlineOnly,
      extraActions: extraActions,
      openPlaylistPicker: () async {
        if (!hostContext.mounted) return;
        await showEchoBottomSheet<void>(
          context: hostContext,
          useRootNavigator: true,
          isScrollControlled: true,
          builder: (_) =>
              _AddToPlaylistSheet(hostContext: hostContext, song: song),
        );
      },
    );

    return EchoBottomSheet(
      title: mode == SongOptionsSheetMode.offlineOnly
          ? '离线曲目操作'
          : song.isPreview
          ? '试听歌曲操作'
          : '歌曲操作',
      padding: EdgeInsets.fromLTRB(
        context.echoSpacing.md,
        0,
        context.echoSpacing.md,
        context.echoSpacing.md,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.74,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _SongSummary(
                song: song,
                artistName: artistName,
                albumName: albumName,
                onCopyTitle: () {
                  Clipboard.setData(ClipboardData(text: song.title));
                  ToastNotifier.show('已复制歌曲名: ${song.title}');
                },
              ),
              Padding(
                padding: EdgeInsets.symmetric(vertical: context.echoSpacing.xs),
                child: const EchoDivider(),
              ),
              for (final action in actions)
                _buildSongActionRow(context, action),
              if (mode != SongOptionsSheetMode.offlineOnly &&
                  extraActions.isNotEmpty) ...<Widget>[
                Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: context.echoSpacing.xs,
                  ),
                  child: const EchoDivider(),
                ),
                for (final action in extraActions)
                  _buildSongActionRow(context, action),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSongActionRow(BuildContext context, SongAction action) {
    final onPressed = action.isAvailable
        ? () => unawaited(_closeAndRun(context, () async => action.onPressed()))
        : null;
    final onLongPress = action.onLongPress == null
        ? null
        : () => unawaited(Future<void>.sync(action.onLongPress!));

    return _SongOptionRow(
      icon: action.icon,
      title: action.title,
      destructive: action.isDestructive,
      selected: action.isSelected,
      onPressed: onPressed,
      onLongPress: onLongPress,
    );
  }

  Future<void> _closeAndRun(
    BuildContext sheetContext,
    Future<void> Function() action,
  ) async {
    Navigator.of(sheetContext).pop();
    await Future<void>.delayed(Duration.zero);
    if (!hostContext.mounted) return;
    await action();
  }
}

class _SongSummary extends StatelessWidget {
  const _SongSummary({
    required this.song,
    required this.artistName,
    required this.albumName,
    required this.onCopyTitle,
  });

  final Song song;
  final String artistName;
  final String albumName;
  final VoidCallback onCopyTitle;

  @override
  Widget build(BuildContext context) {
    return EchoPressable(
      semanticLabel: '${song.title}，$artistName，$albumName，长按复制歌曲名',
      onLongPress: onCopyTitle,
      minimumSize: Size(
        double.infinity,
        context.echoInteraction.expandedSongRowHeight,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: context.echoSpacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            SizedBox.square(
              dimension: context.echoInteraction.minimumTouchTarget,
              child: EchoArtwork(
                coverArtId: song.artworkReference,
                albumId: song.albumId,
                semanticLabel: '${song.title} 封面',
                size: context.echoInteraction.minimumTouchTarget,
                requestSize: 192,
                borderRadius: context.echoRadii.detail,
              ),
            ),
            SizedBox(width: context.echoSpacing.sm),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    song.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.echoTypography.title,
                  ),
                  SizedBox(height: context.echoSpacing.xxs),
                  Text(
                    '$artistName · $albumName',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.echoTypography.metadata,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SongOptionRow extends StatelessWidget {
  const _SongOptionRow({
    required this.icon,
    required this.title,
    required this.onPressed,
    this.onLongPress,
    this.destructive = false,
    this.selected = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final bool destructive;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.echoColors;
    final enabled = onPressed != null || onLongPress != null;
    final accent = destructive ? colors.error : colors.accent;
    final foreground = enabled
        ? destructive
              ? colors.error
              : colors.ink
        : colors.onDisabled;

    return EchoPressable(
      semanticLabel: <String>[
        title,
        if (selected) '已选中',
        if (!enabled) '不可用',
      ].join('，'),
      selected: selected,
      onPressed: onPressed,
      onLongPress: onLongPress,
      minimumSize: Size(double.infinity, context.echoInteraction.songRowHeight),
      child: Ink(
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.1)
              : enabled
              ? Colors.transparent
              : colors.raised.withValues(alpha: 0.55),
          borderRadius: context.echoRadii.control,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: context.echoSpacing.xs,
            vertical: context.echoSpacing.xs,
          ),
          child: Row(
            children: <Widget>[
              SizedBox.square(
                dimension: context.echoInteraction.minimumTouchTarget,
                child: Center(
                  child: Icon(
                    icon,
                    size: 22,
                    color: enabled ? accent : colors.onDisabled,
                  ),
                ),
              ),
              SizedBox(width: context.echoSpacing.xs),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.echoTypography.title.copyWith(
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddToPlaylistSheet extends ConsumerWidget {
  const _AddToPlaylistSheet({required this.hostContext, required this.song});

  final BuildContext hostContext;
  final Song song;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlistsAsync = ref.watch(playlistsProvider);
    final loadFailed = ref.watch(playlistsLoadFailedProvider);

    return EchoBottomSheet(
      title: '添加到歌单',
      subtitle: song.title,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.62,
        ),
        child: playlistsAsync.when(
          data: (playlists) {
            if (playlists.isEmpty) {
              return EchoEmptyState(
                title: loadFailed ? '歌单加载失败' : '暂无歌单',
                description: loadFailed
                    ? '请检查网络或服务器状态后重试。'
                    : '创建歌单后，即可将这首歌曲加入收藏。',
                icon: loadFailed ? AppIcons.cloudOff : AppIcons.playlist,
                actionLabel: loadFailed ? '重试' : null,
                onAction: loadFailed
                    ? () => ref.invalidate(playlistsProvider)
                    : null,
                padding: EdgeInsets.all(context.echoSpacing.lg),
              );
            }

            return ListView.separated(
              shrinkWrap: true,
              itemCount: playlists.length,
              separatorBuilder: (context, index) => EchoDivider(
                inset:
                    context.echoInteraction.minimumTouchTarget +
                    context.echoSpacing.sm,
              ),
              itemBuilder: (context, index) {
                final playlist = playlists[index];
                return _PlaylistRow(
                  name: playlist.name,
                  songCount: playlist.songCount,
                  onPressed: () async {
                    Navigator.of(context).pop();
                    final repository = ref.read(playlistRepositoryProvider);
                    if (repository == null) {
                      NetworkErrorNotifier.show('未选择音乐库');
                      return;
                    }

                    try {
                      await ref.read(ensureActiveAddressProvider.future);
                      await repository.updatePlaylist(
                        playlistId: playlist.id,
                        songIdsToAdd: <String>[song.id],
                      );
                      ref.invalidate(playlistsProvider);
                      ref.invalidate(playlistDetailProvider(playlist.id));
                      if (hostContext.mounted) {
                        showEchoMessage(
                          hostContext,
                          '已添加到歌单「${playlist.name}」',
                        );
                      }
                    } catch (_) {
                      NetworkErrorNotifier.show('网络异常，添加失败');
                    }
                  },
                );
              },
            );
          },
          loading: () => const _PlaylistLoading(),
          error: (error, stackTrace) => EchoErrorState(
            title: '歌单加载失败',
            description: '请检查网络或服务器状态后重试。',
            actionLabel: '重试',
            onAction: () => ref.invalidate(playlistsProvider),
            padding: EdgeInsets.all(context.echoSpacing.lg),
          ),
        ),
      ),
    );
  }
}

class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow({
    required this.name,
    required this.songCount,
    required this.onPressed,
  });

  final String name;
  final int songCount;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    return EchoPressable(
      semanticLabel: '$name，$songCount 首歌曲',
      onPressed: () => unawaited(onPressed()),
      minimumSize: Size(
        double.infinity,
        context.echoInteraction.expandedSongRowHeight,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: context.echoSpacing.xs),
        child: Row(
          children: <Widget>[
            SizedBox.square(
              dimension: context.echoInteraction.minimumTouchTarget,
              child: Center(
                child: Icon(
                  AppIcons.playlist,
                  size: 22,
                  color: context.echoColors.accent,
                ),
              ),
            ),
            SizedBox(width: context.echoSpacing.sm),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.echoTypography.title,
                  ),
                  SizedBox(height: context.echoSpacing.xxs),
                  Text('$songCount 首', style: context.echoTypography.metadata),
                ],
              ),
            ),
            SizedBox(width: context.echoSpacing.xs),
            Icon(
              AppIcons.chevronRight,
              size: 20,
              color: context.echoColors.muted,
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistLoading extends StatelessWidget {
  const _PlaylistLoading();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 216,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          for (var index = 0; index < 3; index += 1) ...<Widget>[
            Row(
              children: <Widget>[
                const EchoSkeleton.circle(size: 48),
                SizedBox(width: context.echoSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const <Widget>[
                      EchoSkeleton.line(width: 180, height: 16),
                      SizedBox(height: 8),
                      EchoSkeleton.line(width: 72, height: 12),
                    ],
                  ),
                ),
              ],
            ),
            if (index < 2) SizedBox(height: context.echoSpacing.sm),
          ],
        ],
      ),
    );
  }
}
