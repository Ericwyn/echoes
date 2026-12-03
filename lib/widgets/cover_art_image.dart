import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/design/echo_design.dart';
import '../core/services/cover_alias_store.dart';
import '../core/services/cover_cache_policy.dart';
import '../core/utils/cover_ref_security.dart';
import '../providers/api_provider.dart';
import '../providers/cover_cache_provider.dart';
import '../providers/library_provider.dart';

class CoverArtImage extends ConsumerStatefulWidget {
  final String? coverArtId;
  final String? albumId;
  final double? size;
  final int? requestSize;
  final BoxFit fit;
  final String? semanticLabel;

  const CoverArtImage({
    super.key,
    required this.coverArtId,
    this.albumId,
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

    final aliasStore = ref.watch(coverAliasStoreProvider);
    return ListenableBuilder(
      listenable: aliasStore,
      builder: (context, _) {
        final selectedReference = _selectReference(aliasStore, raw);
        return _buildReference(context, selectedReference);
      },
    );
  }

  String _selectReference(CoverAliasStore aliasStore, String raw) {
    final albumId = widget.albumId?.trim() ?? '';
    if (albumId.isEmpty) return raw;

    final libraryId = _resolveLibraryId();
    final alias = aliasStore.lookup(
      libraryId,
      albumId,
      excludedReferences: _failedReferences,
    );
    if (alias != null && !_failedReferences.contains(alias)) {
      return alias;
    }
    return raw;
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
    return RepaintBoundary(
      child: CachedNetworkImage(
        imageUrl: imageUrl,
        cacheKey: cacheKey,
        width: widget.size,
        height: widget.size,
        fit: widget.fit,
        memCacheWidth: requestSize,
        memCacheHeight: requestSize,
        imageBuilder: (context, imageProvider) {
          _scheduleAliasRemember(reference, libraryId);
          return Semantics(
            image: true,
            label: loadedLabel,
            child: ExcludeSemantics(
              child: Image(
                image: imageProvider,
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
