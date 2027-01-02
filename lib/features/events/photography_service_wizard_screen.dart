import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'photography_editor_frame.dart';
import 'photography_owner_pricing.dart';

/// Eight-step individual photography service setup, following the uploaded
/// Photography Owner reference. Uses the existing Rust catalogue ITEM contract.
class PhotographyServiceWizardScreen extends StatefulWidget {
  const PhotographyServiceWizardScreen({
    super.key,
    this.service,
    this.onSave,
    this.section,
    this.otherCategories = const {},
  }) : assert(
          section == null || (service != null && section >= 0 && section < 8),
        );
  final int? section;
  final Set<String> otherCategories;
  final Map<String, dynamic>? service;
  final Future<bool> Function(Map<String, dynamic> item)? onSave;

  @override
  State<PhotographyServiceWizardScreen> createState() =>
      _PhotographyServiceWizardScreenState();
}

class _PhotographyServiceWizardScreenState
    extends State<PhotographyServiceWizardScreen> {
  static const _ink = Color(0xFF164D2C);
  static const _steps = [
    'Select service category',
    'Service basics',
    'Pricing',
    'Duration & coverage',
    "What's included",
    'Optional extras',
    'Delivery',
    'Policies, requirements & review',
  ];
  static const _sectionFields = [
    ['category'],
    ['name', 'description'],
    ['listPrice', 'discountPct', 'price'],
    ['duration', 'coverageNotes', 'team', 'extraHourPrice'],
    ['includes', 'inclusions', 'deliverableDetails', 'deliveryTimelines'],
    ['extras', 'extrasNotes', 'extraPrices'],
    ['delivery', 'deliveryTimelines'],
    ['policy', 'customerRequirements', 'paymentStages'],
  ];
  late final String _id = widget.service?['id'] ?? const Uuid().v4();
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _price = TextEditingController();
  final _discount = TextEditingController(text: '0');
  final _extraHour = TextEditingController();
  final _deliverableQty = <String, TextEditingController>{};
  final _deliveryDays = <String, TextEditingController>{};
  final _deliverables = <String>{};
  final _selectedExtras = <String>{};
  final _extraPrices = <String, TextEditingController>{};
  bool _discountEnabled = false;
  bool _saving = false;
  String? _saveError;
  final _duration = TextEditingController();
  final _coverage = TextEditingController();
  final _team = TextEditingController();
  final _includes = TextEditingController();
  final _extras = TextEditingController();
  final _delivery = TextEditingController();
  final _payment = TextEditingController();
  final _policy = TextEditingController();
  final _requirements = TextEditingController();
  static const _categories = [
    'Portrait Photography',
    'Baby & Kids',
    'Maternity',
    'Newborn',
    'Couple',
    'Funeral / Memorial',
    'Product',
    'Corporate',
    'Real Estate',
    'Event / Get-togethers',
    'Fashion & Portfolio',
    'Food',
    'Commercial',
    'Drone / Helicam',
    'Reel & Short Video',
    'Photo & Video Production',
  ];
  late String _category;
  String _query = '';
  bool _allCategories = false;
  bool _active = true;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    _step = widget.section ?? 0;
    final item = widget.service ?? {};
    _name.text = item['name']?.toString() ?? '';
    _description.text = item['description']?.toString() ?? '';
    _price.text = (item['listPrice'] ?? item['price'])?.toString() ?? '';
    _discount.text = (item['discountPct'] ?? 0).toString();
    _discountEnabled = (item['discountPct'] as num? ?? 0) > 0;
    _extraHour.text = (item['extraHourPrice'] ?? '').toString();
    _deliverables.addAll(
      (item['inclusions'] as List? ?? const []).whereType<String>(),
    );
    _selectedExtras.addAll(
      (item['extras'] as List? ?? const []).whereType<String>(),
    );
    final prices = item['extraPrices'] as Map? ?? {};
    for (final name in _selectedExtras) {
      _extraPrices[name] = TextEditingController(
        text: (prices[name] ?? 0).toString(),
      );
    }
    final details = item['deliverableDetails'] as Map? ?? {};
    final timelines = item['deliveryTimelines'] as Map? ?? {};
    for (final name in _deliverables) {
      final detail = details[name] as Map? ?? {};
      final time = timelines[name] as Map? ?? {};
      _deliverableQty[name] = TextEditingController(
        text: (detail['quantity'] ?? 1).toString(),
      );
      _deliveryDays[name] = TextEditingController(
        text: (time['days'] ?? 5).toString(),
      );
    }
    _duration.text = item['duration']?.toString() ?? '';
    _coverage.text = item['coverageNotes']?.toString() ?? '';
    _team.text = item['team']?.toString() ?? '';
    _includes.text = item['includes']?.toString() ?? '';
    _extras.text = item['extrasNotes']?.toString() ?? '';
    _delivery.text = item['delivery']?.toString() ?? '';
    _payment.text = item['paymentStages']?.toString() ?? '';
    _policy.text = item['policy']?.toString() ?? '';
    _requirements.text = item['customerRequirements']?.toString() ?? '';
    _category = item['category']?.toString() ??
        _categories
            .where((c) => !widget.otherCategories.contains(c))
            .firstOrNull ??
        '';
    _active = item['active'] != false;
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _description,
      _price,
      _discount,
      _extraHour,
      ..._deliverableQty.values,
      ..._extraPrices.values,
      ..._deliveryDays.values,
      _duration,
      _coverage,
      _team,
      _includes,
      _extras,
      _delivery,
      _payment,
      _policy,
      _requirements,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    int lines = 1,
    TextInputType? input,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: ctrl,
          onChanged: (_) => setState(() {}),
          maxLength: lines == 1 ? 150 : 1000,
          keyboardType: input,
          maxLines: lines,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            alignLabelWithHint: lines > 1,
          ),
        ),
      );

  int? get _offerPrice => PhotographyOwnerPrice.discounted(
        int.tryParse(_price.text.trim()) ?? 0,
        _discountEnabled ? (int.tryParse(_discount.text.trim()) ?? -1) : 0,
      );

  void _error(String message) => ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));

  void _next() {
    if (_step == 1 &&
        (_name.text.trim().isEmpty || _name.text.trim().length > 150)) {
      _error('Enter the service name.');
      return;
    }
    if (_step == 2 &&
        ((int.tryParse(_price.text) ?? 0) < 1 ||
            (int.tryParse(_price.text) ?? 0) > 10000000 ||
            (_offerPrice ?? 0) < 1)) {
      _error('Enter a price between ₹1 and ₹1,00,00,000.');
      return;
    }
    if (!_validStep()) return;
    if (_step == 7) {
      _save();
      return;
    }
    setState(() => _step++);
  }

  bool _validStep() {
    if (_step == 0 && _category.isEmpty) {
      _error(
        'All categories have been added. Edit an existing service instead.',
      );
      return false;
    }
    if (_step == 3) {
      final amount = int.tryParse(_extraHour.text.trim());
      if (_extraHour.text.trim().isNotEmpty &&
          (amount == null || amount < 0 || amount > 10000000)) {
        _error('Enter a valid extra hour charge.');
        return false;
      }
    }
    if (_step == 4 || _step == 6) {
      for (final name in _deliverables) {
        final qty = int.tryParse(_deliverableQty[name]?.text ?? '1');
        final days = int.tryParse(_deliveryDays[name]?.text ?? '5');
        if (qty == null ||
            qty < 1 ||
            qty > 100000 ||
            days == null ||
            days < 0 ||
            days > 730) {
          _error('Check the quantity and delivery days for $name.');
          return false;
        }
      }
    }
    if (_step == 5) {
      for (final name in _selectedExtras) {
        final amount = int.tryParse(_extraPrices[name]?.text ?? '');
        if (amount == null || amount < 0 || amount > 10000000) {
          _error('Check the optional extra price for $name.');
          return false;
        }
      }
    }
    return true;
  }

  Future<void> _save({bool draft = false}) async {
    if (_saving || !_validStep()) return;
    if ((widget.section == null || _step == 1) &&
        (_name.text.trim().isEmpty || _name.text.trim().length > 150)) {
      _error('Enter the service name.');
      return;
    }
    if ((widget.section == null || _step == 2) && (_offerPrice ?? 0) < 1) {
      _error('Enter a valid price and discount.');
      return;
    }
    final fields = <String, dynamic>{
      ...?widget.service,
      'id': _id,
      'kind': 'ITEM',
      'active': !draft && _active,
      'ownerStatus': !draft && _active ? 'active' : 'draft',
      'category': _category,
      'name': _name.text.trim(),
      'description': _description.text.trim(),
      'listPrice': int.tryParse(_price.text.trim()),
      'discountPct': _discountEnabled ? int.tryParse(_discount.text.trim()) : 0,
      'price': _offerPrice,
      'duration': _duration.text.trim(),
      'extraHourPrice': int.tryParse(_extraHour.text.trim()) ?? 0,
      'coverageNotes': _coverage.text.trim(),
      'team': _team.text.trim(),
      'includes': _includes.text.trim(),
      'inclusions': _deliverables.toList()..sort(),
      'deliverableDetails': {
        for (final name in _deliverables)
          name: {
            'quantity': int.tryParse(_deliverableQty[name]?.text ?? '') ?? 1,
          },
      },
      'deliveryTimelines': {
        for (final name in _deliverables)
          name: {'days': int.tryParse(_deliveryDays[name]?.text ?? '') ?? 5},
      },
      'extrasNotes': _extras.text.trim(),
      'extras': _selectedExtras.toList()..sort(),
      'extraPrices': {
        for (final name in _selectedExtras)
          name: int.tryParse(_extraPrices[name]!.text.trim()),
      },
      'delivery': _delivery.text.trim(),
      'policy': _policy.text.trim(),
      'customerRequirements': _requirements.text.trim(),
      'paymentStages': _payment.text.trim(),
    };
    // A section edit must not replace unedited metadata or publish a hidden offering.
    final item = widget.section == null
        ? fields
        : <String, dynamic>{
            ...widget.service!,
            for (final key in _sectionFields[widget.section!]) key: fields[key],
          };
    final issue =
        widget.section == null ? PhotographyOwnerPrice.validate(item) : null;
    if (issue != null) {
      _error(issue);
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
          () =>
              _saveError = 'Service not saved. Check the catalogue and retry.',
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

  Widget _stepWidget() {
    switch (_step) {
      case 0:
        final showAll = _allCategories || _query.isNotEmpty;
        final visible = {
          ..._categories.take(showAll ? _categories.length : 10),
          if (_category.isNotEmpty) _category,
        }.where((c) => c.toLowerCase().contains(_query));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              initialValue: _query,
              decoration: const InputDecoration(
                hintText: 'Search categories',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) =>
                  setState(() => _query = value.toLowerCase().trim()),
            ),
            const SizedBox(height: 12),
            if (visible.isEmpty)
              const Text('No matching category. Try a different name.'),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final type in visible)
                  ChoiceChip(
                    label: Text(
                      widget.otherCategories.contains(type) && type != _category
                          ? '$type · Already added'
                          : type,
                    ),
                    selected: _category == type,
                    onSelected: widget.otherCategories.contains(type) &&
                            type != _category
                        ? null
                        : (_) => setState(() => _category = type),
                  ),
              ],
            ),
            if (_query.isEmpty)
              TextButton(
                onPressed: () =>
                    setState(() => _allCategories = !_allCategories),
                child: Text(
                  _allCategories
                      ? 'Show fewer categories'
                      : 'Show more categories',
                ),
              ),
          ],
        );
      case 1:
        return Column(
          children: [
            _field(_name, 'Service name *'),
            _field(_description, 'Describe this service', lines: 4),
          ],
        );
      case 2:
        return Column(
          children: [
            _field(
              _price,
              'Service price incl. GST (₹) *',
              input: TextInputType.number,
            ),
            SwitchListTile(
              title: const Text('Offer a discount?'),
              value: _discountEnabled,
              onChanged: (v) => setState(() => _discountEnabled = v),
            ),
            if (_discountEnabled)
              _field(
                _discount,
                'Discount % (1–90)',
                input: TextInputType.number,
              ),
            Card(
              color: const Color(0xFFECFDF3),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Customer will see ₹${_offerPrice ?? 0}',
                  style: const TextStyle(
                    color: _ink,
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                  ),
                ),
              ),
            ),
            const Text(
              'Optional additions are priced separately in the vendor quote.',
            ),
          ],
        );
      case 3:
        return Column(
          children: [
            _field(_duration, 'Included duration (e.g. 4 Hours)'),
            _field(_coverage, 'Location, coverage and extra time', lines: 4),
            _field(_team, 'Team & equipment included', lines: 3),
            _field(
              _extraHour,
              'Additional hour charge (₹)',
              input: TextInputType.number,
            ),
          ],
        );
      case 4:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'What is included',
              style: TextStyle(color: _ink, fontWeight: FontWeight.w800),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final label in const [
                  'Edited Photos',
                  'Candid Photography',
                  'Traditional Photography',
                  'Highlights Reel',
                  'Cinematic Video',
                  'Online Gallery',
                  'Physical Album',
                  'Prints',
                  'RAW Files',
                ])
                  FilterChip(
                    label: Text(label),
                    selected: _deliverables.contains(label),
                    onSelected: (v) => setState(() {
                      if (v) {
                        _deliverables.add(label);
                      } else {
                        _deliverables.remove(label);
                      }
                    }),
                  ),
              ],
            ),
            for (final name in _deliverables.toList()..sort())
              _field(
                _deliverableQty.putIfAbsent(
                  name,
                  () => TextEditingController(text: '1'),
                ),
                '$name — quantity',
                input: TextInputType.number,
              ),
            _field(_includes, 'Additional inclusions / formats', lines: 4),
          ],
        );
      case 5:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Optional services with separate prices',
              style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final name in const [
                  'Drone / Helicam',
                  'Live Streaming',
                  'Extra Photographer',
                  'Extra Videographer',
                  'Photo Booth',
                  'Additional Hour',
                  'Express Delivery',
                ])
                  FilterChip(
                    label: Text(name),
                    selected: _selectedExtras.contains(name),
                    onSelected: (v) => setState(() {
                      if (v) {
                        _selectedExtras.add(name);
                      } else {
                        _selectedExtras.remove(name);
                      }
                    }),
                  ),
              ],
            ),
            for (final name in _selectedExtras.toList()..sort())
              _field(
                _extraPrices.putIfAbsent(
                  name,
                  () => TextEditingController(text: '0'),
                ),
                '$name — add-on price (₹)',
                input: TextInputType.number,
              ),
            _field(_extras, 'Additional extra-service notes', lines: 4),
            const Text(
              'Add-ons are separate from the base service quote.',
              style: TextStyle(color: Colors.blueGrey),
            ),
          ],
        );
      case 6:
        return Column(
          children: [
            for (final name in _deliverables.toList()..sort())
              _field(
                _deliveryDays.putIfAbsent(
                  name,
                  () => TextEditingController(text: '5'),
                ),
                '$name — delivery within (days)',
                input: TextInputType.number,
              ),
            _field(_delivery, 'Other delivery details', lines: 4),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _field(_payment, 'Payment terms', lines: 3),
            _field(_policy, 'Cancellation / rescheduling policies', lines: 4),
            _field(_requirements, 'Customer requirements', lines: 4),
            if (widget.section == null) ...[
              const Divider(height: 28),
              Text(
                _name.text.trim(),
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w900,
                  fontSize: 18,
                ),
              ),
              Text(_category),
              Text('₹${_offerPrice ?? 0}'),
              if (_includes.text.isNotEmpty)
                Text('Includes: ${_includes.text.trim()}'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Visible to customers'),
                subtitle: const Text('Turn off for a private draft.'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
            ],
          ],
        );
    }
  }

  @override
  Widget build(BuildContext context) => PhotographyEditorFrame(
        package: false,
        step: _step,
        steps: _steps,
        focused: widget.section != null,
        saving: _saving,
        saveError: _saveError,
        body: _stepWidget(),
        previous: () => setState(() {
          _step--;
          _saveError = null;
        }),
        next: widget.section == null ? _next : () => _save(),
        draft: () => _save(draft: true),
      );
}
