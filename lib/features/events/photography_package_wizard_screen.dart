import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'photography_editor_frame.dart';
import 'photography_owner_pricing.dart';

/// Photography owner's ten-step package wizard from the HTML reference.
/// Structured details are retained in catalogue JSON; customer selection and
/// final quote still use the existing Rust API and the base package price.
class PhotographyPackageWizardScreen extends StatefulWidget {
  const PhotographyPackageWizardScreen({
    super.key,
    this.package,
    this.onSave,
    this.section,
  }) : assert(
          section == null || (package != null && section >= 0 && section < 9),
        );
  final int? section;
  final Map<String, dynamic>? package;
  final Future<bool> Function(Map<String, dynamic> item)? onSave;

  @override
  State<PhotographyPackageWizardScreen> createState() =>
      _PhotographyPackageWizardScreenState();
}

class _PhotographyPackageWizardScreenState
    extends State<PhotographyPackageWizardScreen> {
  static const _ink = Color(0xFF164D2C);
  static const _steps = [
    'Package basics',
    'Select functions',
    'Ceremony type',
    'Coverage details',
    'Deliverables',
    'Special services & extras',
    'Delivery timeline',
    'Payment stages',
    'Customer requirements',
    'Review & publish',
  ];
  static const _sectionFields = [
    [
      'name',
      'description',
      'packageLevel',
      'listPrice',
      'discountPct',
      'price',
      'equipmentNote',
      'qualityNote',
    ],
    ['functions', 'functionCoverage'],
    ['ceremonies'],
    [
      'coverageNotes',
      'photographerTeam',
      'videographerTeam',
      'extraHourPrice',
      'functionCoverage',
    ],
    ['inclusions', 'includes', 'deliverableDetails', 'deliveryTimelines'],
    ['extras', 'extraPrices'],
    ['delivery', 'deliveryTimelines'],
    [
      'paymentSplit',
      'paymentStages',
      'cancelRules',
      'rescheduleRules',
      'policy',
    ],
    ['customerRequirements'],
  ];
  late final String _id = widget.package?['id'] ?? const Uuid().v4();
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _price = TextEditingController();
  final _discount = TextEditingController(text: '0');
  final _equipment = TextEditingController();
  final _quality = TextEditingController();
  final _functionDurations = <String, TextEditingController>{};
  final _functionSides = <String, String>{};
  final _deliveryDays = <String, TextEditingController>{};
  final _deliverableQty = <String, TextEditingController>{};
  final _deliverableFormat = <String, String>{};
  bool _discountEnabled = false;
  bool _saving = false;
  String? _saveError;
  final _coverage = TextEditingController();
  final _photoTeam = TextEditingController();
  final _videoTeam = TextEditingController();
  final _extraHour = TextEditingController();
  final _deliverables = TextEditingController();
  final _delivery = TextEditingController();
  final _requirements = TextEditingController();
  final _policy = TextEditingController();
  final _functions = <String>{};
  final _ceremonies = <String>{};
  final _inclusions = <String>{};
  final _extras = <String>{};
  final _extraPrices = <String, TextEditingController>{};
  static const _policyRanges = [
    '30 days or more',
    '15–29 days',
    '7–14 days',
    '1–6 days',
    'Less than 1 day',
  ];
  final _cancelLabels = <String>[];
  final _rescheduleLabels = <String>[];
  final _cancelRates = <TextEditingController>[];
  final _rescheduleRates = <TextEditingController>[];
  final _stageNames = <TextEditingController>[];
  final _stageValues = <TextEditingController>[];
  int _step = 0;
  bool _active = true;
  String _level = 'Standard';

  @override
  void initState() {
    super.initState();
    _step = widget.section ?? 0;
    final item = widget.package ?? {};
    _name.text = item['name']?.toString() ?? '';
    _description.text = item['description']?.toString() ?? '';
    _price.text = (item['listPrice'] ?? item['price'])?.toString() ?? '';
    _discount.text = (item['discountPct'] ?? 0).toString();
    _discountEnabled = (item['discountPct'] as num? ?? 0) > 0;
    _equipment.text = item['equipmentNote']?.toString() ?? '';
    _quality.text = item['qualityNote']?.toString() ?? '';
    _coverage.text = item['coverageNotes']?.toString() ?? '';
    _photoTeam.text = item['photographerTeam']?.toString() ?? '';
    _videoTeam.text = item['videographerTeam']?.toString() ?? '';
    _extraHour.text = item['extraHourPrice']?.toString() ?? '';
    _deliverables.text = item['includes']?.toString() ?? '';
    _delivery.text = item['delivery']?.toString() ?? '';
    _requirements.text = item['customerRequirements']?.toString() ?? '';
    _policy.text = item['policy']?.toString() ?? '';
    _level = item['packageLevel']?.toString() ?? 'Standard';
    if (!const ['Basic', 'Standard', 'Premium'].contains(_level)) {
      _level = 'Standard';
    }
    _active = item['active'] != false;
    _functions.addAll(
      (item['functions'] as List? ?? const []).whereType<String>(),
    );
    _ceremonies.addAll(
      (item['ceremonies'] as List? ?? const []).whereType<String>(),
    );
    _inclusions.addAll(
      (item['inclusions'] as List? ?? const []).whereType<String>(),
    );
    _extras.addAll((item['extras'] as List? ?? const []).whereType<String>());
    final prices = item['extraPrices'] as Map? ?? {};
    for (final name in _extras) {
      _extraPrices[name] = TextEditingController(
        text: (prices[name] ?? 0).toString(),
      );
    }
    final cancels =
        (item['cancelRules'] as List? ?? const []).whereType<Map>().toList();
    final reschedules = (item['rescheduleRules'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    for (var i = 0; i < _policyRanges.length; i++) {
      _cancelLabels.add(
        i < cancels.length
            ? cancels[i]['label'] ?? _policyRanges[i]
            : _policyRanges[i],
      );
      _rescheduleLabels.add(
        i < reschedules.length
            ? reschedules[i]['label'] ?? _policyRanges[i]
            : _policyRanges[i],
      );
      _cancelRates.add(
        TextEditingController(
          text: (i < cancels.length
                  ? cancels[i]['deductionPercent']
                  : [10, 25, 50, 75, 100][i])
              .toString(),
        ),
      );
      _rescheduleRates.add(
        TextEditingController(
          text: (i < reschedules.length
                  ? reschedules[i]['deductionPercent']
                  : [0, 10, 25, 50, 100][i])
              .toString(),
        ),
      );
    }
    final coverage = item['functionCoverage'] as Map? ?? {};
    for (final entry in coverage.entries) {
      if (entry.value is! Map) continue;
      final value = entry.value as Map;
      _functionDurations[entry.key.toString()] = TextEditingController(
        text: value['duration']?.toString() ?? '',
      );
      _functionSides[entry.key.toString()] =
          value['side']?.toString() ?? 'Both';
    }
    final details = item['deliverableDetails'] as Map? ?? {};
    final deadlines = item['deliveryTimelines'] as Map? ?? {};
    for (final name in _inclusions) {
      final d = details[name] as Map? ?? {};
      _deliverableQty[name] = TextEditingController(
        text: (d['quantity'] ?? 1).toString(),
      );
      _deliverableFormat[name] = d['format']?.toString() ?? 'JPG';
      final timeline = deadlines[name] as Map? ?? {};
      _deliveryDays[name] = TextEditingController(
        text: timeline['days']?.toString() ?? '15',
      );
    }
    final stages =
        (item['paymentSplit'] as List? ?? const []).whereType<Map>().toList();
    if (stages.isEmpty) {
      _addStage('Booking advance', '30');
      _addStage('Event day', '40');
      _addStage('Before album printing', '20');
      _addStage('Final payment', '10');
    } else {
      for (final stage in stages) {
        _addStage(
          stage['label']?.toString() ?? '',
          stage['percent']?.toString() ?? '',
        );
      }
    }
  }

  void _addStage(String name, String pct) {
    _stageNames.add(TextEditingController(text: name));
    _stageValues.add(TextEditingController(text: pct));
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _description,
      _price,
      _discount,
      _equipment,
      _quality,
      ..._functionDurations.values,
      ..._extraPrices.values,
      ..._cancelRates,
      ..._rescheduleRates,
      ..._deliverableQty.values,
      ..._deliveryDays.values,
      _coverage,
      _photoTeam,
      _videoTeam,
      _extraHour,
      _deliverables,
      _delivery,
      _requirements,
      _policy,
      ..._stageNames,
      ..._stageValues,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  int? get _offerPrice => PhotographyOwnerPrice.discounted(
        int.tryParse(_price.text.trim()) ?? 0,
        _discountEnabled ? (int.tryParse(_discount.text.trim()) ?? -1) : 0,
      );

  void _warn(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  bool get _needsCeremony => _functions.any(
        const {
          'Wedding',
          'Wedding & Reception',
          'Reception',
          'Engagement',
        }.contains,
      );

  bool _validStep() {
    switch (_step) {
      case 0:
        if (_name.text.trim().isEmpty ||
            _name.text.trim().length > 150 ||
            (int.tryParse(_price.text) ?? 0) < 1 ||
            (int.tryParse(_price.text) ?? 0) > 10000000 ||
            (_offerPrice ?? 0) < 1) {
          _warn('Enter a package name and valid price and discount.');
          return false;
        }
        return _description.text.trim().length <= 3000;
      case 1:
        if (_functions.isEmpty) {
          _warn('Select at least one function.');
          return false;
        }
        return true;
      case 2:
        if (_needsCeremony && _ceremonies.isEmpty) {
          _warn('Select at least one ceremony type.');
          return false;
        }
        return true;
      case 3:
        final extra = int.tryParse(_extraHour.text.trim());
        if (_extraHour.text.trim().isNotEmpty &&
            (extra == null || extra < 0 || extra > 10000000)) {
          _warn('Enter a valid extra hour charge.');
          return false;
        }
        return true;
      case 4:
      case 6:
        if (_step == 4 && _inclusions.isEmpty) {
          _warn('Select at least one deliverable.');
          return false;
        }
        for (final name in _inclusions) {
          final value = int.tryParse(_deliveryDays[name]?.text ?? '15');
          final qty = int.tryParse(_deliverableQty[name]?.text ?? '1');
          if (value == null ||
              value < 0 ||
              value > 730 ||
              qty == null ||
              qty < 1 ||
              qty > 100000) {
            _warn('Check deliverable quantity and delivery days.');
            return false;
          }
        }
        return true;
      case 5:
        for (final name in _extras) {
          final p = int.tryParse(_extraPrices[name]?.text ?? '0');
          if (p == null || p < 0 || p > 10000000) {
            _warn('Enter a valid extra service price.');
            return false;
          }
        }
        return true;
      case 7:
        if (_stageNames.isEmpty ||
            _stageNames.length > 6 ||
            _stageNames.any((c) => c.text.trim().isEmpty) ||
            _stageNames
                    .map((c) => c.text.trim().toLowerCase())
                    .toSet()
                    .length !=
                _stageNames.length) {
          _warn('Use a different name for each payment stage.');
          return false;
        }
        final numbers = _stageValues.map((v) => int.tryParse(v.text)).toList();
        if (numbers.any((v) => v == null || v < 1 || v > 100) ||
            numbers.fold<int>(0, (sum, v) => sum + (v ?? 0)) != 100) {
          _warn('Payment stage percentages must total exactly 100%.');
          return false;
        }
        if ([..._cancelRates, ..._rescheduleRates].any((c) {
          final pct = int.tryParse(c.text.trim());
          return pct == null || pct < 0 || pct > 100;
        })) {
          _warn('Policy deduction percentages must be 0–100%.');
          return false;
        }
        return true;
      default:
        return true;
    }
  }

  void _advance() {
    if (!_validStep()) return;
    if (_step < _steps.length - 1) {
      setState(() => _step++);
    } else {
      _save();
    }
  }

  Future<void> _save({bool draft = false}) async {
    if (_saving) return;
    // Do not close the wizard until the canonical Rust catalogue write succeeds.
    final oldStep = _step;
    for (final step in widget.section == null
        ? [0, 1, 2, 3, 4, 5, 6, 7]
        : [widget.section!]) {
      _step = step;
      if (!_validStep()) {
        setState(() => _step = step);
        return;
      }
    }
    _step = oldStep;
    final payment = [
      for (var i = 0; i < _stageNames.length; i++)
        {
          'label': _stageNames[i].text.trim(),
          'percent': int.tryParse(_stageValues[i].text.trim()),
        },
    ];
    final fields = <String, dynamic>{
      ...?widget.package,
      'id': _id,
      'kind': 'PACKAGE',
      'active': !draft && _active,
      'ownerStatus': !draft && _active ? 'active' : 'draft',
      'name': _name.text.trim(),
      'category': 'Wedding & related functions',
      'description': _description.text.trim(),
      'listPrice': int.tryParse(_price.text.trim()),
      'discountPct': _discountEnabled ? int.tryParse(_discount.text.trim()) : 0,
      'price': _offerPrice,
      'equipmentNote': _equipment.text.trim(),
      'qualityNote': _quality.text.trim(),
      'packageLevel': _level,
      'functions': _functions.toList()..sort(),
      'ceremonies': _ceremonies.toList()..sort(),
      'coverageNotes': _coverage.text.trim(),
      'photographerTeam': _photoTeam.text.trim(),
      'videographerTeam': _videoTeam.text.trim(),
      'extraHourPrice': int.tryParse(_extraHour.text.trim()) ?? 0,
      'functionCoverage': {
        for (final name in _functions)
          name: {
            'duration': _functionDurations[name]?.text.trim() ?? '',
            'side': _functionSides[name] ?? 'Both',
          },
      },
      'inclusions': _inclusions.toList()..sort(),
      'includes': _deliverables.text.trim().isNotEmpty
          ? _deliverables.text.trim()
          : _inclusions.join(', '),
      'deliverableDetails': {
        for (final name in _inclusions)
          name: {
            'quantity': int.tryParse(_deliverableQty[name]?.text ?? '') ?? 1,
            'format': _deliverableFormat[name] ?? 'JPG',
          },
      },
      'deliveryTimelines': {
        for (final name in _inclusions)
          name: {'days': int.tryParse(_deliveryDays[name]?.text ?? '') ?? 15},
      },
      'extras': _extras.toList()..sort(),
      'extraPrices': {
        for (final name in _extras)
          name: int.tryParse(_extraPrices[name]?.text ?? '') ?? 0,
      },
      'cancelRules': [
        for (var i = 0; i < _policyRanges.length; i++)
          {
            'label': _cancelLabels[i],
            'deductionPercent': int.tryParse(_cancelRates[i].text),
          },
      ],
      'rescheduleRules': [
        for (var i = 0; i < _policyRanges.length; i++)
          {
            'label': _rescheduleLabels[i],
            'deductionPercent': int.tryParse(_rescheduleRates[i].text),
          },
      ],
      'delivery': _delivery.text.trim(),
      'paymentSplit': payment,
      'paymentStages':
          payment.map((s) => '${s['label']}: ${s['percent']}%').join(' | '),
      'policy': _policy.text.trim(),
      'customerRequirements': _requirements.text.trim(),
    };
    // A section edit must not replace unedited metadata or publish a hidden offering.
    final item = widget.section == null
        ? fields
        : <String, dynamic>{
            ...widget.package!,
            for (final key in _sectionFields[widget.section!]) key: fields[key],
          };
    final validation =
        widget.section == null ? PhotographyOwnerPrice.validate(item) : null;
    if (validation != null) {
      _warn(validation);
      return;
    }
    if (widget.onSave == null) {
      Navigator.pop(context, item);
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final saved = await widget.onSave!(item);
      if (!mounted) return;
      if (saved) {
        Navigator.pop(context);
      } else {
        setState(
          () => _saveError =
              'Package could not be saved. Check the catalogue and retry.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _saveError =
              'Unable to save. Your changes are still here. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _text(
    String label,
    TextEditingController ctrl, {
    int lines = 1,
    TextInputType? keyboardType,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: TextField(
          controller: ctrl,
          onChanged: (_) => setState(() {}),
          maxLength: lines == 1 ? 150 : 1000,
          maxLines: lines,
          keyboardType: keyboardType,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            alignLabelWithHint: lines > 1,
          ),
        ),
      );

  Future<void> _custom(
    String label,
    Iterable<String> choices,
    Set<String> selected,
  ) async {
    var value = '';
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Add $label'),
        content: TextField(
          autofocus: true,
          maxLength: 50,
          decoration: const InputDecoration(labelText: 'Name'),
          onChanged: (text) => value = text.trim(),
          onSubmitted: (text) => Navigator.pop(dialog, text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, value),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (!mounted || result == null || result.isEmpty) return;
    final existing = {
      ...choices,
      ...selected,
    }.where((e) => e.toLowerCase() == result.toLowerCase()).firstOrNull;
    setState(() => selected.add(existing ?? result));
  }

  Widget _picks(
    String title,
    Iterable<String> names,
    Set<String> selected, {
    String? custom,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: _ink,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final name in {...names, ...selected})
                FilterChip(
                  label: Text(name),
                  selected: selected.contains(name),
                  onSelected: selected.length >= 20 && !selected.contains(name)
                      ? null
                      : (v) => setState(() {
                            if (v) {
                              selected.add(name);
                            } else {
                              selected.remove(name);
                            }
                          }),
                ),
            ],
          ),
          if (custom != null && selected.length < 20)
            TextButton.icon(
              onPressed: () => _custom(custom, names, selected),
              icon: const Icon(Icons.add),
              label: Text('Add $custom'),
            ),
          const SizedBox(height: 16),
        ],
      );

  Widget _stepBody() {
    switch (_step) {
      case 0:
        return Column(
          children: [
            _text('Package name *', _name),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Package level',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final level in const ['Basic', 'Standard', 'Premium'])
                  ChoiceChip(
                    label: Text(level),
                    showCheckmark: false,
                    selected: _level == level,
                    onSelected: (_) => setState(() => _level = level),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _text(
              'Package price including GST (₹) *',
              _price,
              keyboardType: TextInputType.number,
            ),
            SwitchListTile(
              title: const Text('Offer a discount?'),
              value: _discountEnabled,
              onChanged: (v) => setState(() => _discountEnabled = v),
            ),
            if (_discountEnabled)
              _text(
                'Discount % (1–90)',
                _discount,
                keyboardType: TextInputType.number,
              ),
            Card(
              color: const Color(0xFFECFDF3),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Customer will see: ₹${_offerPrice ?? 0}'
                  '${_discountEnabled ? ' (was ₹${_price.text})' : ''}',
                  style: const TextStyle(
                    color: _ink,
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            _text('Short description (optional)', _description, lines: 3),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Customer showcase (optional)'),
              children: [
                _text('Equipment & gear', _equipment, lines: 3),
                _text('Quality & editing notes', _quality, lines: 3),
              ],
            ),
          ],
        );
      case 1:
        return _picks(
          'Wedding functions covered',
          const [
            'Wedding & Reception',
            'Reception',
            'Wedding Eve',
            'Engagement',
            'Pre-Wedding Shoot',
            'Post-Wedding Shoot',
            'Save-the-Date Shoot',
          ],
          _functions,
          custom: 'function',
        );
      case 2:
        if (!_needsCeremony && _ceremonies.isEmpty) {
          return const Text(
            'No ceremony type is needed for these functions. Continue to coverage.',
          );
        }
        return _picks(
          'Ceremony types',
          const ['Christian', 'Hindu', 'Muslim', 'Sikh', 'Jain', 'Buddhist'],
          _ceremonies,
          custom: 'ceremony type',
        );
      case 3:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Coverage for each selected function',
              style: TextStyle(color: _ink, fontWeight: FontWeight.w800),
            ),
            for (final name in _functions.toList()..sort())
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      _text(
                        'Duration (e.g. 6 hours)',
                        _functionDurations.putIfAbsent(
                          name,
                          () => TextEditingController(),
                        ),
                      ),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _functionSides[name] ?? 'Both',
                        decoration: const InputDecoration(
                          labelText: 'Coverage side',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'Both',
                            child: Text('Both sides'),
                          ),
                          DropdownMenuItem(
                            value: 'Bride',
                            child: Text('Bride side'),
                          ),
                          DropdownMenuItem(
                            value: 'Groom',
                            child: Text('Groom side'),
                          ),
                        ],
                        onChanged: (v) =>
                            setState(() => _functionSides[name] = v ?? 'Both'),
                      ),
                    ],
                  ),
                ),
              ),
            _text('Additional coverage notes', _coverage, lines: 4),
            _text('Photography crew', _photoTeam),
            _text('Videography crew', _videoTeam),
            _text(
              'Additional hour price (₹, optional)',
              _extraHour,
              keyboardType: TextInputType.number,
            ),
          ],
        );
      case 4:
        return Column(
          children: [
            _picks(
              'Included deliverables',
              const [
                'Edited Photos',
                'Candid Photography',
                'Traditional Photography',
                'Cinematic Video',
                'Highlights Reel',
                'Online Gallery',
                'Physical Album',
                'Parent Albums',
                'Prints',
                'Raw Files',
              ],
              _inclusions,
              custom: 'deliverable',
            ),
            const Text(
              'Deliverable quantity and format',
              style: TextStyle(color: _ink, fontWeight: FontWeight.w800),
            ),
            for (final name in _inclusions.toList()..sort())
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    children: [
                      Text(
                        name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      _text(
                        'Quantity',
                        _deliverableQty.putIfAbsent(
                          name,
                          () => TextEditingController(text: '1'),
                        ),
                        keyboardType: TextInputType.number,
                      ),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: const [
                          'JPG',
                          'PNG',
                          'MP4',
                          'PDF',
                          'RAW',
                          'Print',
                          'Other',
                        ].contains(_deliverableFormat[name])
                            ? _deliverableFormat[name]
                            : 'JPG',
                        decoration: const InputDecoration(labelText: 'Format'),
                        items: [
                          for (final name in const [
                            'JPG',
                            'PNG',
                            'MP4',
                            'PDF',
                            'RAW',
                            'Print',
                            'Other',
                          ])
                            DropdownMenuItem(value: name, child: Text(name)),
                        ],
                        onChanged: (v) => setState(
                          () => _deliverableFormat[name] = v ?? 'JPG',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            _text(
              'Additional album, print and delivery details',
              _deliverables,
              lines: 4,
            ),
          ],
        );
      case 5:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _picks(
              'Optional services (priced separately by vendor quote)',
              const [
                'Drone / Helicam',
                'Live Streaming',
                'Extra Photographer',
                'Extra Videographer',
                'Photo Booth',
                'Extra Hour',
              ],
              _extras,
              custom: 'extra',
            ),
            for (final name in _extras.toList()..sort())
              _text(
                '$name — add-on price (₹)',
                _extraPrices.putIfAbsent(
                  name,
                  () => TextEditingController(text: '0'),
                ),
                keyboardType: TextInputType.number,
              ),
            const Text(
              'Extras are optional, priced separately and not included in the base package.',
              style: TextStyle(color: Colors.blueGrey),
            ),
          ],
        );
      case 6:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Set timelines for included deliverables',
              style: TextStyle(color: _ink, fontWeight: FontWeight.w800),
            ),
            for (final name in _inclusions.toList()..sort())
              _text(
                '$name — delivery within (days)',
                _deliveryDays.putIfAbsent(
                  name,
                  () => TextEditingController(text: '15'),
                ),
                keyboardType: TextInputType.number,
              ),
            _text('Other delivery details', _delivery, lines: 4),
          ],
        );
      case 7:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Payment split (%)',
              style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < _stageNames.length; i++)
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: _text('Stage ${i + 1}', _stageNames[i]),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _text(
                      '%',
                      _stageValues[i],
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: _stageNames.length >= 6
                      ? null
                      : () => setState(() => _addStage('Final payment', '0')),
                  icon: const Icon(Icons.add),
                  label: const Text('Add stage'),
                ),
                if (_stageNames.length > 1)
                  TextButton(
                    onPressed: () => setState(() {
                      final name = _stageNames.removeLast();
                      final pct = _stageValues.removeLast();
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        name.dispose();
                        pct.dispose();
                      });
                    }),
                    child: const Text('Remove last'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Cancellation deductions by notice period (%)',
              style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
            ),
            for (var i = 0; i < _policyRanges.length; i++)
              _text(
                _cancelLabels[i],
                _cancelRates[i],
                keyboardType: TextInputType.number,
              ),
            const Text(
              'Rescheduling deductions by notice period (%)',
              style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
            ),
            for (var i = 0; i < _policyRanges.length; i++)
              _text(
                _rescheduleLabels[i],
                _rescheduleRates[i],
                keyboardType: TextInputType.number,
              ),
            _text(
              'Additional cancellation/rescheduling policy',
              _policy,
              lines: 4,
            ),
          ],
        );
      case 8:
        return Column(
          children: [
            _text(
              'Customer requirements and instructions',
              _requirements,
              lines: 5,
            ),
            const Text('Tell customers what to provide before the shoot.'),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _name.text.trim(),
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 20,
                color: _ink,
              ),
            ),
            Text('$_level · ${eventMoneyShort()}'),
            const SizedBox(height: 12),
            Text('Functions: ${_functions.join(', ')}'),
            Text('Ceremonies: ${_ceremonies.join(', ')}'),
            Text('Included: ${_inclusions.join(', ')}'),
            Text('Extras: ${_extras.join(', ')}'),
            Text('Deliverables: ${_deliverables.text}'),
            Text('Delivery: ${_delivery.text}'),
            const SizedBox(height: 12),
            SwitchListTile(
              title: const Text('Visible to customers'),
              subtitle: const Text('Turn off to save a private draft.'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
            const Text(
              'Confirm your package details and price before publishing.',
              style: TextStyle(color: Colors.blueGrey),
            ),
          ],
        );
    }
  }

  String eventMoneyShort() {
    final value = int.tryParse(_price.text.trim()) ?? 0;
    return '₹${_offerPrice ?? value}';
  }

  @override
  Widget build(BuildContext context) => PhotographyEditorFrame(
        package: true,
        step: _step,
        steps: _steps,
        focused: widget.section != null,
        saving: _saving,
        saveError: _saveError,
        body: _stepBody(),
        previous: () => setState(() {
          _step--;
          _saveError = null;
        }),
        next: widget.section == null ? _advance : () => _save(),
        draft: () => _save(draft: true),
      );
}
