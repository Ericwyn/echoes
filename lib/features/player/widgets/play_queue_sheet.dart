import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/echo_design.dart';
import '../../../data/models/song.dart';
import '../../../providers/palette_provider.dart';
import '../../../providers/player_provider.dart';
import '../../../widgets/song_list_item.dart';
import 'song_action.dart';
import 'song_options_sheet.dart';

Future<void> showPlayQueueSheet({
  required BuildContext context,
  bool useRootNavigator = true,
}) {
  return showEchoBottomSheet<void>(
    context: context,
    useRootNavigator: useRootNavigator,
    isScrollControlled: true,
    builder: (_) => const PlayQueueSheet(),
  );
}

/// Playback queue bound to the production player provider.
class PlayQueueSheet extends ConsumerWidget {
  const PlayQueueSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueSnapshot = ref.watch(
      playerProvider.select(
        (state) => (
          playbackQueue: state.playbackQueue,
          isPlaying: state.isPlaying,
          processingState: state.processingState,
          isSeeking: state.isSeeking,
          isChangingSource: state.isChangingSource,
          hasPlaybackError: state.hasPlaybackError,
          shuffleEnabled: state.shuffleEnabled,
          loopMode: state.loopMode,
        ),
      ),
    );
    final visuals =
        ref.watch(playerSurfaceMediaVisualsProvider) ??
        EchoMediaVisuals.fromThemeColors(context.echoColors);
    final playerState = PlayerState(
      playbackQueue: queueSnapshot.playbackQueue,
      isPlaying: queueSnapshot.isPlaying,
      processingState: queueSnapshot.processingState,
      isSeeking: queueSnapshot.isSeeking,
      isChangingSource: queueSnapshot.isChangingSource,
      hasPlaybackError: queueSnapshot.hasPlaybackError,
      shuffleEnabled: queueSnapshot.shuffleEnabled,
      loopMode: queueSnapshot.loopMode,
    );
    final commands = ref.read(playbackCommandsProvider);

    return PlayQueueSheetView(
      playerState: playerState,
      mediaVisuals: visuals,
      onSelect: (index) async {
        final entryId = queueSnapshot.playbackQueue.entryIds[index];
        Navigator.of(context).pop();
        await Future<void>.delayed(Duration.zero);
        unawaited(commands.skipToQueueEntry(entryId));
      },
      onClear: () async {
        await commands.clearQueue();
        if (context.mounted) Navigator.of(context).pop();
      },
      onReorder: commands.reorderQueue,
      onOpenSongActions: (rowContext, index, song, entryId) {
        return showSongOptionsSheet(
          context: rowContext,
          song: song,
          mediaVisuals: visuals,
          extraActions: <SongAction>[
            SongAction(
              id: 'playback.queue.remove-entry',
              icon: AppIcons.removeCircle,
              title: '从队列移除',
              isDestructive: true,
              onPressed: () => commands.removeQueueEntry(entryId),
            ),
          ],
        );
      },
    );
  }
}

typedef QueueSongAction =
    Future<void> Function(
      BuildContext context,
      int index,
      Song song,
      String entryId,
    );

const _desktopAlbumMetadataMinWidth = 560.0;

class _QueueEntryAnchor {
  const _QueueEntryAnchor({
    required this.key,
    required this.index,
    required this.queueRevision,
  });

  final GlobalKey key;
  final int index;
  final int queueRevision;
}

/// Provider-free queue surface for deterministic gesture and a11y tests.
@visibleForTesting
class PlayQueueSheetView extends StatelessWidget {
  const PlayQueueSheetView({
    super.key,
    required this.playerState,
    required this.onSelect,
    required this.onClear,
    required this.onOpenSongActions,
    this.onReorder,
    this.mediaVisuals,
    this.albumColor,
  });

  final PlayerState playerState;
  final EchoMediaVisuals? mediaVisuals;

  /// Compatibility seed for provider-free tests and older call sites.
  final Color? albumColor;
  final Future<void> Function(int index) onSelect;
  final Future<void> Function() onClear;
  final QueueSongAction onOpenSongActions;
  final void Function(int oldIndex, int newIndex)? onReorder;

  @override
  Widget build(BuildContext context) {
    final queue = playerState.playbackQueue;
    final currentIndex = playerState.currentIndex;
    final topRadius = BorderRadius.only(
      topLeft: context.echoRadii.scene.topLeft,
      topRight: context.echoRadii.scene.topRight,
    );
    final visuals =
        mediaVisuals ??
        EchoMediaVisuals.fallback(
          seed: albumColor ?? EchoColors.contentTintFallback,
        );

    return EchoMediaColorScope(
      visuals: visuals,
      role: EchoMediaSurfaceRole.panel,
      child: DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) {
          return Semantics(
            container: true,
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: '播放队列',
            child: EchoSurface(
              level: EchoSurfaceLevel.modal,
              color: context.echoColors.surface,
              borderRadius: topRadius,
              clipBehavior: Clip.antiAlias,
              child: SafeArea(
                top: false,
                child: Column(
                  children: <Widget>[
                    SizedBox(height: context.echoSpacing.xs),
                    Center(
                      child: ExcludeSemantics(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: context.echoColors.divider,
                            borderRadius: context.echoRadii.pill,
                          ),
                          child: const SizedBox(width: 36, height: 4),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                        context.echoSpacing.md,
                        context.echoSpacing.sm,
                        context.echoSpacing.xs,
                        context.echoSpacing.sm,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Semantics(
                                  header: true,
                                  child: Text(
                                    '播放队列',
                                    style: context.echoTypography.headline,
                                  ),
                                ),
                                SizedBox(height: context.echoSpacing.xxs),
                                Text(
                                  currentIndex < 0
                                      ? '共 ${queue.length} 首'
                                      : '共 ${queue.length} 首 · 当前第 ${currentIndex + 1} 首 · 后续 ${queue.length - currentIndex - 1} 首',
                                  style: context.echoTypography.metadata,
                                ),
                              ],
                            ),
                          ),
                          SizedBox(width: context.echoSpacing.sm),
                          EchoIconButton(
                            icon: AppIcons.close,
                            label: '关闭播放队列',
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                        ],
                      ),
                    ),
                    const EchoDivider(),
                    Expanded(
                      child: queue.isEmpty
                          ? const EchoEmptyState(
                              title: '队列为空',
                              description: '开始播放一首歌曲后，接下来的曲目会出现在这里。',
                              icon: AppIcons.queue,
                            )
                          : PlaybackQueueContent(
                              scrollController: scrollController,
                              playerState: playerState,
                              onSelect: onSelect,
                              onOpenSongActions: onOpenSongActions,
                              onReorder: onReorder,
                            ),
                    ),
                    const EchoDivider(),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        context.echoSpacing.md,
                        context.echoSpacing.xs,
                        context.echoSpacing.md,
                        context.echoSpacing.sm,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: EchoButton.ghost(
                          label: '清空后续队列',
                          semanticLabel: '清空后续播放队列，保留当前曲目',
                          leadingIcon: AppIcons.clearAll,
                          onPressed: queue.isEmpty
                              ? null
                              : () => unawaited(onClear()),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Shared queue list used by both the phone sheet and desktop workspace.
/// Container-specific dismissal stays with the caller.
class PlaybackQueueContent extends StatefulWidget {
  const PlaybackQueueContent({
    super.key,
    required this.scrollController,
    required this.playerState,
    required this.onSelect,
    required this.onOpenSongActions,
    required this.onReorder,
    this.desktopInteraction = false,
    this.selectedEntryId,
    this.onEntrySelected,
    this.onDeleteEntry,
    this.locateCurrentRequestId = 0,
  }) : assert(
         !desktopInteraction ||
             (onEntrySelected != null && onDeleteEntry != null),
       );

  final ScrollController scrollController;
  final PlayerState playerState;
  final Future<void> Function(int index) onSelect;
  final QueueSongAction onOpenSongActions;
  final void Function(int oldIndex, int newIndex)? onReorder;
  final bool desktopInteraction;
  final String? selectedEntryId;
  final ValueChanged<String?>? onEntrySelected;
  final ValueChanged<String>? onDeleteEntry;
  final int locateCurrentRequestId;

  @override
  State<PlaybackQueueContent> createState() => _PlaybackQueueContentState();
}

class _PlaybackQueueContentState extends State<PlaybackQueueContent> {
  // Row anchors are pruned when their sliver children leave the cache extent;
  // retaining every visited GlobalKey makes long queues grow with scroll history.
  final Map<String, _QueueEntryAnchor> _entryKeys =
      <String, _QueueEntryAnchor>{};
  final FocusNode _focusNode = FocusNode(debugLabel: 'playback_queue');
  bool _positionScheduled = false;
  bool _entryKeyCleanupScheduled = false;
  String? _positionedEntryId;
  int? _dragRevision;
  bool? _dragShuffleEnabled;

  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_scheduleEntryKeyCleanup);
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_scheduleEntryKeyCleanup);
    _focusNode.dispose();
    super.dispose();
  }

  void _selectEntry(String? entryId) {
    widget.onEntrySelected?.call(entryId);
    if (widget.desktopInteraction) _focusNode.requestFocus();
  }

  void _activateEntry(int index) {
    if (index < 0 || index >= widget.playerState.queueEntryIds.length) return;
    if (widget.desktopInteraction) {
      _selectEntry(widget.playerState.queueEntryIds[index]);
    }
    unawaited(widget.onSelect(index));
  }

  KeyEventResult _handleKeyEvent(KeyEvent event) {
    if (!widget.desktopInteraction || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final entryId = widget.selectedEntryId;
    if (entryId == null) return KeyEventResult.ignored;
    final index = widget.playerState.queueEntryIds.indexOf(entryId);
    if (index < 0) {
      _selectEntry(null);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      _activateEntry(index);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.delete) {
      widget.onDeleteEntry?.call(entryId);
      _selectEntry(null);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void didUpdateWidget(covariant PlaybackQueueContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_scheduleEntryKeyCleanup);
      widget.scrollController.addListener(_scheduleEntryKeyCleanup);
    }
    if (oldWidget.playerState.currentEntryId !=
            widget.playerState.currentEntryId ||
        oldWidget.playerState.currentIndex != widget.playerState.currentIndex ||
        oldWidget.locateCurrentRequestId != widget.locateCurrentRequestId) {
      _positionScheduled = false;
      _positionedEntryId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.playerState;
    final activeEntries = state.playbackQueue.entries;
    _entryKeys.removeWhere((id, _) => !activeEntries.containsKey(id));
    _scheduleEntryKeyCleanup();
    // A variable-extent sliver must lay out every intervening row on a far
    // jump. Use a predictable two-line layout for large queues, retaining
    // wrapping for larger accessibility text and ordinary short queues.
    final scaler = MediaQuery.textScalerOf(context);
    final compact = state.playbackQueue.length >= 100 && scaler.scale(1) <= 1.3;
    final spacing = context.echoSpacing;
    double lineHeight(TextStyle style) =>
        (scaler.scale(style.fontSize!) * style.height!).ceilToDouble();
    final typography = context.echoTypography;
    final extent = compact
        ? max(
                48.0,
                lineHeight(typography.title) +
                    lineHeight(typography.metadata) +
                    spacing.xxs,
              ) +
              2 * spacing.xs +
              3 * spacing.xxs
        : null;
    _scheduleInitialPosition(context, extent);

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: (node, event) => _handleKeyEvent(event),
      child: ReorderableListView.builder(
        scrollController: widget.scrollController,
        itemExtent: extent,
        buildDefaultDragHandles: false,
        proxyDecorator: (child, index, animation) {
          return AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final progress = Curves.easeOut.transform(animation.value);
              final accent = context.echoColors.accent;
              return DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: context.echoRadii.control,
                  border: Border.all(
                    color: accent.withValues(alpha: 0.65 + 0.35 * progress),
                    width: 1.5,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: accent.withValues(alpha: 0.08 * progress),
                      blurRadius: 10 * progress,
                      spreadRadius: progress,
                    ),
                  ],
                ),
                child: child,
              );
            },
            child: child,
          );
        },
        padding: EdgeInsets.symmetric(vertical: context.echoSpacing.xs),
        itemCount: state.playbackQueue.length,
        onReorderStart: (_) {
          _dragRevision = widget.playerState.playbackQueue.revision;
          _dragShuffleEnabled = widget.playerState.shuffleEnabled;
        },
        onReorder: (oldIndex, newIndex) {
          final startedAt = _dragRevision;
          final startedWithShuffle = _dragShuffleEnabled;
          _dragRevision = null;
          _dragShuffleEnabled = null;
          if (startedAt != null &&
              (startedAt != widget.playerState.playbackQueue.revision ||
                  startedWithShuffle != widget.playerState.shuffleEnabled)) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(
                content: Text('队列已变化，排序已取消，请重新拖动。'),
                behavior: SnackBarBehavior.floating,
              ),
            );
            return;
          }
          widget.onReorder?.call(oldIndex, newIndex);
        },
        itemBuilder: (context, index) {
          final song = state.playbackQueue.songAt(index);
          final entryId = state.queueEntryIds[index];
          final Key rowKey;
          if (compact) {
            rowKey = ValueKey(entryId);
          } else {
            final key = _entryKeys[entryId]?.key ?? GlobalKey();
            rowKey = key;
            _entryKeys[entryId] = _QueueEntryAnchor(
              key: key,
              index: index,
              queueRevision: state.playbackQueue.revision,
            );
          }
          final isCurrent = index == state.currentIndex;
          final statusLabel = state.isLoading
              ? '正在加载'
              : state.isPlaying
              ? '正在播放'
              : '当前已暂停';
          final semanticsActions = <CustomSemanticsAction, VoidCallback>{};
          if (widget.onReorder != null && index > 0) {
            semanticsActions[const CustomSemanticsAction(label: '上移')] = () {
              widget.onReorder!(index, index - 1);
            };
          }
          if (widget.onReorder != null &&
              index < state.playbackQueue.length - 1) {
            semanticsActions[const CustomSemanticsAction(label: '下移')] = () {
              widget.onReorder!(index, index + 2);
            };
          }

          final songRow = LayoutBuilder(
            builder: (context, constraints) => EchoSongRow(
              index: index,
              song: song,
              variant: EchoSongRowVariant.standard,
              compact: compact,
              showAlbumMetadata:
                  widget.desktopInteraction &&
                  constraints.maxWidth >= _desktopAlbumMetadataMinWidth,
              isCurrent: isCurrent,
              isDimmed: state.currentIndex >= 0 && index < state.currentIndex,
              currentStatusLabel: statusLabel,
              currentIndicatorIcon: state.isPlaying
                  ? AppIcons.pause
                  : AppIcons.play,
              isCurrentLoading: state.isLoading,
              selected: widget.selectedEntryId == entryId,
              contentPadding: EdgeInsetsDirectional.fromSTEB(
                context.echoSpacing.md,
                context.echoSpacing.xs,
                context.echoSpacing.xs,
                context.echoSpacing.xs,
              ),
              innerPadding: isCurrent
                  ? EdgeInsets.symmetric(vertical: context.echoSpacing.xxs)
                  : EdgeInsets.zero,
              onPressed: widget.desktopInteraction
                  ? () => _selectEntry(entryId)
                  : () => _activateEntry(index),
              onDoubleTap: widget.desktopInteraction
                  ? () => _activateEntry(index)
                  : null,
              onKeyboardActivate: widget.desktopInteraction
                  ? () => _activateEntry(index)
                  : null,
              keyboardSpaceActivates: !widget.desktopInteraction,
              onPlayPressed: widget.desktopInteraction
                  ? () => _activateEntry(index)
                  : null,
              onMorePressed: () => unawaited(
                widget.onOpenSongActions(context, index, song, entryId),
              ),
              moreSemanticLabel: '${song.title}，更多操作',
            ),
          );
          final rowContent = widget.desktopInteraction
              ? Row(
                  children: <Widget>[
                    SizedBox(
                      width: 28,
                      child: Semantics(
                        label: isCurrent
                            ? '正在播放，第 ${index + 1} 首'
                            : '第 ${index + 1} 首',
                        child: ExcludeSemantics(
                          child: Center(
                            child: isCurrent
                                ? Icon(
                                    AppIcons.equalizer,
                                    size: 18,
                                    color: context.echoColors.accent,
                                  )
                                : Text(
                                    '${index + 1}',
                                    style: context.echoTypography.metadata
                                        .copyWith(
                                          color: context.echoColors.muted,
                                          fontFeatures: const <FontFeature>[
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: songRow),
                    if (widget.onReorder != null)
                      SizedBox(
                        width: 40,
                        height: 48,
                        child: ReorderableDragStartListener(
                          index: index,
                          child: Semantics(
                            button: true,
                            label: '拖动调整 ${song.title} 的顺序',
                            child: MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: Icon(
                                Icons.drag_indicator,
                                size: 20,
                                color: context.echoColors.muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                )
              : ReorderableDelayedDragStartListener(
                  index: index,
                  enabled: widget.onReorder != null,
                  child: songRow,
                );

          return GestureDetector(
            key: rowKey,
            onSecondaryTapDown: widget.desktopInteraction
                ? (details) => unawaited(
                    _showDesktopQueueContextMenu(
                      context: context,
                      details: details,
                      entryId: entryId,
                    ),
                  )
                : null,
            child: Padding(
              padding: EdgeInsets.only(bottom: context.echoSpacing.xxs),
              child: Semantics(
                container: widget.desktopInteraction,
                explicitChildNodes: widget.desktopInteraction,
                label: widget.onReorder == null
                    ? null
                    : widget.desktopInteraction
                    ? '使用拖动手柄调整 ${song.title} 的顺序'
                    : '长按并拖动 ${song.title}，调整播放顺序',
                customSemanticsActions: semanticsActions,
                child: rowContent,
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showDesktopQueueContextMenu({
    required BuildContext context,
    required TapDownDetails details,
    required String entryId,
  }) async {
    final overlay = Overlay.of(
      context,
      rootOverlay: true,
    ).context.findRenderObject();
    if (overlay is! RenderBox) return;

    final point = overlay.globalToLocal(details.globalPosition);
    final menuAction = await showMenu<String>(
      context: context,
      useRootNavigator: true,
      position: RelativeRect.fromLTRB(
        point.dx,
        point.dy,
        overlay.size.width - point.dx,
        overlay.size.height - point.dy,
      ),
      items: const <PopupMenuEntry<String>>[
        PopupMenuItem<String>(value: 'play', child: Text('播放此曲')),
        PopupMenuItem<String>(value: 'remove', child: Text('从队列移除')),
        PopupMenuItem<String>(value: 'more', child: Text('更多操作…')),
      ],
    );
    if (!mounted || menuAction == null) return;

    // Resolve the original stable identity after the menu closes. Queue
    // mutations may have changed row indices while the menu was open.
    final currentIndex = widget.playerState.queueEntryIds.indexOf(entryId);
    if (currentIndex < 0 ||
        currentIndex >= widget.playerState.playbackQueue.length) {
      return;
    }
    final currentSong = widget.playerState.playbackQueue.songAt(currentIndex);

    switch (menuAction) {
      case 'play':
        _activateEntry(currentIndex);
        break;
      case 'remove':
        widget.onDeleteEntry?.call(entryId);
        if (widget.selectedEntryId == entryId) _selectEntry(null);
        break;
      case 'more':
        unawaited(
          widget.onOpenSongActions(
            this.context,
            currentIndex,
            currentSong,
            entryId,
          ),
        );
        break;
      default:
        break;
    }
  }

  void _scheduleInitialPosition(BuildContext context, double? extent) {
    final currentIndex = widget.playerState.currentIndex;
    final currentEntryId = widget.playerState.currentEntryId;
    if (_positionScheduled ||
        currentIndex < 0 ||
        currentEntryId == _positionedEntryId) {
      return;
    }
    _positionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.scrollController.hasClients) {
        _positionScheduled = false;
        return;
      }
      if (extent != null) {
        final position = widget.scrollController.position;
        final index = widget.playerState.currentIndex;
        if (index >= 0) {
          final offset =
              context.echoSpacing.xs +
              index * extent -
              (position.viewportDimension - extent) * 0.35;
          position.jumpTo(
            offset
                .clamp(position.minScrollExtent, position.maxScrollExtent)
                .toDouble(),
          );
          _positionedEntryId = widget.playerState.currentEntryId;
        }
        _positionScheduled = false;
        return;
      }
      _positionCurrentEntry(context, attempt: 0);
    });
  }

  void _positionCurrentEntry(BuildContext context, {required int attempt}) {
    if (!mounted || !widget.scrollController.hasClients) {
      _positionScheduled = false;
      return;
    }

    final state = widget.playerState;
    final entryId = state.currentEntryId;
    final targetAnchor = entryId == null ? null : _entryKeys[entryId];
    final targetContext =
        targetAnchor?.queueRevision == state.playbackQueue.revision
        ? targetAnchor?.key.currentContext
        : null;
    if (targetContext != null) {
      unawaited(Scrollable.ensureVisible(targetContext, alignment: 0.35));
      _positionedEntryId = entryId;
      _positionScheduled = false;
      return;
    }

    final position = widget.scrollController.position;
    final samples = <({int index, double extent})>[];
    for (final entry in _entryKeys.entries) {
      final index = entry.value.index;
      if (entry.value.queueRevision != state.playbackQueue.revision) continue;
      final rowContext = entry.value.key.currentContext;
      final renderObject = rowContext?.findRenderObject();
      if (index < 0 || renderObject is! RenderBox || !renderObject.hasSize) {
        continue;
      }
      final extent = renderObject.size.height;
      if (extent > 0) samples.add((index: index, extent: extent));
    }
    samples.sort((first, second) => first.index.compareTo(second.index));

    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final estimatedExtent = samples.isEmpty
        ? 76 + max(0.0, textScale - 1) * 48
        : samples.fold<double>(0, (total, sample) => total + sample.extent) /
              samples.length;
    final anchorIndex = samples.isEmpty
        ? 0
        : samples[samples.length ~/ 2].index;
    final targetOffset =
        position.pixels + (state.currentIndex - anchorIndex) * estimatedExtent;
    position.jumpTo(
      targetOffset
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble(),
    );

    if (attempt >= 7) {
      _positionedEntryId = entryId;
      _positionScheduled = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _positionCurrentEntry(context, attempt: attempt + 1);
    });
  }

  void _scheduleEntryKeyCleanup() {
    if (_entryKeys.isEmpty || _entryKeyCleanupScheduled) return;
    _entryKeyCleanupScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _entryKeyCleanupScheduled = false;
      if (!mounted) return;
      final activeEntries = widget.playerState.playbackQueue.entries;
      final currentRevision = widget.playerState.playbackQueue.revision;
      _entryKeys.removeWhere((entryId, anchor) {
        return !activeEntries.containsKey(entryId) ||
            anchor.queueRevision != currentRevision ||
            anchor.key.currentContext == null;
      });
    });
  }
}
