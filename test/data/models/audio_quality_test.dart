import 'package:echoes/data/models/audio_quality.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stream limits increase with quality and original stays uncapped', () {
    // Rank is relative; changing the numeric values should not break the test.
    final levels = AudioQualityLevel.values.toList()
      ..sort((a, b) => a.rank.compareTo(b.rank));
    expect(levels.map((level) => level.rank).toSet(), hasLength(levels.length));
    expect(levels, [
      AudioQualityLevel.dataSaver,
      AudioQualityLevel.standard,
      AudioQualityLevel.high,
      AudioQualityLevel.original,
    ]);
    expect(levels.map((level) => level.maxBitRate), [128, 192, 320, null]);
  });

  test('unknown saved quality falls back to the original stream', () {
    expect(
      AudioQualityLevelExt.fromString('unknown'),
      AudioQualityLevel.original,
    );
  });

  test('fresh and legacy settings use the same network defaults', () {
    for (final settings in [
      const AudioQualitySettings(),
      AudioQualitySettings.fromJson({}),
    ]) {
      expect(settings.wifiQuality, AudioQualityLevel.original);
      expect(settings.mobileQuality, AudioQualityLevel.standard);
      expect(settings.autoSwitch, isTrue);
    }
  });

  test(
    'changing mobile quality preserves Wi-Fi and auto-switch across storage',
    () {
      const initial = AudioQualitySettings(
        wifiQuality: AudioQualityLevel.high,
        autoSwitch: false,
      );
      final updated = initial.copyWith(
        mobileQuality: AudioQualityLevel.dataSaver,
      );
      final restored = AudioQualitySettings.fromJsonString(
        updated.toJsonString(),
      );
      expect(restored.wifiQuality, AudioQualityLevel.high);
      expect(restored.mobileQuality, AudioQualityLevel.dataSaver);
      expect(restored.autoSwitch, isFalse);
    },
  );
}
