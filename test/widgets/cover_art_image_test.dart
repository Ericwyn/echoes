import 'package:cached_network_image/cached_network_image.dart';
import 'package:echoes/core/design/echo_design.dart';
import 'package:echoes/core/utils/cover_ref_security.dart';
import 'package:echoes/data/models/music_library.dart';
import 'package:echoes/providers/cover_cache_provider.dart';
import 'package:echoes/providers/library_provider.dart';
import 'package:echoes/widgets/cover_art_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget buildSubject(String? coverArtId) {
    return ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Center(child: CoverArtImage(coverArtId: coverArtId, size: 48)),
        ),
      ),
    );
  }

  testWidgets('blocks raw file paths and raw external urls', (tester) async {
    await tester.pumpWidget(buildSubject('file:///sdcard/secret.jpg'));
    await tester.pump();

    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(find.byIcon(AppIcons.music), findsOneWidget);
    expect(find.bySemanticsLabel('暂无封面'), findsOneWidget);

    await tester.pumpWidget(buildSubject('https://evil.example/cover.jpg'));
    await tester.pump();

    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(find.byIcon(AppIcons.music), findsOneWidget);
  });

  testWidgets('allows trusted direct cover url refs', (tester) async {
    await tester.pumpWidget(
      buildSubject(
        toTrustedCoverUrlRef('https://img.example.com/cover.jpg?size=800'),
      ),
    );
    await tester.pump();

    expect(find.byType(CachedNetworkImage), findsOneWidget);
    expect(find.byType(EchoSkeleton), findsOneWidget);
    expect(find.bySemanticsLabel('专辑封面'), findsOneWidget);
  });

  testWidgets(
    'thumbnail reuses resize key and ignores unrelated album updates',
    (tester) async {
      final now = DateTime(2026);
      final library = MusicLibrary(
        id: 'music',
        name: 'Music',
        createdAt: now,
        updatedAt: now,
      );
      final raw = toTrustedCoverUrlRef('https://img.example.com/art.jpg');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [activeLibraryProvider.overrideWithValue(library)],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(devicePixelRatio: 2),
              child: Center(
                child: CoverArtImage(coverArtId: raw, albumId: 'a', size: 48),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final finder = find.byType(CachedNetworkImage);
      final image = tester.widget<CachedNetworkImage>(finder);
      expect(image.memCacheWidth, 96);
      expect(image.memCacheHeight, 96);
      final context = tester.element(finder);
      final provider = CachedNetworkImageProvider(
        image.imageUrl,
        cacheKey: image.cacheKey,
      );
      final rendered = image.imageBuilder!(context, provider) as Semantics;
      final child = (rendered.child! as ExcludeSemantics).child! as Image;
      final key = await child.image.obtainKey(ImageConfiguration.empty);
      final expected = await ResizeImage.resizeIfNeeded(
        96,
        96,
        provider,
      ).obtainKey(ImageConfiguration.empty);
      expect(key, expected);
      final store = ProviderScope.containerOf(
        context,
        listen: false,
      ).read(coverAliasStoreProvider);
      final other = toTrustedCoverUrlRef('https://img.example.com/other.jpg');
      store.remember('music', 'b', other);
      await tester.pump();
      expect(tester.widget(finder), same(image));
      store.remember('music', 'a', other);
      await tester.pump(); // Rebuild alias and rank the request after layout.
      await tester.pump();
      expect(
        tester.widget<CachedNetworkImage>(finder).imageUrl,
        endsWith('/other.jpg'),
      );
    },
  );

  testWidgets('uses a caller-provided accessible cover label', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CoverArtImage(
              coverArtId: null,
              size: 48,
              semanticLabel: '测试歌曲封面',
            ),
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('测试歌曲封面'), findsOneWidget);
  });

  testWidgets('size-null loading skeleton stays finite in loose constraints', (
    tester,
  ) async {
    Widget subject({
      required Widget Function(Widget) layout,
      required String id,
    }) {
      return ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: layout(
              CoverArtImage(
                coverArtId: toTrustedCoverUrlRef(
                  'https://img.example.com/$id.jpg',
                ),
                semanticLabel: '$id 封面',
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(
      subject(
        id: 'bounded',
        layout: (child) =>
            Center(child: SizedBox(width: 120, height: 80, child: child)),
      ),
    );
    await tester.pump();

    expect(tester.getSize(find.byType(EchoSkeleton)), const Size(120, 80));
    expect(find.bySemanticsLabel('bounded 封面'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      subject(
        id: 'unbounded',
        layout: (child) => UnconstrainedBox(child: child),
      ),
    );
    await tester.pump();

    expect(tester.getSize(find.byType(EchoSkeleton)), const Size(48, 48));
    expect(find.bySemanticsLabel('unbounded 封面'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
