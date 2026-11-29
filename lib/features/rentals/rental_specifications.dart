import 'package:flutter/material.dart';

typedef RentalSpecification = ({String label, String value});

const maxRentalSpecifications = 12;

List<RentalSpecification> rentalSpecifications(Object? raw) {
  if (raw is! List) return [];
  return [
    for (final row in raw.whereType<Map>())
      if (row['label'] is String && row['value'] is String)
        (
          label: (row['label'] as String).trim(),
          value: (row['value'] as String).trim()
        ),
  ].where((row) => row.label.isNotEmpty && row.value.isNotEmpty).toList();
}

List<Map<String, String>> rentalSpecificationsJson(
        List<RentalSpecification> rows) =>
    [
      for (final row in rows) {'label': row.label, 'value': row.value},
    ];

Future<RentalSpecification?> editRentalSpecification(
  BuildContext context, {
  RentalSpecification? existing,
  required Iterable<String> usedLabels,
}) {
  final form = GlobalKey<FormState>();
  var label = existing?.label ?? '';
  var value = existing?.value ?? '';
  return showDialog<RentalSpecification>(
    context: context,
    builder: (context) => AlertDialog(
      title:
          Text(existing == null ? 'Add specification' : 'Edit specification'),
      content: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: label,
                decoration: const InputDecoration(
                    labelText: 'Name', hintText: 'Power, capacity or size'),
                textInputAction: TextInputAction.next,
                maxLength: 40,
                onChanged: (text) => label = text,
                validator: (text) {
                  final candidate = (text ?? '').trim();
                  if (candidate.isEmpty || candidate.runes.length > 40) {
                    return 'Enter a name of up to 40 characters';
                  }
                  return usedLabels.any((used) =>
                          used.toLowerCase() == candidate.toLowerCase())
                      ? 'This name is already in use'
                      : null;
                },
              ),
              TextFormField(
                initialValue: value,
                decoration: const InputDecoration(
                    labelText: 'Value', hintText: '5 kVA, 500 L or 6 ft'),
                maxLength: 100,
                onChanged: (text) => value = text,
                validator: (text) {
                  final candidate = (text ?? '').trim();
                  return candidate.isEmpty || candidate.runes.length > 100
                      ? 'Enter a value of up to 100 characters'
                      : null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate()) {
              Navigator.pop(
                  context, (label: label.trim(), value: value.trim()));
            }
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
