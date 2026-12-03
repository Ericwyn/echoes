import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Shared disk-cache identity for every surface that displays cover artwork.
///
/// The cache key deliberately identifies the artwork resource, not the
/// authenticated URL used to fetch it. Subsonic token/salt URLs are therefore
/// stable across requests while the URL is still allowed to change.
class CoverCachePolicy {
  const CoverCachePolicy._();

  static const int smallRequestSize = 320;
  static const int largeRequestSize = 768;

  static const Set<String> _volatileQueryKeys = <String>{
    't',
    's',
    'u',
    'p',
    'apiKey',
    'password',
    'token',
    'auth',
    'signature',
    'sig',
    'expires',
    'exp',
  };

  /// Collapses arbitrary UI sizes into the two disk-cache image tiers.
  static int bucketFor(int? requestedSize) {
    if (requestedSize == null || requestedSize <= smallRequestSize) {
      return smallRequestSize;
    }
    return largeRequestSize;
  }

  static String serverKey({
    required String libraryId,
    required String coverArtId,
    required int requestSize,
  }) {
    final scope = libraryId.trim().isEmpty ? 'unscoped' : libraryId.trim();
    final bucket = bucketFor(requestSize);
    return 'cover:v2:${_token(scope)}:server:${_token(coverArtId.trim())}:$bucket';
  }

  static String urlKey({
    required String libraryId,
    required String url,
    required int requestSize,
  }) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) {
      return 'cover:v2:${_token(libraryId.trim())}:invalid:$requestSize';
    }

    final serverCoverArtId = subsonicCoverArtIdFromUrl(uri);
    if (serverCoverArtId != null) {
      return serverKey(
        libraryId: libraryId,
        coverArtId: serverCoverArtId,
        requestSize: requestSize,
      );
    }

    final scope = libraryId.trim().isEmpty
        ? '${uri.scheme}://${uri.authority}'
        : libraryId.trim();
    final normalizedUrl = normalizeUrlForCache(uri);
    final bucket = bucketFor(requestSize);
    return 'cover:v2:${_token(scope)}:url:${_token(normalizedUrl)}:$bucket';
  }

  /// Extracts the stable Subsonic cover id while ignoring volatile auth params.
  static String? subsonicCoverArtIdFromUrl(Uri uri) {
    final path = uri.path.toLowerCase();
    if (!path.endsWith('/getcoverart') && !path.endsWith('/getcoverart.view')) {
      return null;
    }
    final id = uri.queryParameters['id']?.trim();
    return id == null || id.isEmpty ? null : id;
  }

  /// Produces a deterministic URL identity without credentials or fragments.
  static String normalizeUrlForCache(Uri uri) {
    final query = <String, String>{};
    final keys = uri.queryParametersAll.keys.toList()..sort();
    for (final key in keys) {
      if (_volatileQueryKeys.contains(key)) continue;
      final values = uri.queryParametersAll[key];
      if (values == null || values.isEmpty) continue;
      query[key] = values.join(',');
    }

    final normalized = uri.replace(
      scheme: uri.scheme.toLowerCase(),
      host: uri.host.toLowerCase(),
      userInfo: '',
      query: query.isEmpty ? '' : null,
      queryParameters: query.isEmpty ? null : query,
      fragment: '',
    );
    return normalized.normalizePath().toString();
  }

  static String _token(String value) =>
      sha256.convert(utf8.encode(value)).toString().substring(0, 20);
}
