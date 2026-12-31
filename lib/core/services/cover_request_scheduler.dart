import 'dart:async';

import 'package:flutter/scheduler.dart';

/// One pool per application, not one per list. Wait for layout so simultaneous
/// requests can be ordered by their current viewport position, not build order.
class CoverRequestScheduler {
  CoverRequestScheduler({this.limit = 4}) : assert(limit > 0);
  final int limit;
  final _waiting = <Object, _CoverRequest>{};
  final _active = <Object>{};
  bool _scheduled = false;
  bool _disposed = false;

  VoidCallback enqueue({
    required Object key,
    required String libraryId,
    required double? Function() priority,
    required VoidCallback show,
    required Future<void> Function() load,
  }) {
    final token = Object();
    _waiting[token] = _CoverRequest(key, libraryId, priority, show, load);
    _schedule();
    return () => _waiting.remove(token);
  }

  void retainLibrary(String? id) {
    _waiting.removeWhere(
      (_, job) => job.libraryId.isNotEmpty && job.libraryId != id,
    );
  }

  void dispose() {
    _disposed = true;
    _waiting.clear();
  }

  void _schedule({bool requestFrame = true}) {
    if (_disposed || _waiting.isEmpty) return;
    final binding = SchedulerBinding.instance;
    if (!_scheduled) {
      _scheduled = true;
      binding.addPostFrameCallback((_) => _drain());
    }
    if (requestFrame) binding.ensureVisualUpdate();
  }

  void _drain() {
    _scheduled = false;
    if (_disposed) return;
    final ready = <({Object token, double rank, int order})>[];
    for (final entry in _waiting.entries) {
      final rank = entry.value.priority();
      if (rank != null) {
        ready.add((token: entry.key, rank: rank, order: ready.length));
      }
    }
    ready.sort(
      (a, b) => a.rank == b.rank
          ? a.order.compareTo(b.order)
          : a.rank.compareTo(b.rank),
    );
    for (final item in ready) {
      final job = _waiting[item.token];
      if (job == null) continue;
      final shared = _active.contains(job.key);
      if (!shared && _active.length >= limit) continue;
      _waiting.remove(item.token);
      job.show();
      // The image cache coalesces listeners using the same resized key.
      if (shared) continue;
      _active.add(job.key);
      unawaited(_run(job.key, job.load));
    }
    // During a fling the scrollable supplies the next frame. Do not spin an
    // idle frame loop for hidden panels or when all slots are occupied.
    if (_active.length < limit) _schedule(requestFrame: false);
  }

  Future<void> _run(Object key, Future<void> Function() load) async {
    try {
      await load();
    } finally {
      _active.remove(key);
      _schedule();
    }
  }
}

class _CoverRequest {
  const _CoverRequest(
    this.key,
    this.libraryId,
    this.priority,
    this.show,
    this.load,
  );
  final Object key;
  final String libraryId;
  final double? Function() priority;
  final VoidCallback show;
  final Future<void> Function() load;
}
