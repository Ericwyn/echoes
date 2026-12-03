import 'package:echoes/core/services/cover_cache_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('collapses cover requests into two disk-cache tiers', () {
    expect(CoverCachePolicy.bucketFor(null), 320);
    expect(CoverCachePolicy.bucketFor(160), 320);
    expect(CoverCachePolicy.bucketFor(320), 320);
    expect(CoverCachePolicy.bucketFor(321), 768);
    expect(CoverCachePolicy.bucketFor(720), 768);
  });

  test('Subsonic token salt changes reuse one stable server cache key', () {
    final first = CoverCachePolicy.urlKey(
      libraryId: 'lib-a',
      url: 'https://music.test/rest/getCoverArt?id=al-1&t=one&s=salt1&size=320',
      requestSize: 192,
    );
    final second = CoverCachePolicy.urlKey(
      libraryId: 'lib-a',
      url: 'https://music.test/rest/getCoverArt?id=al-1&t=two&s=salt2&size=320',
      requestSize: 300,
    );
    final direct = CoverCachePolicy.serverKey(
      libraryId: 'lib-a',
      coverArtId: 'al-1',
      requestSize: 320,
    );

    expect(first, second);
    expect(first, direct);
  });

  test(
    'external URL keys ignore credentials and fragments but keep resource identity',
    () {
      final first = CoverCachePolicy.urlKey(
        libraryId: 'lib-a',
        url: 'https://img.test/cover.jpg?token=secret&size=320#one',
        requestSize: 192,
      );
      final second = CoverCachePolicy.urlKey(
        libraryId: 'lib-a',
        url: 'https://img.test/cover.jpg?token=other&size=320#two',
        requestSize: 320,
      );
      final different = CoverCachePolicy.urlKey(
        libraryId: 'lib-a',
        url: 'https://img.test/other.jpg?size=320',
        requestSize: 320,
      );

      expect(first, second);
      expect(first, isNot(different));
      expect(first, isNot(contains('secret')));
    },
  );
}
