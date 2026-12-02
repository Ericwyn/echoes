import 'package:echoes/core/theme/app_theme.dart';
import 'package:echoes/core/constants/app_identity.dart';
import 'package:echoes/core/design/echo_design.dart';
import 'package:echoes/widgets/echo_app_shell/echo_desktop_window_chrome.dart';
import 'package:echoes/widgets/echo_app_shell/echo_app_shell.dart';
import 'package:echoes/widgets/main_scaffold.dart' show echoMainDestinations;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'custom title bar wraps every route and provides window actions',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: EchoDesktopWindowChrome(
            child: const Scaffold(body: Center(child: Text('Login route'))),
          ),
        ),
      );
      await tester.pump();

      final titleBar = find.byKey(
        const ValueKey<String>('echo-desktop-window-chrome'),
      );
      expect(titleBar, findsOneWidget);
      expect(find.text('Login route'), findsOneWidget);
      expect(find.bySemanticsLabel('最小化窗口'), findsOneWidget);
      expect(find.bySemanticsLabel('最大化窗口'), findsOneWidget);
      expect(find.bySemanticsLabel('关闭窗口'), findsOneWidget);
      expect(find.text(echoBrandName), findsOneWidget);
      expect(find.text('Echo'), findsNothing);
      expect(tester.getSize(titleBar).height, 53);
    },
  );

  testWidgets('window controls build in MaterialApp.builder above Navigator', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: Center(child: Text('Route content'))),
        builder: (context, child) =>
            EchoDesktopWindowChrome(child: child ?? const SizedBox.shrink()),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Route content'), findsOneWidget);
    expect(find.bySemanticsLabel('关闭窗口'), findsOneWidget);
  });

  testWidgets('title bar buttons receive clicks with native GTK frame', (
    tester,
  ) async {
    const channel = MethodChannel('window_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'isMaximized') return false;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: Center(child: Text('Route content'))),
        builder: (context, child) =>
            EchoDesktopWindowChrome(child: child ?? const SizedBox.shrink()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('echo-window-minimize')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('echo-window-maximize')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('echo-window-close')));
    await tester.pumpAndSettle();

    expect(calls, containsAll(<String>['minimize', 'maximize', 'close']));
    expect(tester.takeException(), isNull);
  });

  for (final size in const <Size>[
    Size(840, 560),
    Size(1254, 837),
    Size(1440, 900),
  ]) {
    testWidgets('integrated shell aligns full-height sidebar at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      late EchoDesktopWindowChromeController controller;
      final owner = Object();
      var showPlayer = true;
      late StateSetter rebuildShell;
      final scaffoldKey = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => EchoDesktopWindowChrome(child: child!),
          home: Builder(
            builder: (context) {
              controller = EchoDesktopWindowChromeScope.maybeOf(context)!;
              return StatefulBuilder(
                builder: (context, setState) {
                  rebuildShell = setState;
                  return EchoAppShell(
                    scaffoldKey: scaffoldKey,
                    body: const SizedBox.expand(),
                    drawer: const SizedBox.shrink(),
                    destinations: echoMainDestinations(showExploreTab: true),
                    selectedBranchIndex: 0,
                    onDestinationSelected: (_) {},
                    miniPlayer: const SizedBox(
                      height: echoDesktopPlaybackBarHeight,
                    ),
                    showMiniPlayer: showPlayer,
                    integratedWindowChrome: true,
                  );
                },
              );
            },
          ),
        ),
      );
      controller.showNavigation(
        owner,
        EchoDesktopChromeNavigation(
          canGoBack: false,
          canGoForward: false,
          onBack: () {},
          onForward: () {},
          onSearch: () {},
        ),
      );
      await tester.pumpAndSettle();
      final sidebar = tester.getRect(
        find.byKey(const ValueKey<String>('echo-expanded-navigation')),
      );
      final header = tester.getRect(
        find.byKey(const ValueKey<String>('echo-desktop-window-chrome')),
      );
      final brand = tester.getRect(
        find.byKey(const ValueKey<String>('echo-desktop-sidebar-brand')),
      );
      final content = tester.getRect(
        find.byKey(const ValueKey<String>('echo-shell-content')),
      );
      final player = tester.getRect(
        find.byKey(const ValueKey<String>('echo-mini-player-chrome')),
      );
      expect(
        sidebar,
        Rect.fromLTWH(0, 0, echoDesktopSidebarWidth, size.height),
      );
      expect(header.top, 0);
      expect(header.left, sidebar.right);
      expect(header.right, size.width);
      expect(brand.top, header.top);
      expect(brand.bottom, header.bottom);
      expect(content.top, header.bottom);
      expect(content.left, header.left);
      expect(player.left, header.left);
      expect(player.right, header.right);
      expect(player.bottom, size.height);
      expect(content.bottom, player.top);
      expect(find.text(echoBrandName), findsOneWidget);
      rebuildShell(() => showPlayer = false);
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(find.byKey(const ValueKey<String>('echo-shell-content')))
            .bottom,
        size.height,
      );
      expect(tester.takeException(), isNull);

      // Login/setup and narrow windows retain their full-width window bar.
      controller.clearNavigation(owner);
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(
              find.byKey(const ValueKey<String>('echo-desktop-window-chrome')),
            )
            .left,
        0,
      );
    });
  }

  testWidgets('one title bar contains brand, navigation, search and controls', (
    tester,
  ) async {
    late EchoDesktopWindowChromeController controller;
    var backCount = 0;
    var searchCount = 0;
    final owner = Object();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: EchoDesktopWindowChrome(
          child: Builder(
            builder: (context) {
              controller = EchoDesktopWindowChromeScope.maybeOf(context)!;
              return const Scaffold(body: Text('Desktop route'));
            },
          ),
        ),
      ),
    );
    controller.showNavigation(
      owner,
      EchoDesktopChromeNavigation(
        canGoBack: true,
        canGoForward: false,
        onBack: () => backCount++,
        onForward: () {},
        onSearch: () => searchCount++,
      ),
    );
    await tester.pump();

    expect(find.text(echoBrandName), findsOneWidget);
    expect(find.text('Echo'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('echo-desktop-back')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('echo-desktop-forward')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('echo-desktop-search')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('echo-window-close')),
      findsOneWidget,
    );
    final backButton = find.byKey(const ValueKey<String>('echo-desktop-back'));
    final forwardButton = find.byKey(
      const ValueKey<String>('echo-desktop-forward'),
    );
    final searchButton = find.byKey(
      const ValueKey<String>('echo-desktop-search'),
    );
    expect(
      tester.widget<EchoIconButton>(backButton).backgroundColor,
      Colors.transparent,
    );
    expect(
      tester.widget<EchoIconButton>(forwardButton).backgroundColor,
      Colors.transparent,
    );
    expect(
      tester.getTopLeft(searchButton).dx,
      greaterThan(tester.getTopRight(forwardButton).dx),
    );
    expect(
      tester.getTopRight(searchButton).dx,
      lessThan(
        tester
            .getTopLeft(
              find.byKey(const ValueKey<String>('echo-window-minimize')),
            )
            .dx,
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('echo-desktop-back')));
    await tester.tap(find.byKey(const ValueKey<String>('echo-desktop-search')));
    expect(backCount, 1);
    expect(searchCount, 1);

    controller.clearNavigation(owner);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('echo-desktop-back')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('echo-desktop-search')),
      findsNothing,
    );
  });
}
