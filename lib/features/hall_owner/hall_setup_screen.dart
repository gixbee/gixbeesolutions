import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import 'hall_access.dart';
import 'hall_business_home_screen.dart';
import 'hall_owner_ui.dart';

class HallSetupScreen extends HallAccessScreen {
  const HallSetupScreen({super.key, required super.business});
  @override
  Widget buildVerified(Business current) => HallVenueForm(business: current);
}

/// Setup and later parking changes write the same venue-wide fields.
class HallVenueForm extends ConsumerStatefulWidget {
  const HallVenueForm(
      {super.key, required this.business, this.venue, this.hallCount = 0});
  final Business business;
  final Map<String, dynamic>? venue;
  final int hallCount;
  @override
  ConsumerState<HallVenueForm> createState() => _HallVenueFormState();
}

class _HallVenueFormState extends ConsumerState<HallVenueForm> {
  bool get editing => widget.venue != null;
  late bool _parking = editing;
  bool _saving = false;
  final _form = GlobalKey<FormState>();
  late final _minimum = widget.hallCount > 0 ? widget.hallCount : 1;
  late final _planned = widget.venue?['plannedHallCount'] as int? ?? 1;
  late final _maximum = _planned > 20 ? _planned : 20;
  late final _count = TextEditingController(
      text: '${_planned < _minimum ? _minimum : _planned}');
  late final _car = TextEditingController(
      text: "${widget.venue?['commonParking']?['car'] ?? 0}");
  late final _bike = TextEditingController(
      text: "${widget.venue?['commonParking']?['bike'] ?? 0}");

  @override
  void dispose() {
    _count.dispose();
    _car.dispose();
    _bike.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    if (!_parking) {
      setState(() => _parking = true);
      return;
    }
    setState(() => _saving = true);
    try {
      final venue = await ref
          .read(hallRepositoryProvider)
          .patchVenue(widget.business.id, {
        'plannedHallCount': int.parse(_count.text.trim()),
        'commonParking': {
          'car': int.parse(_car.text.trim()),
          'bike': int.parse(_bike.text.trim())
        },
        if (!editing) ...{
          'hallSetupComplete': true,
          'timezone': 'Asia/Kolkata'
        },
      });
      if (!mounted) return;
      if (editing) {
        Navigator.pop(context);
      } else {
        Navigator.pushReplacement(
            context,
            MaterialPageRoute<void>(
                builder: (_) => HallBusinessHomeScreen(
                    business: widget.business, initialVenue: venue)));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showGxSnack(context,
          'Could not save the venue. Check your connection and try again.',
          type: GxSnackType.error);
    }
  }

  Widget _number(TextEditingController controller, String title, IconData icon,
          {int min = 0, int max = 10000}) =>
      TextFormField(
          key: ValueKey(title),
          controller: controller,
          enabled: !_saving,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: title, prefixIcon: Icon(icon)),
          validator: (raw) {
            final value = int.tryParse(raw?.trim() ?? '');
            return value != null && value >= min && value <= max
                ? null
                : 'Enter a whole number from $min to $max';
          });

  @override
  Widget build(BuildContext context) {
    final shared = (int.tryParse(_count.text) ?? 1) > 1;
    final backStep = !editing && _parking;
    return BusinessWorkspace(
        builder: (context) => PopScope(
            canPop: !_saving && !backStep,
            onPopInvokedWithResult: (pop, _) {
              if (!pop && backStep && !_saving) {
                setState(() => _parking = false);
              }
            },
            child: Scaffold(
              appBar: AppBar(
                  title: Text(editing ? 'Venue settings' : 'Hall setup')),
              body: SafeArea(
                  child: Form(
                      key: _form,
                      child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            HallIdentity(
                                widget.business.name,
                                editing
                                    ? 'Venue-wide settings'
                                    : 'Step ${_parking ? 2 : 1} of 2'),
                            const SizedBox(height: 18),
                            if (!editing) ...[
                              LinearProgressIndicator(
                                  value: _parking ? 1 : .5,
                                  borderRadius: BorderRadius.circular(6)),
                              const SizedBox(height: 18),
                            ],
                            if (!_parking || editing) ...[
                              OwnerPanel([
                                const OwnerHeading('Halls at this venue'),
                                const Text(
                                    'How many halls or event spaces does this venue have?'),
                                _number(_count, 'Number of halls',
                                    Icons.account_balance_outlined,
                                    min: _minimum, max: _maximum),
                                Text(editing
                                    ? 'You already have ${widget.hallCount} halls here.'
                                    : 'You can add each hall and set its prices after setup.'),
                              ], gap: 16),
                              const SizedBox(height: 16),
                            ],
                            if (_parking) ...[
                              OwnerPanel([
                                OwnerHeading(shared || editing
                                    ? 'Shared parking'
                                    : 'Parking'),
                                const Text(
                                    'Enter the total parking capacity for the venue. Enter 0 if parking is unavailable.'),
                                _number(_car, 'Car parking',
                                    Icons.directions_car_outlined),
                                _number(_bike, 'Bike parking',
                                    Icons.two_wheeler_outlined),
                              ], gap: 16),
                              const SizedBox(height: 18),
                            ],
                            FilledButton(
                                onPressed: _saving ? null : _submit,
                                child: Text(_saving
                                    ? 'Saving…'
                                    : !_parking
                                        ? 'Continue'
                                        : editing
                                            ? 'Save changes'
                                            : 'Save venue')),
                            TextButton(
                                onPressed: _saving
                                    ? null
                                    : () => Navigator.pop(context),
                                child: const Text('Cancel')),
                          ]))),
            )));
  }
}
