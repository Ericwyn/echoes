import 'package:echoes/core/services/cover_alias_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shares a successful cover across one library album', () {
    final store = CoverAliasStore();

    store.remember('lib-a', 'album-1', 'cover-a');
    store.remember('lib-a', 'album-1', 'cover-b');

    expect(store.lookup('lib-a', 'album-1'), 'cover-b');
    expect(
      store.lookup('lib-a', 'album-1', excludedReferences: {'cover-b'}),
      'cover-a',
    );
    expect(store.lookup('lib-b', 'album-1'), isNull);
  });

  test('does not establish aliases without a library or album identity', () {
    final store = CoverAliasStore();

    store.remember('', 'album-1', 'cover-a');
    store.remember('lib-a', '', 'cover-a');

    expect(store.albumCount, 0);
  });
}
