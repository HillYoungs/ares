import 'package:flutter/material.dart';

import '../services/hermes_call_config.dart';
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
    setState(() => _saving = true);
    try {
      await widget.store.save(_current);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = 'Saved';
        _messageIsError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = 'Could not save: $error';
        _messageIsError = true;
      });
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
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: _loading
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Center(child: CircularProgressIndicator()),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile.adaptive(
                    key: const ValueKey('hermes-call-enabled'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Realtime voice call'),
                    subtitle: const Text(
                      'Use the Hermes Voice bridge for hands-free calls',
                    ),
                    value: _enabled,
                    onChanged: (value) => setState(() => _enabled = value),
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    key: const ValueKey('hermes-call-url'),
                    controller: _baseUrl,
                    decoration: const InputDecoration(
                      labelText: 'Voice bridge URL',
                      hintText: 'https://voice.example:9443',
                      border: OutlineInputBorder(),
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
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _messageIsError
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const ValueKey('hermes-call-test'),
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
