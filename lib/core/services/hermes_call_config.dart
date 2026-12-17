import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Connection settings for the Hermes realtime voice call bridge.
///
/// The call bridge is the Pipecat SmallWebRTC service (the same service the
/// standalone Hermes Voice app talks to). It is intentionally per-device: the
/// endpoint is stored in preferences so each phone can point at its own
/// server.
@immutable
class HermesCallConfig {
  const HermesCallConfig({
    this.baseUrl = defaultBaseUrl,
    this.enabled = true,
    this.token = '',
  });

  /// The Hermes Voice bridge used by this fork unless the user overrides it.
  static const defaultBaseUrl = 'https://voice.hillyoung.ccwu.cc:9443';

  final String baseUrl;
  final bool enabled;

  /// Optional bearer token for bridges that enable request authentication.
  final String token;

  bool get usable => enabled && baseUrl.trim().isNotEmpty;

  String get normalizedBaseUrl {
    final trimmed = baseUrl.trim();
    return trimmed.replaceFirst(RegExp(r'/+$'), '');
  }

  @override
  bool operator ==(Object other) =>
      other is HermesCallConfig &&
      other.baseUrl == baseUrl &&
      other.enabled == enabled &&
      other.token == token;

  @override
  int get hashCode => Object.hash(baseUrl, enabled, token);

  Map<String, dynamic> toJson() => {
    'baseUrl': baseUrl,
    'enabled': enabled,
    'token': token,
  };

  static HermesCallConfig fromJson(Object? raw) {
    if (raw is! Map) return const HermesCallConfig();
    final base = raw['baseUrl']?.toString();
    return HermesCallConfig(
      baseUrl: base == null || base.trim().isEmpty ? defaultBaseUrl : base,
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : true,
      token: raw['token']?.toString() ?? '',
    );
  }
}

/// Loads and persists [HermesCallConfig] on this device.
class HermesCallConfigStore {
  const HermesCallConfigStore();

  static const storageKey = 'hermes_call_config_v1';

  Future<HermesCallConfig> load() async {
    try {
      final store = await SharedPreferences.getInstance();
      final raw = store.getString(storageKey);
      if (raw == null || raw.isEmpty) return const HermesCallConfig();
      return HermesCallConfig.fromJson(jsonDecode(raw));
    } catch (_) {
      return const HermesCallConfig();
    }
  }

  Future<void> save(HermesCallConfig config) async {
    final store = await SharedPreferences.getInstance();
    await store.setString(storageKey, jsonEncode(config.toJson()));
  }
}
