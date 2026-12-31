import 'package:flutter_test/flutter_test.dart';
import 'package:echoes/data/models/artist.dart';

void main() {
  Map<String, dynamic> fullJson() => {
    'id': 'artist-1',
    'name': 'Test Artist',
    'coverArt': 'cover-artist-1',
    'albumCount': 5,
    'starred': '2024-03-01T00:00:00.000Z',
  };

  Map<String, dynamic> minimalJson() => {
    'id': 'artist-min',
    'name': 'Minimal Artist',
  };

  group('Artist.fromJson', () {
    test('parses full JSON', () {
      final artist = Artist.fromJson(fullJson());

      expect(artist.id, 'artist-1');
      expect(artist.name, 'Test Artist');
      expect(artist.coverArt, 'cover-artist-1');
      expect(artist.albumCount, 5);
      expect(artist.starred, true);
    });

    test('parses minimal JSON', () {
      final artist = Artist.fromJson(minimalJson());

      expect(artist.id, 'artist-min');
      expect(artist.name, 'Minimal Artist');
      expect(artist.coverArt, isNull);
      expect(artist.albumCount, isNull);
      expect(artist.starred, false);
    });
  });

  test('Artist cache preserves both starred and unstarred metadata', () {
    for (final json in [minimalJson(), fullJson()]) {
      final original = Artist.fromJson(json);
      final cached = original.toJson();
      expect(cached, containsPair('starred', original.starred));
      for (final field in json.entries) {
        if (field.key != 'starred') {
          expect(cached, containsPair(field.key, field.value));
        }
      }
      final restored = Artist.fromJson(cached);
      expect(restored.starred, original.starred);
      expect(restored.toJson(), cached);
    }
  });
}
