import 'package:echoes/core/theme/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('product symbols use Remix and platform actions use Cupertino', () {
    const productSymbols = [
      AppIcons.home,
      AppIcons.musicFlow,
      AppIcons.discover,
      AppIcons.personal,
      AppIcons.catalog,
      AppIcons.library,
      AppIcons.music,
      AppIcons.play,
      AppIcons.lyrics,
      AppIcons.settings,
    ];
    const platformActions = [AppIcons.back, AppIcons.forward, AppIcons.close];

    for (final icon in productSymbols) {
      expect(icon.fontPackage, 'remixicon');
    }
    for (final icon in platformActions) {
      expect(icon.fontPackage, 'cupertino_icons');
    }
  });

  test('state and destination pairs remain visually distinguishable', () {
    expect(AppIcons.home, isNot(AppIcons.homeFilled));
    expect(AppIcons.musicFlow, isNot(AppIcons.musicFlowFilled));
    expect(AppIcons.discover, isNot(AppIcons.discoverFilled));
    expect(AppIcons.personal, isNot(AppIcons.personalFilled));
    expect(AppIcons.catalog, isNot(AppIcons.catalogFilled));
    expect(AppIcons.library, isNot(AppIcons.libraryFilled));
    expect(AppIcons.profile, isNot(AppIcons.profileFilled));
    expect(AppIcons.lyrics, isNot(AppIcons.lyricsFilled));
    expect(AppIcons.queue, isNot(AppIcons.playlist));
    expect(AppIcons.warning, isNot(AppIcons.error));
    expect(AppIcons.download, isNot(AppIcons.offline));
  });
}
