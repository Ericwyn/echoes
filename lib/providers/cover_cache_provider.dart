import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/cover_alias_store.dart';

final coverAliasStoreProvider = ChangeNotifierProvider<CoverAliasStore>(
  (ref) => CoverAliasStore(),
);
