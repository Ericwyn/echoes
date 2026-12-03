import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/cover_alias_store.dart';

final coverAliasStoreProvider = Provider<CoverAliasStore>((ref) {
  final store = CoverAliasStore();
  ref.onDispose(store.dispose);
  return store;
});
