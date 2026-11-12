import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// Uses the existing SharedPreferences JSON format in the unified desktop root.
/// Reload on each operation so reload() observes changes from other instances.
class DesktopPreferencesStore extends SharedPreferencesStorePlatform {
  DesktopPreferencesStore(this.file);

  final File file;
  static final Map<String, Future<void>> _pendingByPath = {};

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final path = file.absolute.path;
    final pending = _pendingByPath[path] ?? Future<void>.value();
    final result = pending.then((_) => operation());
    // One failed operation must not poison all later reads and writes.
    final next = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pendingByPath[path] = next;
    next.then((_) {
      if (identical(_pendingByPath[path], next)) _pendingByPath.remove(path);
    });
    return result;
  }

  Future<Map<String, Object>> _read() async {
    if (!await file.exists()) return <String, Object>{};
    final decoded =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    return decoded.map((key, value) => MapEntry(key, value as Object));
  }

  Future<bool> _update(void Function(Map<String, Object>) mutate) {
    return _serialized(() async {
      await file.parent.create(recursive: true);
      final lock = await File('${file.path}.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        final values = await _read();
        mutate(values);
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(jsonEncode(values), flush: true);
        await temporary.rename(file.path);
        return true;
      } finally {
        await lock.close();
      }
    });
  }

  bool _matches(String key, PreferencesFilter filter) =>
      key.startsWith(filter.prefix) &&
      (filter.allowList == null || filter.allowList!.contains(key));

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _update((values) => values[key] = value);

  @override
  Future<bool> remove(String key) => _update((values) => values.remove(key));

  @override
  Future<bool> clear() => clearWithPrefix('flutter.');

  @override
  Future<bool> clearWithPrefix(String prefix) => clearWithParameters(
    ClearParameters(filter: PreferencesFilter(prefix: prefix)),
  );

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) => _update(
    (values) =>
        values.removeWhere((key, _) => _matches(key, parameters.filter)),
  );

  @override
  Future<Map<String, Object>> getAll() => getAllWithPrefix('flutter.');

  @override
  Future<Map<String, Object>> getAllWithPrefix(String prefix) =>
      getAllWithParameters(
        GetAllParameters(filter: PreferencesFilter(prefix: prefix)),
      );

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) => _serialized(() async {
    final values = await _read();
    values.removeWhere((key, _) => !_matches(key, parameters.filter));
    return values;
  });
}
