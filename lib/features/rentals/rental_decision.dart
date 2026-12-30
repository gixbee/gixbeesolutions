import 'package:flutter/material.dart';

class RentalDecision extends StatefulWidget {
  const RentalDecision(
      {super.key,
      required this.action,
      required this.vehicle,
      required this.offline});
  final String action;
  final bool vehicle, offline;
  @override
  State<RentalDecision> createState() => RentalDecisionState();
}

class RentalDecisionState extends State<RentalDecision> {
  final _key = GlobalKey<FormState>();
  final _data = <String, dynamic>{};
  bool _checked = false;
  Widget _number(String label, String key, {bool required = false}) =>
      TextFormField(
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: label),
          validator: (s) {
            if (!required && (s ?? '').isEmpty) return null;
            final value = num.tryParse(s ?? '');
            return value == null || !value.isFinite || value < 0
                ? 'Enter a valid reading'
                : null;
          },
          onSaved: (s) {
            if (s?.isNotEmpty == true) _data[key] = num.parse(s!);
          });
  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final dispatch = action == 'dispatch';
    final cancel = action == 'cancel' || action == 'reject';
    final title = switch (action) {
      'confirm' => 'Confirm booking',
      'dispatch' => 'Mark Dispatched',
      'return' => 'Mark Returned',
      'reject' => 'Decline request',
      _ => 'Cancel booking'
    };
    return AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Form(
            key: _key,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (cancel && !widget.offline)
                const Text(
                    'Any paid advance will be queued for a full refund.'),
              if (action == 'confirm')
                const Text(
                    'The customer will receive a confirmation. Verify pickup and return with their OTP.'),
              if (!widget.vehicle && (dispatch || action == 'return'))
                _number('Hour meter (optional)', 'meter'),
              if (widget.vehicle && (dispatch || action == 'return')) ...[
                _number('Odometer (km)', 'meter', required: dispatch),
                if (dispatch)
                  CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _checked,
                      title: const Text('Vehicle walkaround completed'),
                      onChanged: (v) => setState(() => _checked = v == true)),
                if (!dispatch) _number('Extra distance (km)', 'extraKm'),
              ],
              if (action == 'return') _number('Extra hours', 'extraHours'),
              if (action != 'confirm')
                TextFormField(
                    maxLength: 300,
                    decoration: InputDecoration(
                        labelText: cancel ? 'Reason' : 'Notes (optional)'),
                    validator: (s) => cancel && (s ?? '').trim().isEmpty
                        ? 'Enter a reason'
                        : null,
                    onSaved: (s) => _data['note'] = s?.trim()),
            ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Go back')),
          FilledButton(
              onPressed: dispatch && widget.vehicle && !_checked
                  ? null
                  : () {
                      if (!_key.currentState!.validate()) return;
                      _key.currentState!.save();
                      Navigator.pop(context,
                          {..._data, if (_checked) 'walkaroundOk': true});
                    },
              child: Text(title)),
        ]);
  }
}
