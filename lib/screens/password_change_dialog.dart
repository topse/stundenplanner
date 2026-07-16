import 'package:flutter/material.dart';

/// Reusable dialog that collects a new password with confirmation. Returns
/// the new password (non-empty) via `Navigator.pop`, or `null` on cancel.
class PasswordChangeDialog extends StatefulWidget {
  const PasswordChangeDialog({super.key, required this.title});

  /// Localised title, e.g. "Passwort: alice" (admin variant) or
  /// "Eigenes Passwort ändern" (self-service).
  final String title;

  @override
  State<PasswordChangeDialog> createState() => _PasswordChangeDialogState();
}

class _PasswordChangeDialogState extends State<PasswordChangeDialog> {
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _pw2 = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  void _submit() {
    final pw = _pw.text;
    if (pw.isEmpty) {
      setState(() => _error = 'Passwort darf nicht leer sein.');
      return;
    }
    if (pw != _pw2.text) {
      setState(() => _error = 'Die Passwörter stimmen nicht überein.');
      return;
    }
    Navigator.pop(context, pw);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _pw,
            autofocus: true,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: 'Neues Passwort',
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pw2,
            obscureText: _obscure,
            decoration: const InputDecoration(labelText: 'Wiederholen'),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Speichern')),
      ],
    );
  }
}
