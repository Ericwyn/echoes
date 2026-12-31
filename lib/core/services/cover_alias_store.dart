import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Remembers which artwork successfully loaded for a library album.
///
/// The alias is process-local and intentionally only survives while the app is
/// running. Disk image caching remains owned by flutter_cache_manager.
class CoverAliasStore extends ChangeNotifier {
  CoverAliasStore({this.maxAlbums = 512, this.maxReferencesPerAlbum = 4});

  final int maxAlbums;
  final int maxReferencesPerAlbum;
  final LinkedHashMap<String, List<String>> _byAlbum =
      LinkedHashMap<String, List<String>>();

  String? lookup(
    String libraryId,
    String albumId, {
    Set<String> excludedReferences = const <String>{},
  }) {
    final key = _albumKey(libraryId, albumId);
    if (key == null) return null;
    final references = _byAlbum[key];
    if (references == null || references.isEmpty) return null;
    for (final reference in references.reversed) {
      if (!excludedReferences.contains(reference)) {
        _touch(key, references);
        return reference;
      }
    }
    return null;
  }

  void remember(String libraryId, String albumId, String reference) {
    final key = _albumKey(libraryId, albumId);
    final normalizedReference = reference.trim();
    if (key == null || normalizedReference.isEmpty) return;

    final previous = _byAlbum.remove(key);
    if (previous != null &&
        previous.isNotEmpty &&
        previous.last == normalizedReference) {
      _byAlbum[key] = previous;
      return;
    }
    final references = [...?previous];
    references.remove(normalizedReference);
    references.add(normalizedReference);
    while (references.length > maxReferencesPerAlbum) {
      references.removeAt(0);
    }
    _byAlbum[key] = List.unmodifiable(references);
    while (_byAlbum.length > maxAlbums) {
      _byAlbum.remove(_byAlbum.keys.first);
    }
    notifyListeners();
  }

  // Immutable per-album identity for Riverpod.select. Reading a selector must
  // not promote every visible album in the LRU on an unrelated notification.
  List<String>? referencesFor(String libraryId, String albumId) =>
      _byAlbum[_albumKey(libraryId, albumId)];

  int get albumCount => _byAlbum.length;

  String? _albumKey(String libraryId, String albumId) {
    final normalizedLibraryId = libraryId.trim();
    final normalizedAlbumId = albumId.trim();
    if (normalizedLibraryId.isEmpty || normalizedAlbumId.isEmpty) {
      return null;
    }
    return '$normalizedLibraryId:$normalizedAlbumId';
  }

  void _touch(String key, List<String> references) {
    if (_byAlbum.length <= 1 || _byAlbum.keys.last == key) return;
    _byAlbum.remove(key);
    _byAlbum[key] = references;
  }
}
