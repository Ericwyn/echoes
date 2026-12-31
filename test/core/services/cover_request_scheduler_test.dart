import 'dart:async';

import 'package:echoes/core/services/cover_request_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'playback and center precede edges; duplicate images share a slot',
    (tester) async {
      final scheduler = CoverRequestScheduler(limit: 2);
      addTearDown(scheduler.dispose);
      final active = <String, Completer<void>>{};
      final shown = <String>[];
      void request(String id, double rank) {
        scheduler.enqueue(
          key: id,
          libraryId: 'lib',
          priority: () => rank,
          show: () => shown.add(id),
          load: () {
            final task = Completer<void>();
            active[id] = task;
            return task.future;
          },
        );
      }

      request('edge', 0.45);
      request('center', 0.01);
      request('playing', -1);
      request('center', 0.02);
      await tester.pump();
      expect(shown, ['playing', 'center', 'center']);
      expect(active.keys, ['playing', 'center']);
      active.remove('center')!.complete();
      await tester.idle();
      await tester.pump();
      expect(shown.last, 'edge');
      for (final task in active.values) {
        task.complete();
      }
      await tester.pump();
    },
  );
  testWidgets(
    'flings defer work; disposal and library switches cancel queued loads',
    (tester) async {
      final scheduler = CoverRequestScheduler(limit: 1);
      addTearDown(scheduler.dispose);
      final shown = <String>[];
      bool scrolling = true;
      void Function() request(String id, String library) => scheduler.enqueue(
        key: id,
        libraryId: library,
        priority: () => scrolling ? null : 0,
        show: () => shown.add(id),
        load: () async {},
      );
      request('old', 'a');
      final cancel = request('gone', 'b');
      request('new', 'b');
      await tester.pump();
      expect(shown, isEmpty);
      cancel();
      scheduler.retainLibrary('b');
      scrolling = false;
      tester.binding.scheduleFrame(); // Last scroll frame after a fling.
      await tester.pump();
      expect(shown, ['new']);
    },
  );
}
