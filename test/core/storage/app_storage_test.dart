import 'package:echoes/core/storage/app_storage_native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Linux uses the user config directory, not Documents', () {
    expect(
      AppStorage.desktopConfigPath(
        windows: false,
        environment: {'HOME': '/home/alice'},
      ),
      '/home/alice/.config/echoes',
    );
  });

  test('Linux respects an absolute XDG_CONFIG_HOME', () {
    expect(
      AppStorage.desktopConfigPath(
        windows: false,
        environment: {'HOME': '/home/alice', 'XDG_CONFIG_HOME': '/config'},
      ),
      '/config/echoes',
    );
    expect(
      AppStorage.desktopConfigPath(
        windows: false,
        environment: {'HOME': '/home/alice', 'XDG_CONFIG_HOME': 'relative'},
      ),
      '/home/alice/.config/echoes',
    );
  });

  test('Windows uses roaming AppData and Windows path separators', () {
    expect(
      AppStorage.desktopConfigPath(
        windows: true,
        environment: {'APPDATA': r'C:\Users\Alice\AppData\Roaming'},
      ),
      r'C:\Users\Alice\AppData\Roaming\echoes',
    );
    expect(
      AppStorage.desktopConfigPath(
        windows: true,
        environment: {'USERPROFILE': r'C:\Users\Alice'},
      ),
      r'C:\Users\Alice\AppData\Roaming\echoes',
    );
  });

  test(
    'missing user directories fail instead of writing beside the executable',
    () {
      expect(
        () => AppStorage.desktopConfigPath(windows: false, environment: {}),
        throwsStateError,
      );
    },
  );
}
