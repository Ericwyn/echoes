import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/player_provider.dart';

// Losing focus doesn't hide a desktop window. Only suspend visual updates when
// the app is actually hidden; playback, media controls and persistence continue.
final _visibleProvider = NotifierProvider.autoDispose<_Visibility, bool>(
  _Visibility.new,
);

class _Visibility extends AutoDisposeNotifier<bool> {
  static bool _visible(AppLifecycleState? lifecycle) =>
      lifecycle != AppLifecycleState.hidden &&
      lifecycle != AppLifecycleState.paused;

  @override
  bool build() {
    final listener = AppLifecycleListener(
      onStateChange: (lifecycle) => state = _visible(lifecycle),
    );
    ref.onDispose(listener.dispose);
    return _visible(WidgetsBinding.instance.lifecycleState);
  }
}

/// Hidden routes and inactive panels retain their state, not a live progress
/// subscription. When shown again, Riverpod reads the latest value immediately.
T watchPlaybackProgress<T>(
  BuildContext context,
  WidgetRef ref,
  T Function(PlayerState) select,
) {
  if (!TickerMode.valuesOf(context).enabled || !ref.watch(_visibleProvider)) {
    return select(ref.read(playerProvider));
  }
  return ref.watch(playerProvider.select(select));
}
