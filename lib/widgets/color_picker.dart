import 'package:flutter/material.dart';

/// Canonical palette used for both Lehrer and Klasse colours throughout the
/// app. Stored as ARGB ints for dart_mappable compatibility; use `Color(v)` to
/// convert to a Flutter colour.
const List<int> kPresetColors = [
  //0xFFEF5350, // red
  //0xFFEC407A, // pink
  0xFFAB47BC, // purple
  0xFF7E57C2, // deep purple
  0xFF5C6BC0, // indigo
  0xFF42A5F5, // blue
  0xFF29B6F6, // light blue
  0xFF26C6DA, // cyan
  0xFF26A69A, // teal
  0xFF66BB6A, // green
  0xFF9CCC65, // light green
  0xFFD4E157, // lime
  0xFFFFEE58, // yellow
  0xFFFFCA28, // amber
  0xFFFFA726, // orange
  //0xFFFF7043, // deep orange
  0xFF8D6E63, // brown
  0xFF78909C, // blue grey
  0xFFFFFFFF, // white
  0xFF000000, // black
];

/// Shows a modal colour-picker dialog and returns the chosen ARGB int, or
/// null if the user cancelled.
///
/// [initial] is the currently selected colour (used to render the selection
/// ring). Passing null shows no pre-selected item.
Future<int?> showColorPickerDialog(
  BuildContext context, {
  required int? initial,
}) {
  return showDialog<int>(
    context: context,
    builder: (ctx) => _ColorPickerDialog(initial: initial),
  );
}

class _ColorPickerDialog extends StatelessWidget {
  const _ColorPickerDialog({required this.initial});
  final int? initial;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Farbe wählen'),
      content: SizedBox(
        width: 320,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in kPresetColors)
              GestureDetector(
                onTap: () => Navigator.pop(context, c),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: c == initial
                        ? Border.all(
                            color: Theme.of(context).colorScheme.primary,
                            width: 3,
                          )
                        : Border.all(color: Colors.grey.shade300),
                  ),
                  child: c == initial
                      ? Icon(
                          Icons.check,
                          size: 18,
                          color: Color(c).computeLuminance() > 0.5
                              ? Colors.black
                              : Colors.white,
                        )
                      : null,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
      ],
    );
  }
}
