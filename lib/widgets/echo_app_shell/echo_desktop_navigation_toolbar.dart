import 'package:flutter/material.dart';

import '../../core/design/echo_design.dart';
import 'echo_desktop_toolbar_surface.dart';

/// Browser-style back/forward controls for the expanded desktop shell.
class EchoDesktopNavigationToolbar extends StatelessWidget {
  const EchoDesktopNavigationToolbar({
    super.key,
    required this.canGoBack,
    required this.canGoForward,
    required this.onBack,
    required this.onForward,
    required this.onSearch,
    this.playerVisuals,
  });

  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onSearch;
  final EchoMediaVisuals? playerVisuals;

  @override
  Widget build(BuildContext context) {
    final spacing = context.echoSpacing;
    return EchoDesktopToolbarSurface(
      decorationKey: const ValueKey<String>('echo-desktop-navigation-toolbar'),
      visuals: playerVisuals,
      builder: (context) => SizedBox(
        height: echoDesktopNavigationHeaderHeight,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: spacing.xs),
          child: Row(
            children: <Widget>[
              EchoIconButton(
                key: const ValueKey<String>('echo-desktop-back'),
                icon: AppIcons.back,
                label: '返回',
                backgroundColor: playerVisuals == null
                    ? null
                    : Colors.transparent,
                onPressed: canGoBack ? onBack : null,
              ),
              EchoIconButton(
                key: const ValueKey<String>('echo-desktop-forward'),
                icon: AppIcons.forward,
                label: '前进',
                backgroundColor: playerVisuals == null
                    ? null
                    : Colors.transparent,
                onPressed: canGoForward ? onForward : null,
              ),
              const Spacer(),
              EchoIconButton(
                key: const ValueKey<String>('echo-desktop-search'),
                icon: AppIcons.search,
                label: '搜索音乐库',
                onPressed: onSearch,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
