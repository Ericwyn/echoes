import 'dart:convert';
import 'dart:io';

import 'package:echoes/core/storage/desktop_preferences_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

void main() {
  late Directory temporary;
  late File file;
  late DesktopPreferencesStore store;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp(
      'echoes-preferences-test-',
    );
    file = File(p.join(temporary.path, 'echoes', 'shared_preferences.json'));
    store = DesktopPreferencesStore(file);
  });

  tearDown(() async {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
    await temporary.delete(recursive: true);
  });

  test(
    'existing SharedPreferences APIs round-trip every supported type',
    () async {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = store;
      var preferences = await SharedPreferences.getInstance();
      await preferences.setBool('bool', true);
      await preferences.setInt('int', 17);
      await preferences.setDouble('double', 0.7);
      await preferences.setString('string', '播放配置');
      await preferences.setStringList('list', ['a', 'b']);

      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = DesktopPreferencesStore(file);
      preferences = await SharedPreferences.getInstance();
      expect(preferences.getBool('bool'), isTrue);
      expect(preferences.getInt('int'), 17);
      expect(preferences.getDouble('double'), 0.7);
      expect(preferences.getString('string'), '播放配置');
      expect(preferences.getStringList('list'), ['a', 'b']);
      expect((jsonDecode(await file.readAsString()) as Map)['flutter.int'], 17);
      await preferences.remove('bool');
      await preferences.reload();
      expect(preferences.containsKey('bool'), isFalse);
    },
  );

  test(
    'concurrent writes are serialized and reload reads fresh disk data',
    () async {
      await Future.wait([
        for (var i = 0; i < 30; i++)
          (i.isEven ? store : DesktopPreferencesStore(file)).setValue(
            'Int',
            'flutter.key$i',
            i,
          ),
      ]);
      expect((await store.getAll()).length, 30);
      final second = DesktopPreferencesStore(file);
      await second.setValue('String', 'flutter.external', 'updated');
      expect((await store.getAll())['flutter.external'], 'updated');
      expect(await File('${file.path}.tmp').exists(), isFalse);
    },
  );

  test(
    'clear respects prefix and allowList without removing unrelated keys',
    () async {
      await store.setValue('Int', 'flutter.a', 1);
      await store.setValue('Int', 'flutter.b', 2);
      await store.setValue('Int', 'other.a', 3);
      await store.clearWithParameters(
        ClearParameters(
          filter: PreferencesFilter(
            prefix: 'flutter.',
            allowList: {'flutter.a'},
          ),
        ),
      );
      expect(await store.getAll(), {'flutter.b': 2});
      await store.clear();
      expect(await store.getAllWithPrefix(''), {'other.a': 3});
    },
  );

  test(
    'corrupt settings are not overwritten and failures do not poison queue',
    () async {
      await file.parent.create(recursive: true);
      await file.writeAsString('broken JSON');
      await expectLater(
        store.setValue('Int', 'flutter.a', 1),
        throwsFormatException,
      );
      expect(await file.readAsString(), 'broken JSON');
      await file.writeAsString('{}');
      await store.setValue('Int', 'flutter.a', 1);
      expect(await store.getAll(), {'flutter.a': 1});
    },
  );
}
