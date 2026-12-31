import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/design/echo_design.dart';
import '../core/services/cover_cache_policy.dart';
import '../core/services/cover_request_scheduler.dart';
import '../core/utils/cover_ref_security.dart';
import '../providers/api_provider.dart';
import '../providers/cover_cache_provider.dart';
import '../providers/library_provider.dart';

class CoverArtImage extends ConsumerStatefulWidget {
  final String? coverArtId;
  final String? albumId;
  final bool playbackPriority;
  final double? size;
  final int? requestSize;
  final BoxFit fit;
  final String? semanticLabel;

  const CoverArtImage({
    super.key,
    required this.coverArtId,
    this.albumId,
    this.playbackPriority = false,
    this.size,
    this.requestSize,
    this.fit = BoxFit.cover,
    this.semanticLabel,
  });

  @override
  ConsumerState<CoverArtImage> createState() => _CoverArtImageState();
}

class _CoverArtImageState extends ConsumerState<CoverArtImage> {
  final Set<String> _failedReferences = <String>{};
  final Set<String> _aliasRememberRequests = <String>{};

  @override
  void didUpdateWidget(covariant CoverArtImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverArtId != widget.coverArtId ||
        oldWidget.albumId != widget.albumId) {
      _failedReferences.clear();
      _aliasRememberRequests.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.coverArtId?.trim() ?? '';
    if (raw.isEmpty) {
      return _buildPlaceholder(context);
    }

    final albumId = widget.albumId?.trim() ?? '';
    if (albumId.isEmpty) return _buildReference(context, raw);
    final libraryId = _resolveLibraryId();
    if (libraryId.isEmpty) return _buildReference(context, raw);
    ref.watch(
      coverAliasStoreProvider.select(
        (store) => store.referencesFor(libraryId, albumId),
      ),
    );
    final alias = ref
        .read(coverAliasStoreProvider)
        .lookup(libraryId, albumId, excludedReferences: _failedReferences);
    return _buildReference(context, alias ?? raw);
  }

  String _resolveLibraryId({bool includeActiveLibrary = false}) {
    final addressLibraryId = ref.watch(activeAddressProvider)?.libraryId.trim();
    if (addressLibraryId != null && addressLibraryId.isNotEmpty) {
      return addressLibraryId;
    }
    if (includeActiveLibrary || widget.albumId?.trim().isNotEmpty == true) {
      return ref.watch(activeLibraryProvider)?.id.trim() ?? '';
    }
    return '';
  }

  Widget _buildReference(BuildContext context, String reference) {
    final trustedCoverUrl = extractTrustedCoverUrl(reference);
    if (trustedCoverUrl != null) {
      final trustedUri = Uri.tryParse(trustedCoverUrl);
      final libraryId = _resolveLibraryId(
        includeActiveLibrary:
            trustedUri != null &&
            CoverCachePolicy.subsonicCoverArtIdFromUrl(trustedUri) != null,
      );
      final requestSize = _resolveBucket(context);
      return _buildNetworkImage(
        context,
        trustedCoverUrl,
        reference: reference,
        libraryId: libraryId,
        requestSize: requestSize,
        cacheKey: CoverCachePolicy.urlKey(
          libraryId: libraryId,
          url: trustedCoverUrl,
          requestSize: requestSize,
        ),
      );
    }

    final safeCoverArtId = sanitizeServerCoverArtId(reference);
    if (safeCoverArtId == null) {
      return _buildPlaceholder(context);
    }

    final libraryId = _resolveLibraryId(includeActiveLibrary: true);
    final requestSize = _resolveBucket(context);
    final apiClient = ref.watch(subsonicApiClientProvider);
    final coverUrl = apiClient.getCoverArtUrl(
      safeCoverArtId,
      size: requestSize,
    );
    if (coverUrl.isEmpty) {
      return _buildPlaceholder(context);
    }

    return _buildNetworkImage(
      context,
      coverUrl,
      reference: reference,
      libraryId: libraryId,
      requestSize: requestSize,
      cacheKey: CoverCachePolicy.serverKey(
        libraryId: libraryId,
        coverArtId: safeCoverArtId,
        requestSize: requestSize,
      ),
    );
  }

  int _resolveBucket(BuildContext context) {
    return CoverCachePolicy.bucketFor(_resolveCoverSize(context));
  }

  int _resolveCoverSize(BuildContext context) {
    if (widget.requestSize != null && widget.requestSize! > 0) {
      return widget.requestSize!;
    }

    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    if (widget.size != null && !widget.size!.isInfinite) {
      return (widget.size! * devicePixelRatio).ceil();
    }
    return CoverCachePolicy.smallRequestSize;
  }

  Widget _buildNetworkImage(
    BuildContext context,
    String imageUrl, {
    required String? reference,
    required String libraryId,
    required int requestSize,
    required String cacheKey,
  }) {
    final loadedLabel = widget.semanticLabel ?? '专辑封面';
    // Keep the shared URL and disk bucket, but don't decode a 320px image
    // for every 48dp row. Bound the number of memory-cache variants.
    final size = widget.size;
    final pixels = size == null || !size.isFinite || size <= 0
        ? requestSize
        : size * MediaQuery.devicePixelRatioOf(context);
    final decodeSize = pixels <= 96
        ? 96
        : pixels <= 192
        ? 192
        : requestSize;
    final request = (libraryId, cacheKey, decodeSize);
    return _ScheduledCover(
      key: ValueKey(request),
      request: request,
      scheduler: ref.watch(coverSchedulerProvider),
      playbackPriority: widget.playbackPriority,
      placeholder: _buildPlaceholder(
        context,
        isLoading: true,
        accessibilityLabel: loadedLabel,
      ),
      image: CachedNetworkImage(
        imageUrl: imageUrl,
        cacheKey: cacheKey,
        width: widget.size,
        height: widget.size,
        fit: widget.fit,
        memCacheWidth: decodeSize,
        memCacheHeight: decodeSize,
        imageBuilder: (context, imageProvider) {
          _scheduleAliasRemember(reference, libraryId);
          return Semantics(
            image: true,
            label: loadedLabel,
            child: ExcludeSemantics(
              child: Image(
                // CachedNetworkImage hands its original provider to this
                // builder. Reuse the same resize key as the loading layer.
                image: ResizeImage.resizeIfNeeded(
                  decodeSize,
                  decodeSize,
                  imageProvider,
                ),
                width: widget.size,
                height: widget.size,
                fit: widget.fit,
              ),
            ),
          );
        },
        placeholder: (context, url) => _buildPlaceholder(
          context,
          isLoading: true,
          accessibilityLabel: loadedLabel,
        ),
        errorWidget: (context, url, error) {
          _scheduleReferenceFailure(reference);
          return _buildPlaceholder(
            context,
            accessibilityLabel: widget.semanticLabel == null
                ? '暂无封面'
                : '${widget.semanticLabel}，不可用',
          );
        },
      ),
    );
  }

  void _scheduleAliasRemember(String? reference, String libraryId) {
    final albumId = widget.albumId?.trim() ?? '';
    final normalizedReference = reference?.trim() ?? '';
    if (albumId.isEmpty || libraryId.isEmpty || normalizedReference.isEmpty) {
      return;
    }

    final requestKey = '$libraryId\u0000$albumId\u0000$normalizedReference';
    if (!_aliasRememberRequests.add(requestKey)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(coverAliasStoreProvider)
          .remember(libraryId, albumId, normalizedReference);
    });
  }

  void _scheduleReferenceFailure(String? reference) {
    final normalizedReference = reference?.trim() ?? '';
    if (normalizedReference.isEmpty ||
        !_failedReferences.add(normalizedReference)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  Widget _buildPlaceholder(
    BuildContext context, {
    bool isLoading = false,
    bool semantic = true,
    String? accessibilityLabel,
  }) {
    final bgColor = context.echoColors.raised;
    final placeholder = SizedBox(
      width: widget.size,
      height: widget.size,
      child: isLoading
          ? _buildLoadingSkeleton()
          : ColoredBox(
              color: bgColor,
              child: Center(
                child: Icon(
                  AppIcons.music,
                  size: _getIconSize(),
                  color: context.echoColors.muted,
                ),
              ),
            ),
    );

    if (!semantic) return placeholder;

    return Semantics(
      image: true,
      label:
          accessibilityLabel ??
          (isLoading ? '封面加载中' : widget.semanticLabel ?? '暂无封面'),
      child: ExcludeSemantics(child: placeholder),
    );
  }

  Widget _buildLoadingSkeleton() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final boundedWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : null;
        final boundedHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : null;
        final fallbackExtent = boundedWidth ?? boundedHeight ?? 48.0;

        return EchoSkeleton(
          width: widget.size ?? boundedWidth ?? fallbackExtent,
          height: widget.size ?? boundedHeight ?? fallbackExtent,
          borderRadius: BorderRadius.zero,
        );
      },
    );
  }

  double? _getIconSize() {
    if (widget.size == null || widget.size!.isInfinite) {
      return 48;
    }
    return widget.size! * 0.5;
  }
}

class _ScheduledCover extends StatefulWidget {
  const _ScheduledCover({
    required super.key,
    required this.request,
    required this.scheduler,
    required this.playbackPriority,
    required this.placeholder,
    required this.image,
  });
  final (String, String, int) request;
  final CoverRequestScheduler scheduler;
  final bool playbackPriority;
  final Widget placeholder;
  final CachedNetworkImage image;

  @override
  State<_ScheduledCover> createState() => _ScheduledCoverState();
}

class _ScheduledCoverState extends State<_ScheduledCover> {
  VoidCallback? _cancel;
  bool _started = false;
  ScrollableState? _scrollable;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrollable = Scrollable.maybeOf(context);
    _syncRequest();
  }

  @override
  void didUpdateWidget(_ScheduledCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scheduler != widget.scheduler) {
      _cancel?.call();
      _cancel = null;
      _syncRequest();
    }
  }

  void _syncRequest() {
    if (_started) return;
    if (!TickerMode.valuesOf(context).enabled) {
      _cancel?.call();
      _cancel = null;
      return;
    }
    if (_cancel != null) return;
    // These providers return synchronous keys. A memory hit already has a
    // decoded image and should not flash a placeholder behind queued downloads.
    var cached = false;
    _provider.obtainKey(ImageConfiguration.empty).then((key) {
      cached = PaintingBinding.instance.imageCache.statusForKey(key).keepAlive;
    });
    if (cached) {
      _started = true;
      return;
    }
    _cancel = widget.scheduler.enqueue(
      key: widget.request,
      libraryId: widget.request.$1,
      priority: _priority,
      show: () => setState(() {
        _cancel = null;
        _started = true;
      }),
      load: _load,
    );
  }

  double? _priority() {
    if (!mounted) return null;
    if (widget.playbackPriority) return -1;
    final scrollable = _scrollable;
    if (scrollable == null) return 0;
    if (Scrollable.recommendDeferredLoadingForContext(context)) return null;
    final box = context.findRenderObject();
    final viewport = scrollable.context.findRenderObject();
    if (box is! RenderBox ||
        viewport is! RenderBox ||
        !box.hasSize ||
        !viewport.hasSize) {
      return 1;
    }
    final point = box.localToGlobal(
      box.size.center(Offset.zero),
      ancestor: viewport,
    );
    final vertical = scrollable.position.axis == Axis.vertical;
    final size = vertical ? viewport.size.height : viewport.size.width;
    final offset = vertical ? point.dy : point.dx;
    return size > 0 && offset.isFinite ? (offset / size - 0.5).abs() : 1;
  }

  ImageProvider get _provider {
    final (_, key, size) = widget.request;
    return ResizeImage.resizeIfNeeded(
      size,
      size,
      CachedNetworkImageProvider(widget.image.imageUrl, cacheKey: key),
    );
  }

  // Hold the slot until a decoded frame or error, even if this row scrolls
  // away. The mounted image handles errors and any album alias fallback.
  Future<void> _load() => precacheImage(_provider, context, onError: (_, _) {});

  @override
  void dispose() {
    _cancel?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _started ? RepaintBoundary(child: widget.image) : widget.placeholder;
}
