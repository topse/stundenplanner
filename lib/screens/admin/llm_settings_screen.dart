import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/repositories/llm_settings_repository.dart';
import '../../planner/llm/llm_config_service.dart';
import '../../planner/llm/llm_provider.dart';
import '../../planner/llm/personal_key_store.dart';

/// Admin form for the automatic-plan LLM provider (CLAUDE.md §"Automatic plan generation" /
/// §10.8). Edits the school-wide [LlmSettings] doc + the per-device personal key
/// through [LlmConfigService] — the screen never touches CouchDB or
/// `shared_preferences` directly.
///
/// The **key-scope radio** is where "ask which scope the first time a key is
/// needed" (§10.8) lives: `Kein Schlüssel` (local provider) / `Nur auf diesem
/// Gerät` (personal, off-CouchDB) / `Schulweit geteilt` (global, replicated).
class LlmSettingsScreen extends StatefulWidget {
  const LlmSettingsScreen({super.key});

  @override
  State<LlmSettingsScreen> createState() => _LlmSettingsScreenState();
}

class _LlmSettingsScreenState extends State<LlmSettingsScreen> {
  late final LlmConfigService _service;
  final _modelCtrl = TextEditingController();
  final _baseUrlCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();

  LlmProviderKind _kind = LlmProviderKind.claude;
  LlmKeyScope _scope = LlmKeyScope.none;
  bool _obscureKey = true;
  bool _loading = true;
  bool _saving = false;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _service = LlmConfigService(
      repo: LlmSettingsRepository(di<DartCouchDb>()),
      personalKeys: const SharedPrefsLlmKeyStore(),
    );
    _load();
  }

  Future<void> _load() async {
    final settings = await _service.loadSettings();
    // resolveConfig pulls the key from whichever scope is stored, so the field
    // pre-fills with the active key (the admin owns these settings; the global
    // key is already in the replicated doc they can read).
    final config = await _service.resolveConfig();
    if (!mounted) return;
    setState(() {
      _kind =
          LlmProviderKind.values.asNameMap()[settings?.providerKind] ??
          LlmProviderKind.claude;
      _scope = LlmKeyScope.fromName(settings?.keyScope);
      _modelCtrl.text = settings?.model ?? '';
      _baseUrlCtrl.text = settings?.baseUrl ?? '';
      _keyCtrl.text = config?.apiKey ?? '';
      _loading = false;
    });
  }

  @override
  void dispose() {
    _modelCtrl.dispose();
    _baseUrlCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  /// The live config from the current (possibly unsaved) form values — used by
  /// both "Speichern" and "Verbindung testen".
  LlmConfig _formConfig() => LlmConfig(
    kind: _kind,
    model: _modelCtrl.text.trim(),
    baseUrl: _kind == LlmProviderKind.openAiCompatible
        ? _baseUrlCtrl.text.trim()
        : null,
    apiKey: _scope == LlmKeyScope.none ? null : _keyCtrl.text.trim(),
  );

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final cfg = _formConfig();
      await _service.saveSettings(
        providerKind: cfg.kind,
        model: cfg.model,
        baseUrl: cfg.baseUrl,
        keyScope: _scope,
        apiKey: cfg.apiKey,
      );
      if (!mounted) return;
      // The SnackBar attaches to the app-level ScaffoldMessenger, so it stays
      // visible after this screen pops.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('KI-Einstellungen gespeichert.')),
      );
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _test() async {
    if (_testing) return;
    setState(() => _testing = true);
    final provider = LlmConfigService.buildProvider(_formConfig());
    String message;
    bool ok = false;
    try {
      // A tiny, schema-less "hi" round-trip just to prove the endpoint + key
      // work — cheap and provider-agnostic (see [LlmProvider.ping]). It does not
      // exercise structured output; that's validated on the first real run.
      await provider.ping();
      ok = true;
      message = 'Verbindung erfolgreich.';
    } on LlmException catch (e) {
      message = 'Verbindung fehlgeschlagen: ${e.message}';
    } catch (e) {
      message = 'Verbindung fehlgeschlagen: $e';
    } finally {
      provider.close();
    }
    if (!mounted) return;
    setState(() => _testing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: ok ? null : Theme.of(context).colorScheme.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('KI Einstellungen')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  'Sprachmodell für die automatische Planung. Das Modell '
                  'übersetzt nur Vorgaben in Regeln — die Platzierung übernimmt '
                  'der Solver.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),

                Text('Anbieter', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<LlmProviderKind>(
                  segments: const [
                    ButtonSegment(
                      value: LlmProviderKind.claude,
                      label: Text('Claude'),
                      icon: Icon(Icons.auto_awesome),
                    ),
                    ButtonSegment(
                      value: LlmProviderKind.openAiCompatible,
                      label: Text('OpenAI-kompatibel'),
                      icon: Icon(Icons.dns_outlined),
                    ),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (s) => setState(() => _kind = s.first),
                ),
                if (_kind == LlmProviderKind.openAiCompatible)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'OpenAI, Ollama oder LM Studio (lokal = offline-fähig).',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 24),

                TextField(
                  controller: _modelCtrl,
                  decoration: InputDecoration(
                    labelText: 'Modell',
                    hintText: _kind == LlmProviderKind.claude
                        ? 'z.B. claude-opus-4-8'
                        : 'z.B. gpt-4o-mini oder llama3, default: qwen2.5:7b',
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_kind == LlmProviderKind.openAiCompatible) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: _baseUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Basis-URL',
                      hintText:
                          'z.B. http://localhost:1234 (LM Studio) '
                          'oder :11434 (Ollama)',
                      helperText: '„/v1" wird bei Bedarf automatisch ergänzt.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 24),

                Text('API-Schlüssel', style: theme.textTheme.titleSmall),
                RadioGroup<LlmKeyScope>(
                  groupValue: _scope,
                  onChanged: (v) => setState(() => _scope = v!),
                  child: const Column(
                    children: [
                      RadioListTile<LlmKeyScope>(
                        value: LlmKeyScope.none,
                        dense: true,
                        title: Text('Kein Schlüssel'),
                        subtitle: Text(
                          'Lokaler Anbieter ohne Authentifizierung.',
                        ),
                      ),
                      RadioListTile<LlmKeyScope>(
                        value: LlmKeyScope.personal,
                        dense: true,
                        title: Text('Nur auf diesem Gerät'),
                        subtitle: Text(
                          'Bleibt lokal gespeichert, wird nicht synchronisiert.',
                        ),
                      ),
                      RadioListTile<LlmKeyScope>(
                        value: LlmKeyScope.global,
                        dense: true,
                        title: Text('Schulweit geteilt'),
                        subtitle: Text(
                          'Wird in der Datenbank gespeichert und mit allen '
                          'Geräten/Nutzern synchronisiert.',
                        ),
                      ),
                    ],
                  ),
                ),
                if (_scope != LlmKeyScope.none) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _keyCtrl,
                    obscureText: _obscureKey,
                    decoration: InputDecoration(
                      labelText: 'Schlüssel',
                      hintText: 'sk-…',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscureKey
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setState(() => _obscureKey = !_obscureKey),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 24),

                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _testing ? null : _test,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_tethering),
                      label: const Text('Verbindung testen'),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('Speichern'),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
