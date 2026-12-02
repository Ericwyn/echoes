import 'package:flutter/material.dart';

import '../../core/design/echo_design.dart';
import '../../features/player/widgets/player_backdrop.dart';

/// Extends the player's top-edge material into desktop navigation chrome.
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
      final backdrop = media == null
          ? null
          : EchoPlayerBackdrop(
              visuals: media,
              mode: EchoPlayerBackdropMode.stage,
            );
      // Use the contrast-adjusted first stop, not the raw palette colour, so
      // there is no seam between this solid header and the stage gradient.
      final background = backdrop == null
          ? colors.surface
          : (backdrop.decoration.gradient! as LinearGradient).colors.first;
      return DecoratedBox(
        key: decorationKey,
        decoration: BoxDecoration(
          color: background,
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
