import 'package:echoes/core/constants/app_identity.dart';
import 'package:echoes/core/design/echo_design.dart';
import 'package:echoes/core/theme/app_theme.dart';
import 'package:echoes/data/models/music_library.dart';
import 'package:echoes/features/settings/pages/about_page.dart';
import 'package:echoes/features/settings/pages/app_settings_page.dart';
import 'package:echoes/providers/auth_provider.dart';
import 'package:echoes/providers/library_provider.dart';
import 'package:echoes/widgets/echo_app_shell/desktop_navigation_strategy.dart';
import 'package:echoes/widgets/echo_app_shell/echo_app_shell.dart';
import 'package:echoes/widgets/echo_app_shell/echo_desktop_window_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    PackageInfo.setMockInitialValues(
      appName: 'echoes',
      packageName: 'echoes',
      version: '2.1.3',
      buildNumber: '2081',
      buildSignature: '',
      installerStore: 'Local installer',
    );
  });

  testWidgets('about shows selectable version data and copy keeps page open', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const AboutPage()),
    );
    await tester.pumpAndSettle();
    expect(find.text('关于 $echoBrandName'), findsOneWidget);
    expect(find.text('版本与构建'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is SelectableText && widget.data == '2.1.3',
      ),
      findsOneWidget,
    );
    final copy = find.text('复制版本信息');
    await tester.scrollUntilVisible(
      copy,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(copy);
    await tester.pumpAndSettle();
    final copied =
        calls
                .singleWhere((call) => call.method == 'Clipboard.setData')
                .arguments['text']
            as String;
    expect(copied, contains('版本: 2.1.3'));
    expect(copied, contains('构建号: 2081'));
    expect(copied, contains('应用 ID: $echoApplicationId'));
    expect(copied, contains('包名: echoes'));
    expect(copied, contains('安装来源: Local installer'));
    expect(find.byType(AboutPage), findsOneWidget);
    expect(find.text('版本信息已复制'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing package fields have a readable fallback', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: '',
      packageName: '',
      version: '',
      buildNumber: '',
      buildSignature: '',
    );
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const AboutPage()),
    );
    await tester.pumpAndSettle();
    expect(find.text('版本 暂不可用 · 构建 暂不可用'), findsOneWidget);
    expect(find.text('包名'), findsNothing);
    expect(find.text('安装来源'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '320dp page scrolls at 200 percent text in light and dark modes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 800);
      addTearDown(tester.view.reset);
      for (final theme in <ThemeData>[AppTheme.light(), AppTheme.dark()]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: const AboutPage(),
          ),
        );
        await tester.pumpAndSettle();
        final scrollable = find
            .descendant(
              of: find.byKey(const PageStorageKey<String>('echo-about-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        for (final label in <String>['项目主页', '复制版本信息']) {
          await tester.scrollUntilVisible(
            find.text(label),
            250,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          expect(find.text(label).hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'settings opens a normal page and mobile back returns to settings',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _providers(
          MaterialApp(theme: AppTheme.light(), home: const AppSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await _openAbout(tester);
      expect(find.byType(AboutPage), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect(find.byType(AboutPage), findsNothing);
      expect(find.text('设置'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in const <Size>[Size(840, 560), Size(1254, 837)]) {
    testWidgets(
      'desktop about stays below title bar and supports history at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _providers(
            MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) =>
                  EchoDesktopWindowChrome(child: child!),
              home: const _DesktopSettingsHost(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openAbout(tester);
        expect(find.byType(BottomSheet), findsNothing);
        final aboutRoute = ModalRoute.of(
          tester.element(find.byType(AboutPage)),
        );
        expect(aboutRoute, isA<EchoPageRoute<void>>());
        expect(aboutRoute!.opaque, isTrue);
        final header = tester.getRect(
          find.byKey(const ValueKey<String>('echo-desktop-window-chrome')),
        );
        final title = tester.getRect(find.text('关于 $echoBrandName'));
        final content = tester.getRect(
          find.byKey(const ValueKey<String>('echo-shell-content')),
        );
        expect(title.top, greaterThanOrEqualTo(header.bottom));
        expect(title.left, greaterThanOrEqualTo(content.left));
        expect(
          find.byKey(const ValueKey<String>('echo-expanded-navigation')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('test-playback-bar')),
          findsOneWidget,
        );
        final back = find.byKey(const ValueKey<String>('echo-desktop-back'));
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(find.byType(AboutPage), findsNothing);
        expect(find.text('设置'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('echo-desktop-forward')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AboutPage), findsOneWidget);
        final scrollable = find
            .descendant(
              of: find.byKey(const PageStorageKey<String>('echo-about-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('复制版本信息'),
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('复制版本信息').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Future<void> _openAbout(WidgetTester tester) async {
  final scrollable = find
      .descendant(
        of: find.byKey(
          const PageStorageKey<String>('echo-app-settings-scroll'),
        ),
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(find.text('关于'), 300, scrollable: scrollable);
  await tester.pumpAndSettle();
  await tester.tap(find.text('关于'));
  await tester.pumpAndSettle();
}

Widget _providers(Widget child) => ProviderScope(
  overrides: <Override>[
    authStateProvider.overrideWith((ref) => _TestAuth()),
    librariesProvider.overrideWith((ref) => Stream.value(<MusicLibrary>[])),
  ],
  child: child,
);

class _TestAuth extends StateNotifier<AuthState> implements AuthNotifier {
  _TestAuth() : super(AuthState(isInitializing: false));
  @override
  Future<void> get initialized => Future<void>.value();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DesktopSettingsHost extends StatefulWidget {
  const _DesktopSettingsHost();
  @override
  State<_DesktopSettingsHost> createState() => _DesktopSettingsHostState();
}

class _DesktopSettingsHostState extends State<_DesktopSettingsHost> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _owner = Object();
  late final _strategy = DesktopNavigationStrategy(
    onChanged: (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncChrome();
      });
    },
  );
  EchoDesktopWindowChromeController? _controller;

  void _syncChrome() {
    _controller!.showNavigation(
      _owner,
      EchoDesktopChromeNavigation(
        canGoBack: _strategy.canGoBack,
        canGoForward: _strategy.canGoForward,
        onBack: _back,
        onForward: _forward,
        onSearch: _search,
      ),
    );
  }

  void _back() => _strategy.navigatorKey.currentState!.pop();
  void _forward() => _strategy.goForward(context);
  void _search() {}
  @override
  void dispose() {
    _controller?.clearNavigation(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _controller = EchoDesktopWindowChromeScope.maybeOf(context);
    return EchoAppShell(
      scaffoldKey: _scaffoldKey,
      body: _strategy.buildNavigator(
        context,
        rootPage: const AppSettingsPage(),
      ),
      drawer: const SizedBox.shrink(),
      destinations: const [],
      selectedBranchIndex: 0,
      onDestinationSelected: (_) {},
      miniPlayer: const SizedBox(
        key: ValueKey<String>('test-playback-bar'),
        height: 120,
      ),
      showMiniPlayer: true,
      integratedWindowChrome: true,
    );
  }
}
