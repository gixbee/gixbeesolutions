import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/events_repository.dart' show eventError;
import '../../repositories/matching_repository.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../business/hiring_language_picker.dart';

class JobMatchingDetailsScreen extends ConsumerStatefulWidget {
  const JobMatchingDetailsScreen({
    super.key,
    required this.details,
    required this.languages,
  });

  final Map<String, dynamic> details;
  final List<Map<String, dynamic>> languages;

  @override
  ConsumerState<JobMatchingDetailsScreen> createState() =>
      _JobMatchingDetailsScreenState();
}

class _JobMatchingDetailsScreenState
    extends ConsumerState<JobMatchingDetailsScreen> {
  static const _genders = {
    'MALE': 'Male',
    'FEMALE': 'Female',
    'TRANSGENDER': 'Transgender',
    'OTHER': 'Other',
  };
  static const _disabilityStatuses = {
    '': 'Leave blank',
    'no': 'No',
    'yes': 'Yes',
    'prefer_not_to_say': 'Prefer not to say',
  };
  static const _categories = {
    'locomotor': 'Locomotor disability',
    'visual': 'Visual impairment',
    'hearing': 'Hearing impairment',
    'speech': 'Speech & language',
    'intellectual': 'Intellectual disability',
    'multiple': 'Multiple disabilities',
    'other': 'Other',
  };

  final _percentage = TextEditingController();
  DateTime? _dateOfBirth;
  String? _gender;
  String? _category;
  String _disability = '';
  List<String> _languages = [];
  bool _consent = false;
  bool _integrity = false;
  bool _saving = false;

  bool get _editing => widget.details['ready'] == true;
  bool get _accountDob => widget.details['dateOfBirthFromAccount'] == true;
  bool get _accountGender => widget.details['genderFromAccount'] == true;

  @override
  void initState() {
    super.initState();
    final saved = widget.details;
    _dateOfBirth = DateTime.tryParse('${saved['dateOfBirth'] ?? ''}');
    _gender = saved['gender'] as String?;
    _languages =
        (saved['languageIds'] as List? ?? []).whereType<String>().toList();
    _disability = saved['disabilityStatus'] as String? ?? '';
    _category = saved['disabilityCategory'] as String?;
    _percentage.text = '${saved['disabilityPercentage'] ?? ''}';
    _consent = _integrity = _editing;
  }

  @override
  void dispose() {
    _percentage.dispose();
    super.dispose();
  }

  String _dateOnly(DateTime value) => value.toIso8601String().split('T').first;

  Future<void> _chooseBirthday() async {
    final now = DateTime.now();
    final birthday = await showDatePicker(
      context: context,
      initialDate: _dateOfBirth ?? DateTime(now.year - 18, now.month, now.day),
      firstDate: DateTime(1900),
      lastDate: now,
      initialEntryMode: DatePickerEntryMode.input,
      helpText: 'Date of birth',
    );
    if (mounted && birthday != null) setState(() => _dateOfBirth = birthday);
  }

  Future<void> _save() async {
    final dob = _dateOfBirth;
    final percentage = int.tryParse(_percentage.text);
    final error =
        switch ((dob != null, _gender != null, _languages.isNotEmpty)) {
      (false, _, _) => 'Enter your date of birth.',
      (_, false, _) => 'Select your gender.',
      (_, _, false) => 'Choose at least one language.',
      _
          when _disability == 'yes' &&
              (_category == null ||
                  percentage == null ||
                  percentage < 1 ||
                  percentage > 100) =>
        'Choose a disability category and enter a percentage from 1 to 100.',
      _ when !_consent || !_integrity => 'Confirm both statements to continue.',
      _ => null,
    };
    if (error != null) {
      showGxSnack(context, error, type: GxSnackType.error);
      return;
    }
    setState(() => _saving = true);
    try {
      final details =
          await ref.read(matchingRepositoryProvider).saveJobMatchingDetails({
        'dateOfBirth': _dateOnly(dob!),
        'gender': _gender,
        'languageIds': _languages,
        'consent': _consent,
        'integrity': _integrity,
        'disabilityStatus': _disability.isEmpty ? null : _disability,
        'disabilityCategory': _disability == 'yes' ? _category : null,
        'disabilityPercentage': _disability == 'yes' ? percentage : null,
      });
      if (mounted) Navigator.pop(context, details);
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e), type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _select(Map<String, String> options, String? value,
          ValueChanged<String?>? onChanged) =>
      DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        isDense: false,
        itemHeight: null,
        decoration: const InputDecoration(
          contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        ),
        items: [
          for (final entry in options.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: onChanged,
      );

  Widget _labeledField(String label, Widget field) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(child: Text(label)),
          const SizedBox(height: 8),
          Semantics(label: label, child: field),
        ],
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(_editing ? 'Edit my details' : 'Job matching details')),
        body: AbsorbPointer(
          absorbing: _saving,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                  'These details apply to all your career profiles. You must be 18 or older.'),
              const SizedBox(height: 16),
              _labeledField(
                'Gender as shown on your ID',
                _select(
                  _genders,
                  _gender,
                  _accountGender
                      ? null
                      : (value) => setState(() => _gender = value),
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Date of birth'),
                subtitle: Text(_dateOfBirth == null
                    ? 'Select your date of birth'
                    : MaterialLocalizations.of(context)
                        .formatShortDate(_dateOfBirth!)),
                trailing: Icon(_accountDob
                    ? Icons.lock_outline
                    : Icons.calendar_today_outlined),
                onTap: _accountDob ? null : _chooseBirthday,
              ),
              const SizedBox(height: 12),
              HiringLanguageSection(
                forJobSeeker: true,
                selectedIds: _languages,
                catalogRows: widget.languages,
                restoredDraft: true,
                minSelection: 1,
                onChanged: (ids) => setState(() => _languages = List.of(ids)),
              ),
              const SizedBox(height: 20),
              Text('Diversity & inclusion',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              _labeledField(
                'Do you have a disability? (optional)',
                _select(
                  _disabilityStatuses,
                  _disability,
                  (value) => setState(() {
                    _disability = value ?? '';
                    if (_disability != 'yes') {
                      _category = null;
                      _percentage.clear();
                    }
                  }),
                ),
              ),
              if (_disability == 'yes') ...[
                const SizedBox(height: 12),
                _labeledField(
                  'Disability category',
                  _select(_categories, _category,
                      (value) => setState(() => _category = value)),
                ),
                const SizedBox(height: 12),
                _labeledField(
                  'Disability percentage',
                  TextField(
                    controller: _percentage,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3)
                    ],
                    decoration: const InputDecoration(
                      helperText:
                          'Enter the percentage on your certificate (1–100).',
                      helperMaxLines: 5,
                      suffixText: '%',
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _consent,
                onChanged: (value) => setState(() => _consent = value ?? false),
                title: const Text(
                    'I agree Gixbee may use these details for job matching.'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _integrity,
                onChanged: (value) =>
                    setState(() => _integrity = value ?? false),
                title: const Text(
                    'I confirm these details are correct and belong to me.'),
              ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GxButton(
              label: _editing ? 'Save details' : 'Continue',
              onTap: _saving ? null : _save,
              loading: _saving,
            ),
          ),
        ),
      );
}
