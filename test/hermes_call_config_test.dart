import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/hermes_call_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('default config points at the Hermes Voice bridge and is enabled', () {
    const config = HermesCallConfig();
    expect(config.usable, isTrue);
    expect(config.baseUrl, HermesCallConfig.defaultBaseUrl);
    expect(config.normalizedBaseUrl, 'https://voice.hillyoung.ccwu.cc:9443');
  });

  test(
    'normalized URL strips trailing slashes and empty config is unusable',
    () {
      expect(
        const HermesCallConfig(
          baseUrl: 'https://example.test:9443///',
        ).normalizedBaseUrl,
        'https://example.test:9443',
      );
      expect(
        const HermesCallConfig(baseUrl: '   ', enabled: true).usable,
        isFalse,
      );
      expect(
        const HermesCallConfig(
          baseUrl: 'https://example.test',
          enabled: false,
        ).usable,
        isFalse,
      );
    },
  );

  test('fromJson falls back safely on malformed values', () {
    expect(
      HermesCallConfig.fromJson(null).baseUrl,
      HermesCallConfig.defaultBaseUrl,
    );
    expect(
      HermesCallConfig.fromJson({'baseUrl': '', 'enabled': 'yes'}).baseUrl,
      HermesCallConfig.defaultBaseUrl,
    );
    final parsed = HermesCallConfig.fromJson({
      'baseUrl': 'https://call.test:9443',
      'enabled': false,
      'token': 'tok',
    });
    expect(parsed.baseUrl, 'https://call.test:9443');
    expect(parsed.enabled, isFalse);
    expect(parsed.token, 'tok');
  });

  test('store persists and reloads the config', () async {
    SharedPreferences.setMockInitialValues({});
    const store = HermesCallConfigStore();
    expect((await store.load()).baseUrl, HermesCallConfig.defaultBaseUrl);

    const saved = HermesCallConfig(
      baseUrl: 'https://call.test:9443',
      enabled: false,
      token: 't',
    );
    await store.save(saved);
    expect(await store.load(), saved);
  });

  test('store keeps the default on corrupt stored JSON', () async {
    SharedPreferences.setMockInitialValues({
      HermesCallConfigStore.storageKey: '{not-json',
    });
    final loaded = await const HermesCallConfigStore().load();
    expect(loaded, const HermesCallConfig());
  });
}
