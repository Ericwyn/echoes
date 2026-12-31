import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/cover_alias_store.dart';
import '../core/services/cover_request_scheduler.dart';
import 'library_provider.dart';

final coverAliasStoreProvider = ChangeNotifierProvider<CoverAliasStore>(
  (ref) => CoverAliasStore(),
);

final coverSchedulerProvider = Provider<CoverRequestScheduler>((ref) {
  final scheduler = CoverRequestScheduler();
  ref.listen(activeLibraryProvider.select((library) => library?.id), (
    old,
    next,
  ) {
    if (old != null && old != next) scheduler.retainLibrary(next);
  });
  ref.onDispose(scheduler.dispose);
  return scheduler;
});
