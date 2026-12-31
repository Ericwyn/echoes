import 'package:flutter_test/flutter_test.dart';
import 'package:echoes/data/models/album.dart';

void main() {
  Map<String, dynamic> fullJson() => {
    'id': 'album-1',
    'name': 'Test Album',
    'artist': 'Test Artist',
    'artistId': 'artist-1',
    'coverArt': 'cover-1',
    'songCount': 12,
    'duration': 3600,
    'playCount': 100,
    'created': '2024-06-15T12:00:00.000Z',
    'year': 2024,
    'genre': 'Jazz',
    'starred': '2024-07-01T00:00:00.000Z',
  };

  Map<String, dynamic> minimalJson() => {
    'id': 'album-min',
    'name': 'Minimal Album',
  };

  group('Album.fromJson', () {
    test('parses full JSON with all fields', () {
      final album = Album.fromJson(fullJson());

      expect(album.id, 'album-1');
      expect(album.name, 'Test Album');
      expect(album.artist, 'Test Artist');
      expect(album.artistId, 'artist-1');
      expect(album.coverArt, 'cover-1');
      expect(album.songCount, 12);
      expect(album.duration, 3600);
      expect(album.playCount, 100);
      expect(album.created, isA<DateTime>());
      expect(album.year, 2024);
      expect(album.genre, 'Jazz');
      expect(album.starred, true);
    });

    test('parses minimal JSON — optional fields default', () {
      final album = Album.fromJson(minimalJson());

      expect(album.id, 'album-min');
      expect(album.name, 'Minimal Album');
      expect(album.artist, isNull);
      expect(album.songCount, 0); // defaults from ?? 0
      expect(album.duration, 0); // defaults from ?? 0
      expect(album.starred, false);
    });
  });

  test('Album cache preserves both starred and unstarred metadata', () {
    for (final json in [minimalJson(), fullJson()]) {
      final original = Album.fromJson(json);
      final cached = original.toJson();
      expect(cached, containsPair('starred', original.starred));
      for (final field in json.entries) {
        if (field.key != 'starred') {
          expect(cached, containsPair(field.key, field.value));
        }
      }
      final restored = Album.fromJson(cached);
      expect(restored.starred, original.starred);
      expect(restored.toJson(), cached);
    }
  });

  test('Album duration keeps total minutes for long albums', () {
    expect(Album.fromJson(minimalJson()).durationString, '00:00');
    expect(
      Album.fromJson({...fullJson(), 'duration': 3661}).durationString,
      '61:01',
    );
  });
}
