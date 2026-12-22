import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/hiring_catalogue_provider.dart';
import '../../theme.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../repositories/hiring_repository.dart';
import '../../repositories/business_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../shared/models/job_post.dart';
import '../booking/location_pin_screen.dart';
import '../business/hiring_location_pay.dart';
import '../profile/addresses/address_place_picker.dart';
import 'driving_preferences.dart';
import 'hiring_master_picker.dart';

class PostJobScreen extends ConsumerStatefulWidget {
  final String? businessId;
  const PostJobScreen({super.key, this.businessId});

  @override
  ConsumerState<PostJobScreen> createState() => _PostJobScreenState();
}

class _PostJobScreenState extends ConsumerState<PostJobScreen> {
  final _formKey = GlobalKey<FormState>();

  final _titleController = TextEditingController();
  final _openingsController = TextEditingController(text: '1');
  final _salaryController = TextEditingController();
  final _locationController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _customSkillController = TextEditingController();

  final List<String> _customSkills = [];
  final Set<String> _skillIds = {};
  Map<String, String> _skillChoices = {};
  bool _drivingPreferencesEnabled = false;
  Set<String> _drivingPreferences = {};
  Map<String, String> _sectors = {};
  HiringPositionPick? _position;
  String? _positionError;
  int _positionRequest = 0;
  String? _sectorId;
  String? _qualificationId;
  String? _locationId;

  String _selectedExperience = 'Fresher';
  final List<String> _experienceOptions = ['Fresher', '1-2 yrs', '3-5 yrs', '5+ yrs'];

  String _selectedJobType = 'Full Time';
  final List<String> _jobTypeOptions = ['Full Time', 'Part Time', 'Contract'];
  Set<String> _workModes = {'ONSITE'};
  bool _workModeApplicable = true;
  bool get _modesReady => !_workModeApplicable || _workModes.isNotEmpty;
  bool get _needsLocation =>
      needsWorkLocation(_workModes, applicable: _workModeApplicable);
  Set<String> _workSchedules = {defaultWorkSchedule};
  String _salaryPeriod = 'MONTHLY';
  PinnedLocation? _pin;

  bool _isLoading = false;
  bool _loadingSkills = false;

  bool get _hasAnySkill => _skillIds.isNotEmpty || _customSkills.isNotEmpty;

  Map<String, String> _activeOptions(List? rows) => {
        for (final row in (rows ?? const []).whereType<Map>())
          if (row['isActive'] != false && row['id'] != null)
            '${row['id']}': '${row['label'] ?? row['id']}',
      };

  Future<void> _selectPosition(HiringPositionPick? pick) async {
    final request = ++_positionRequest;
    setState(() {
      if (pick != null &&
          (_titleController.text.trim().isEmpty || _titleController.text == _position?.label)) {
        _titleController.text = pick.label;
      }
      if (pick?.id != _position?.id) {
        _sectorId = null;
        _sectors = {};
        _skillChoices = {};
        _skillIds.clear();
        _workModeApplicable = pick == null;
        _drivingPreferencesEnabled = false;
        _drivingPreferences = {};
      }
      _position = pick;
      _loadingSkills = pick != null;
      _positionError = null;
    });
    if (pick == null) return;
    try {
      final detail = await ref.read(matchingRepositoryProvider).hiringPosition(pick.id);
      if (!mounted || request != _positionRequest) return;
      final sectors = _activeOptions(detail['sectors'] as List?);
      setState(() {
        _loadingSkills = false;
        if (detail['isActive'] == false || sectors.isEmpty) {
          _positionError = 'This position is no longer available. Choose another or clear it.';
          return;
        }
        _sectors = sectors;
        if (!sectors.containsKey(_sectorId)) _sectorId = null;
        if (sectors.length == 1) _sectorId = sectors.keys.single;
        _skillChoices = _activeOptions(detail['skills'] as List?);
        _skillIds.retainAll(_skillChoices.keys);
        _workModeApplicable = workModeApplicable(detail);
        _drivingPreferencesEnabled = detail['drivingPreferencesEnabled'] == true;
        if (!_drivingPreferencesEnabled) _drivingPreferences = {};
      });
    } catch (_) {
      if (!mounted || request != _positionRequest) return;
      setState(() {
        _loadingSkills = false;
        _positionError = 'Could not load this position. Retry or clear it to use custom skills.';
      });
    }
  }

  void _addCustomSkill() {
    final skill = _customSkillController.text.trim();
    if (skill.isEmpty) return;
    setState(() {
      if (!_customSkills.contains(skill)) _customSkills.add(skill);
      _customSkillController.clear();
    });
  }

  void _submitJob() async {
    if (!_modesReady ||
        _workSchedules.isEmpty ||
        !_formKey.currentState!.validate()) {
      return;
    }
    if (_drivingPreferencesEnabled && _drivingPreferences.isEmpty) {
      showGxSnack(context, 'Choose at least one driving preference.');
      return;
    }
    final needsLocation = _needsLocation;
    if (needsLocation && _locationController.text.trim().isEmpty) {
      showGxSnack(context, 'Choose a workplace or confirm a map pin');
      return;
    }
    if (!_hasAnySkill) {
      showGxSnack(
        context,
        _position == null
            ? 'Pick a position and select at least one skill'
            : 'Select at least one catalogue skill or add a custom skill',
      );
      return;
    }

    // Keep the validated mapping together while the business chooser is open.
    final openings = int.parse(_openingsController.text, radix: 10);
    final positionId = _position?.id;
    final sectorId = _sectorId;
    final qualificationId = _qualificationId;
    final skillIds = _skillIds.toList();
    final drivingPreferences = _drivingPreferences.toList();
    final applicable = _workModeApplicable;
    final workModes = applicable ? _workModes.toList() : const <String>[];
    final locationText = needsLocation ? _locationController.text.trim() : 'Remote';
    final pin = needsLocation ? _pin : null;
    final locationId = needsLocation ? _locationId : null;
    final workSchedules = _workSchedules.toList();
    final skillLabels = [
      for (final id in skillIds) _skillChoices[id]!,
      ..._customSkills,
    ];
    setState(() => _isLoading = true);

    try {
      final businesses =
          await ref.read(businessRepositoryProvider).getHiringBusinesses();
      if (!mounted) return;
      final selected = widget.businessId;
      final hiring = businesses
          .where((b) => b.canHire && (selected == null || b.id == selected))
          .toList();
      if (hiring.isEmpty) {
        throw 'A verified direct employer is required before you can post a job.';
      }
      final String? businessId;
      if (hiring.length == 1) {
        businessId = hiring.first.id;
      } else {
        businessId = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('Which business is posting?'),
            children: [
              for (final business in hiring)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, business.id),
                  child: Text(business.name),
                ),
            ],
          ),
        );
        if (!mounted || businessId == null) return;
      }

      final jobPost = JobPost(
        id: '',
        title: _titleController.text,
        openings: openings,
        description: _descriptionController.text,
        requiredSkills: skillLabels,
        salaryMin: double.tryParse(_salaryController.text),
        jobType: _selectedJobType,
        experience: _selectedExperience,
        location: locationText,
        isActive: true,
        employerId: '',
        isWorkModeApplicable: applicable,
        workModes: workModes,
        workSchedule: workSchedules.first,
        workSchedules: workSchedules,
        salaryPeriod: _salaryPeriod,
        lat: pin?.lat,
        lng: pin?.lng,
        sectorId: sectorId,
        positionId: positionId,
        drivingPreferences: drivingPreferences,
        qualificationId: qualificationId,
        qualificationRequired: qualificationId != null,
        skillIds: skillIds,
        locationId: locationId,
        addressText: needsLocation ? locationText : null,
      );

      await ref.read(hiringRepositoryProvider).postJob(jobPost, businessId: businessId);

      if (!mounted) return;
      showGxSnack(context, 'Job Posted Successfully', type: GxSnackType.success);
      Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        showGxSnack(context, 'Failed to post job: $e', type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _salaryLabel() {
    switch (_salaryPeriod) {
      case 'HOURLY':
        return 'Salary (₹/hour)';
      case 'DAILY':
        return 'Salary (₹/day)';
      case 'WEEKLY':
        return 'Salary (₹/week)';
      case 'PER_JOB':
        return 'Salary (₹/job)';
      default:
        return 'Salary (₹/month)';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final catalogue = ref.watch(hiringCatalogueSnapshotProvider);
    ref.listen(hiringCatalogueSnapshotProvider, (previous, next) {
      final data = next.asData?.value;
      if (!_isLoading && _position != null && data != null &&
          !identical(previous?.value, data)) {
        _selectPosition(_position);
      }
    });
    final qualifications =
        _activeOptions(catalogue.value?['qualifications'] as List?)
          ..remove('below-class-10');
    final staleQualification =
        _qualificationId != null && !qualifications.containsKey(_qualificationId);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Post a Job'),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Job Details',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              GxTextField(
                controller: _titleController,
                label: 'Job Title',
                prefixIcon: Icons.work,
                accent: GixbeeTheme.accentBlue,
                validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 16),
              Text('Position (catalogue)', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                'Search the same roles as Hire Employee — skills load from the master.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
              const SizedBox(height: 8),
              if (_position != null)
                Row(
                  children: [
                    Expanded(
                      child: Text('Selected: ${_position!.label}',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    IconButton(
                      tooltip: 'Clear position',
                      onPressed: () => _selectPosition(null),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              HiringPositionSearch(
                selectedId: _position?.id,
                selectedLabel: _position?.label,
                onPick: _selectPosition,
              ),
              if (_loadingSkills) const LinearProgressIndicator(),
              if (_positionError != null) ...[
                Text(_positionError!, style: TextStyle(color: theme.colorScheme.error)),
                TextButton(
                  onPressed: () => _selectPosition(_position),
                  child: const Text('Retry'),
                ),
              ],
              if (_sectors.length == 1)
                Text('Sector: ${_sectors.values.single}')
              else if (_sectors.length > 1)
                DropdownButtonFormField<String>(
                  key: ValueKey(_position!.id),
                  isExpanded: true,
                  initialValue: _sectorId,
                  decoration: const InputDecoration(
                    labelText: 'Sector',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final sector in _sectors.entries)
                      DropdownMenuItem(value: sector.key, child: Text(sector.value)),
                  ],
                  onChanged: (id) => setState(() => _sectorId = id),
                  validator: (id) => id == null ? 'Choose a sector for this position' : null,
                ),
              if (_drivingPreferencesEnabled) ...[
                const SizedBox(height: 16),
                DrivingPreferences(
                  employer: true,
                  value: _drivingPreferences,
                  onChanged: (next) => setState(() => _drivingPreferences = next),
                ),
              ],
              const SizedBox(height: 16),
              Text('Skills Required', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              if (_position == null)
                Text(
                  'Pick a position above to see catalogue skills.',
                  style: theme.textTheme.bodySmall,
                ),
              if (_sectors.isNotEmpty && _skillChoices.isEmpty)
                Text(
                  'No catalogue skills for this role — add custom skills below.',
                  style: theme.textTheme.bodySmall,
                ),
              Wrap(
                spacing: 8.0,
                runSpacing: 8.0,
                children: [
                  for (final skill in _skillChoices.entries)
                    FilterChip(
                      label: Text(skill.value),
                      selected: _skillIds.contains(skill.key),
                      onSelected: (selected) => setState(() {
                        selected ? _skillIds.add(skill.key) : _skillIds.remove(skill.key);
                      }),
                      selectedColor: GixbeeTheme.accentBlue.withValues(alpha: 0.18),
                      checkmarkColor: GixbeeTheme.accentBlue,
                    ),
                  for (final skill in _customSkills)
                    InputChip(
                      label: Text(skill),
                      onDeleted: () => setState(() => _customSkills.remove(skill)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _customSkillController,
                      decoration: const InputDecoration(
                        hintText: 'Add another skill',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onSubmitted: (_) => _addCustomSkill(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _addCustomSkill,
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              GxTextField(
                controller: _openingsController,
                label: 'Number of openings',
                prefixIcon: Icons.groups_outlined,
                accent: GixbeeTheme.accentBlue,
                keyboardType: TextInputType.number,
                validator: (value) {
                  final count = int.tryParse(value ?? '', radix: 10);
                  return count != null && count > 0 && count <= 2147483647
                      ? null
                      : 'Enter a valid number of openings (at least 1)';
                },
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: ValueKey(('qualification', staleQualification)),
                isExpanded: true,
                initialValue: staleQualification ? '' : _qualificationId ?? '',
                decoration: const InputDecoration(
                  labelText: 'Minimum qualification',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                      value: '', child: Text('No minimum qualification')),
                  for (final item in qualifications.entries)
                    DropdownMenuItem(value: item.key, child: Text(item.value)),
                ],
                onChanged: (id) =>
                    setState(() => _qualificationId = id == '' ? null : id),
                validator: (_) =>
                    staleQualification ? 'Choose a current qualification' : null,
              ),
              if (catalogue.hasError)
                TextButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry loading qualifications'),
                  onPressed: () => ref.invalidate(hiringCatalogueSnapshotProvider),
                ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _selectedExperience,
                decoration: const InputDecoration(
                  labelText: 'Experience Required',
                  border: OutlineInputBorder(),
                ),
                items: _experienceOptions
                    .map((exp) => DropdownMenuItem(value: exp, child: Text(exp)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedExperience = val);
                },
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _selectedJobType,
                decoration: const InputDecoration(
                  labelText: 'Job Type',
                  border: OutlineInputBorder(),
                ),
                items: _jobTypeOptions
                    .map((type) => DropdownMenuItem(value: type, child: Text(type)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedJobType = val);
                },
              ),
              const SizedBox(height: 16),
              if (_workModeApplicable) ...[
                HiringWorkModeCards.multiple(
                  employer: true,
                  selected: _workModes,
                  onSelect: (code) => setState(() =>
                      _workModes = toggleWorkMode(_workModes, code)),
                ),
                const SizedBox(height: 16),
              ],
              WorkScheduleChoices(
                employer: true,
                selected: _workSchedules,
                onSelect: (code) => setState(() =>
                    _workSchedules = toggleWorkSchedule(_workSchedules, code)),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _salaryPeriod,
                decoration: const InputDecoration(
                  labelText: 'Salary period',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'MONTHLY', child: Text('Monthly')),
                  DropdownMenuItem(value: 'DAILY', child: Text('Daily')),
                  DropdownMenuItem(value: 'WEEKLY', child: Text('Weekly')),
                  DropdownMenuItem(value: 'HOURLY', child: Text('Hourly')),
                  DropdownMenuItem(value: 'PER_JOB', child: Text('Per job')),
                ],
                onChanged: (val) {
                  if (val != null) setState(() => _salaryPeriod = val);
                },
              ),
              const SizedBox(height: 16),
              GxTextField(
                controller: _salaryController,
                label: _salaryLabel(),
                prefixIcon: Icons.currency_rupee,
                keyboardType: TextInputType.number,
                accent: GixbeeTheme.accentBlue,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return 'Required';
                  final amount = double.tryParse(value);
                  return amount != null && amount > 0 && amount <= 99999999
                      ? null
                      : 'Enter a valid payment amount';
                },
              ),
              const SizedBox(height: 16),
              Visibility(
                visible: _needsLocation,
                maintainState: true,
                child: AddressPlacePicker(
                  pin: _pin,
                  onPin: (pin) => setState(() {
                    _pin = pin;
                    _locationId = null;
                    _locationController.clear();
                  }),
                  onChanged: (place) => setState(() {
                    _locationId = place?.id;
                    _locationController.text = place == null ? '' :
                        (_pin?.address.trim().isNotEmpty == true ? _pin!.address : place.label);
                  }),
                ),
              ),
              const SizedBox(height: 16),
              GxTextField(
                controller: _descriptionController,
                label: 'Job Description',
                maxLines: 4,
                accent: GixbeeTheme.accentBlue,
                validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 32),
              GxButton(
                label: 'Post Job',
                onTap: _isLoading || _loadingSkills || _positionError != null || !_modesReady || _workSchedules.isEmpty
                    ? null
                    : _submitJob,
                loading: _isLoading,
                gradient: const [GixbeeTheme.accentBlue, Color(0xFF1D4ED8)],
                accent: GixbeeTheme.accentBlue,
                height: 50,
                fontSize: 16,
              )
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _openingsController.dispose();
    _salaryController.dispose();
    _locationController.dispose();
    _descriptionController.dispose();
    _customSkillController.dispose();
    super.dispose();
  }
}
