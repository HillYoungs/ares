import 'dart:async';

import 'package:flutter/material.dart';

import '../../nextgen/theme/nextgen_theme.dart';
import '../services/hermes_call_config.dart';
import '../services/hermes_call_incoming.dart';
import '../services/hermes_call_transport.dart';

/// Settings card for the Hermes Voice bridge endpoint. The bridge is optional;
/// an installation with no bridge simply never shows the call entry.
class HermesCallSettingsPanel extends StatefulWidget {
  const HermesCallSettingsPanel({
    super.key,
    this.store = const HermesCallConfigStore(),
  });

  final HermesCallConfigStore store;

  @override
  State<HermesCallSettingsPanel> createState() =>
      _HermesCallSettingsPanelState();
}

class _HermesCallSettingsPanelState extends State<HermesCallSettingsPanel> {
  final TextEditingController _baseUrl = TextEditingController();
  bool _enabled = true;
  bool _loading = true;
  bool _saving = false;
  bool _testing = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await widget.store.load();
    if (!mounted) return;
    setState(() {
      _baseUrl.text = config.baseUrl;
      _enabled = config.enabled;
      _loading = false;
    });
  }

  HermesCallConfig get _current => HermesCallConfig(
    baseUrl: _baseUrl.text.trim().isEmpty
        ? HermesCallConfig.defaultBaseUrl
        : _baseUrl.text.trim(),
    enabled: _enabled,
  );

  Future<void> _save() async {
    if (_saving) return;
    final saved = _current;
    setState(() => _saving = true);
    try {
      await widget.store.save(saved);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = 'Saved';
        _messageIsError = false;
      });
      // The native incoming-call listener follows the saved endpoint; a
      // disabled bridge stops ringing and drops its foreground notification.
      // Keep it off the save path so a slow native channel never delays the
      // settings confirmation.
      unawaited(_syncIncomingListener(saved));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = 'Could not save: $error';
        _messageIsError = true;
      });
    }
  }

  Future<void> _syncIncomingListener(HermesCallConfig config) async {
    final incoming = HermesCallIncoming();
    try {
      if (config.usable && config.baseUrl.trim().isNotEmpty) {
        await incoming.startListening(
          baseUrl: config.normalizedBaseUrl,
          token: config.token,
        );
      } else {
        await incoming.stopListening();
      }
    } finally {
      await incoming.close();
    }
  }

  Future<void> _test() async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _message = null;
    });
    final transport = HermesCallTransport(_current);
    try {
      final ok = await transport.health();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _message = ok ? 'Bridge is reachable' : 'Bridge did not answer OK';
        _messageIsError = !ok;
      });
    } finally {
      transport.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.stroke),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: _loading
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Center(
                  child: CircularProgressIndicator(color: c.accent),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile.adaptive(
                    key: const ValueKey('hermes-call-enabled'),
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: c.accent,
                    title: Text(
                      'Realtime voice call',
                      style: NgType.body.copyWith(
                        color: c.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      'Use the Hermes Voice bridge for hands-free calls',
                      style: NgType.caption.copyWith(color: c.text3),
                    ),
                    value: _enabled,
                    onChanged: (value) => setState(() => _enabled = value),
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    key: const ValueKey('hermes-call-url'),
                    controller: _baseUrl,
                    style: NgType.bodySmall.copyWith(color: c.text),
                    decoration: InputDecoration(
                      labelText: 'Voice bridge URL',
                      hintText: 'https://voice.example:9443',
                      labelStyle: NgType.bodySmall.copyWith(color: c.text2),
                      hintStyle: NgType.bodySmall.copyWith(color: c.text3),
                      filled: true,
                      fillColor: c.input,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: c.stroke),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: c.stroke),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: c.accent),
                      ),
                    ),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                  ),
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        _message!,
                        key: const ValueKey('hermes-call-settings-message'),
                        style: NgType.caption.copyWith(
                          color: _messageIsError ? c.danger : c.success,
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const ValueKey('hermes-call-test'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: c.text,
                            side: BorderSide(color: c.stroke),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: _testing ? null : _test,
                          child: Text(
                            _testing ? 'Testing…' : 'Test connection',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('hermes-call-save'),
                          style: FilledButton.styleFrom(
                            backgroundColor: c.accent,
                            foregroundColor: c.onAccent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: _saving ? null : _save,
                          child: Text(_saving ? 'Saving…' : 'Save'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}
