import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared editor for a class' `lehrerStundenFaktor` (the "Gewicht" that scales
/// the teacher-hour weighting of every stunde in the class). A `−  value  +`
/// stepper in **0.05** increments plus a decimal text field (comma or point).
/// Value is clamped to a positive minimum (a faktor of 0 would zero out the
/// class' teacher load). Returns the new faktor, or null on cancel.
///
/// Used by both the class sidebar and the Vorplanung matrix so the two entry
/// points behave identically.
Future<double?> showKlasseFaktorDialog(
  BuildContext context, {
  required double initial,
}) {
  return showDialog<double>(
    context: context,
    builder: (ctx) => _FaktorEditDialog(initial: initial),
  );
}

/// Snap [v] to the nearest 0.05 grid point (avoids `1.0000000000000002`
/// artefacts from repeated 0.05 addition).
double _snap(double v) => (v / _step).round() * _step;

const _step = 0.05;
const _min = 0.05;

class _FaktorEditDialog extends StatefulWidget {
  const _FaktorEditDialog({required this.initial});

  final double initial;

  @override
  State<_FaktorEditDialog> createState() => _FaktorEditDialogState();
}

class _FaktorEditDialogState extends State<_FaktorEditDialog> {
  late final _controller = TextEditingController(text: _fmt(widget.initial))
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: _fmt(widget.initial).length,
    );

  static String _fmt(double v) => v.toStringAsFixed(2);

  /// Current field value, parsed comma-tolerant, clamped to the positive
  /// minimum; falls back to the minimum on empty/garbage input.
  double get _value {
    final parsed = double.tryParse(_controller.text.trim().replaceAll(',', '.'));
    if (parsed == null) return _min;
    return parsed < _min ? _min : parsed;
  }

  void _setValue(double v) {
    final clamped = v < _min ? _min : v;
    _controller.text = _fmt(clamped);
    setState(() {});
  }

  void _submit() => Navigator.pop(context, _value);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Gewicht (Lehrer-Faktor)'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.remove),
                tooltip: '− 0,05',
                onPressed:
                    _value > _min ? () => _setValue(_snap(_value - _step)) : null,
              ),
              SizedBox(
                width: 88,
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  textAlign: TextAlign.center,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  style: Theme.of(context).textTheme.headlineSmall,
                  decoration: const InputDecoration(border: OutlineInputBorder()),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add),
                tooltip: '+ 0,05',
                onPressed: () => _setValue(_snap(_value + _step)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Skaliert die Lehrer-Stundenberechnung dieser Klasse.',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen')),
        FilledButton(onPressed: _submit, child: const Text('OK')),
      ],
    );
  }
}
