import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'desktop_preferences_store.dart';
import 'desktop_storage_migration.dart';

/// Persistent desktop data lives together, independently of the install path.
class AppStorage {
  AppStorage._();

  static Future<void>? _initialization;

  static bool get isDesktop => Platform.isLinux || Platform.isWindows;

  /// Linux: ~/.config/echoes (or XDG_CONFIG_HOME/echoes).
  /// Windows: %APPDATA%\echoes, with a user-profile fallback.
  static String desktopConfigPath({
    required bool windows,
    required Map<String, String> environment,
  }) {
    final paths = windows ? p.windows : p.posix;
    String? nonEmpty(String key) {
      final value = environment[key];
      return value == null || value.isEmpty ? null : value;
    }

    final home = nonEmpty(windows ? 'USERPROFILE' : 'HOME');
    final configured = nonEmpty(windows ? 'APPDATA' : 'XDG_CONFIG_HOME');
    if (configured != null && paths.isAbsolute(configured)) {
      return paths.join(configured, 'echoes');
    }
    if (home == null || !paths.isAbsolute(home)) {
      throw StateError('Cannot determine the user configuration directory.');
    }
    return windows
        ? paths.join(home, 'AppData', 'Roaming', 'echoes')
        : paths.join(home, '.config', 'echoes');
  }

  static Future<Directory> getConfigDirectory() async {
    if (!isDesktop) return getApplicationSupportDirectory();
    return Directory(
      desktopConfigPath(
        windows: Platform.isWindows,
        environment: Platform.environment,
      ),
    );
  }

  static Future<Directory> getDatabaseDirectory() async {
    if (!isDesktop) return getApplicationDocumentsDirectory();
    final directory = await getConfigDirectory();
    await directory.create(recursive: true);
    return directory;
  }

  /// Must run before the first SharedPreferences, database or log access.
  static Future<void> initialize() {
    if (!isDesktop) return Future<void>.value();
    return _initialization ??= _initializeDesktop();
  }

  static Future<void> _initializeDesktop() async {
    final directory = await getConfigDirectory();
    await DesktopStorageMigration(
      destination: directory,
      legacyDocuments: await getApplicationDocumentsDirectory(),
      legacySupport: await getApplicationSupportDirectory(),
    ).migrate();
    SharedPreferencesStorePlatform.instance = DesktopPreferencesStore(
      File(p.join(directory.path, 'shared_preferences.json')),
    );
  }
}
