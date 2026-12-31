import 'package:flutter/material.dart';

import '../../core/design/echo_design.dart';

/// Shares the player's solid stage surface with desktop navigation chrome.
/// Only the toolbar subtree receives media colours; the sidebar stays themed.
class EchoDesktopToolbarSurface extends StatelessWidget {
  const EchoDesktopToolbarSurface({
    super.key,
    required this.decorationKey,
    required this.builder,
    this.visuals,
  });

  final Key decorationKey;
  final WidgetBuilder builder;
  final EchoMediaVisuals? visuals;

  @override
  Widget build(BuildContext context) {
    final media = visuals;
    Widget buildSurface(BuildContext context) {
      final colors = context.echoColors;
      return DecoratedBox(
        key: decorationKey,
        decoration: BoxDecoration(
          color: colors.surface,
          border: media == null
              ? Border(bottom: BorderSide(color: colors.divider))
              : null,
        ),
        child: builder(context),
      );
    }

    return media == null
        ? buildSurface(context)
        : EchoMediaColorScope(
            visuals: media,
            role: EchoMediaSurfaceRole.stage,
            child: Builder(builder: buildSurface),
          );
  }
}
