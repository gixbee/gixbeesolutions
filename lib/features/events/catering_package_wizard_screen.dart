import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../repositories/events_repository.dart';
import '../../theme.dart';
import '../../shared/widgets/gx_action_grid.dart';
import 'catering_price_math.dart';
import 'catering_text_field.dart';
import 'catering_module_picker_screen.dart';

/// Categories from the Catering Owner HTML flow. Stored as stable IDs so
/// package selection works even when the display labels change.
class CateringMenuGroups {
  static const all = <CateringMenuGroup>[
    CateringMenuGroup('g01', 'Welcome Drinks', 'Juices, mocktails, etc.', '🥤',
        Color(0xFF0796D2)),
    CateringMenuGroup('g02', 'Starters & Snacks', 'Veg & non-veg starters',
        '🥟', Color(0xFFF26A12)),
    CateringMenuGroup('g03', 'Rice, Biriyani & Mandi',
        'Rice items, biryani, mandi, pulao, etc.', '🍚', Color(0xFF12B76A)),
    CateringMenuGroup('g04', 'Breads & Rotis', 'Porotta, chapati, naan, etc.',
        '🫓', Color(0xFFE83540)),
    CateringMenuGroup('g05', 'Curries & Gravies',
        'Veg & non-veg curries, gravies', '🍲', Color(0xFFE5A000)),
    CateringMenuGroup(
        'g06',
        'Vegetables & Thoran',
        'Vegetable dishes, thoran, mezhukkupuratti, etc.',
        '🥬',
        Color(0xFF9448EF)),
    CateringMenuGroup('g07', 'Accompaniments',
        'Salads, chutney, pickle, pappadam, etc.', '🥗', Color(0xFF0F9F92)),
    CateringMenuGroup('g08', 'Desserts & Sweets',
        'Payasam, sweets, ice cream, etc.', '🍨', Color(0xFFDB4C92)),
    CateringMenuGroup('g09', 'Special Live Counters',
        'Dosa, chaat, BBQ, and more', '👨‍🍳', Color(0xFF64748B)),
    CateringMenuGroup('other', 'Other Dishes',
        'Uncategorized dishes from your catalogue', '🍽️', Color(0xFF64748B)),
  ];

  static String classify(Map<String, dynamic> dish) {
    final raw = (dish['category'] ?? '').toString().trim().toLowerCase();
    for (final group in all) {
      if (raw == group.id || raw == group.title.toLowerCase()) return group.id;
    }
    if (raw.contains('drink') || raw.contains('juice')) {
      return 'g01';
    }
    if (raw.contains('starter') || raw.contains('snack')) {
      return 'g02';
    }
    if (raw.contains('rice') ||
        raw.contains('biriyani') ||
        raw.contains('biryani') ||
        raw.contains('mandi')) {
      return 'g03';
    }
    if (raw.contains('bread') ||
        raw.contains('roti') ||
        raw.contains('naan') ||
        raw.contains('porotta')) {
      return 'g04';
    }
    if (raw.contains('curry') || raw.contains('grav')) {
      return 'g05';
    }
    if (raw.contains('vegetable') || raw.contains('thoran')) {
      return 'g06';
    }
    if (raw.contains('accompan') ||
        raw.contains('pickle') ||
        raw.contains('salad')) {
      return 'g07';
    }
    if (raw.contains('dessert') ||
        raw.contains('sweet') ||
        raw.contains('payasam')) {
      return 'g08';
    }
    if (raw.contains('live') || raw.contains('counter')) {
      return 'g09';
    }
    return 'other';
  }
}

class CateringMenuGroup {
  const CateringMenuGroup(
      this.id, this.title, this.hint, this.emoji, this.color);
  final String id;
  final String title;
  final String hint;
  final String emoji;
  final Color color;
}

class CateringPackageWizardScreen extends StatefulWidget {
  const CateringPackageWizardScreen({
    super.key,
    required this.dishes,
    this.packageDishes = const [],
    this.package,
    this.onSave,
  });

  final List<Map<String, dynamic>> dishes;
  final List<Map<String, dynamic>> packageDishes;
  final Map<String, dynamic>? package;
  final Future<bool> Function(Map<String, dynamic> entry)? onSave;

  @override
  State<CateringPackageWizardScreen> createState() =>
      _CateringPackageWizardScreenState();
}

class _PriceTier {
  _PriceTier({int min = 1, int max = 1000, int? price})
      : minGuests = TextEditingController(text: '$min'),
        maxGuests = TextEditingController(text: '$max'),
        pricePerPlate = TextEditingController(text: price?.toString() ?? '');

  final TextEditingController minGuests;
  final TextEditingController maxGuests;
  final TextEditingController pricePerPlate;

  Map<String, int>? get value {
    final min = int.tryParse(minGuests.text);
    final max = int.tryParse(maxGuests.text);
    final price = int.tryParse(pricePerPlate.text);
    if (min == null ||
        max == null ||
        price == null ||
        min < 1 ||
        max < min ||
        max > 100000 ||
        price < 1 ||
        price > 10000000) {
      return null;
    }
    return {'minGuests': min, 'maxGuests': max, 'price': price};
  }

  void dispose() {
    minGuests.dispose();
    maxGuests.dispose();
    pricePerPlate.dispose();
  }
}

class _CateringPackageWizardScreenState
    extends State<CateringPackageWizardScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _search = TextEditingController();
  final _flatPrice = TextEditingController();
  final _discount = TextEditingController();
  final _tiers = <_PriceTier>[];
  final _dishIds = <String>{};

  int _step = 0;
  String _eventCategory = 'Wedding & Related Functions';
  String _level = 'Basic';
  String _diet = 'mixed';
  String _serve = 'buffet';
  // Menu changes are applied atomically by the dedicated category picker.
  bool _active = true;
  bool _flat = false;
  bool _offer = false;
  bool _saving = false;
  String? _saveError;

  late final List<Map<String, dynamic>> _dishes;

  String get _previewTitle {
    final name = _name.text.trim();
    if (name.isEmpty) return '$_level – Your package name';
    if (name.toLowerCase() == _level.toLowerCase()) return _level;
    if (RegExp('^$_level\\s*[-–—]\\s+', caseSensitive: false).hasMatch(name)) {
      return name;
    }
    return '$_level – $name';
  }

  List<Map<String, dynamic>> _packageChoices(Set<String> saved) {
    String key(Map<String, dynamic> dish) =>
        "${CateringMenuGroups.classify(dish)}:${dish['name'].toString().trim().toLowerCase()}";
    final individual = widget.dishes.where((dish) =>
        dish['kind'] == 'ITEM' &&
        dish['id'] is String &&
        dish['active'] != false);
    // Prefer a vendor's own dish, but keep the original ID when editing a
    // package that already used the equivalent shared dish.
    final ownKeys = individual.map(key).toSet();
    final savedShared = widget.packageDishes
        .where((d) => saved.contains(d['id']))
        .map(key)
        .toSet();
    return [
      for (final dish in individual)
        if (!savedShared.contains(key(dish)) || saved.contains(dish['id']))
          dish,
      for (final dish in widget.packageDishes)
        if (dish['id'] is String &&
            dish['active'] != false &&
            (!ownKeys.contains(key(dish)) || saved.contains(dish['id'])))
          dish,
    ];
  }

  bool _allowed(Map<String, dynamic> dish) {
    return _diet != 'veg' || _allowedByDiet(dish);
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.package;
    _name.text = existing?['name']?.toString() ?? '';
    _description.text = existing?['description']?.toString() ?? '';
    final category = existing?['category']?.toString();
    _eventCategory = category == 'Other Functions' || category == 'other'
        ? 'Other Functions'
        : 'Wedding & Related Functions';
    final level = existing?['packageLevel']?.toString();
    _level = const ['Basic', 'Standard', 'Premium'].contains(level)
        ? level!
        : 'Basic';
    _diet = existing?['diet']?.toString() == 'veg' ? 'veg' : 'mixed';
    final serve = existing?['serveStyle']?.toString();
    if (const ['table', 'buffet', 'both'].contains(serve)) _serve = serve!;
    _active = existing?['active'] != false;
    final saved =
        (existing?['dishIds'] as List? ?? const []).whereType<String>().toSet();
    _dishes = _packageChoices(saved);
    _dishIds.addAll(_dishes
        .where(_allowed)
        .map((d) => d['id'] as String)
        .where(saved.contains));
    final discount = (existing?['discountPct'] as num?)?.toInt() ?? 0;
    _offer = discount > 0;
    _discount.text = discount > 0 ? '$discount' : '';
    final base = (existing?['baseTiers'] as List?) ??
        (existing?['tiers'] as List?) ??
        const [];
    for (final t in base.whereType<Map>()) {
      _tiers.add(_PriceTier(
        min: (t['minGuests'] as num?)?.toInt() ?? 1,
        max: (t['maxGuests'] as num?)?.toInt() ?? 1000,
        price: (t['price'] as num?)?.toInt(),
      ));
    }
    if (_tiers.isEmpty) {
      for (final tier in CateringPriceMath.referenceSlabs) {
        _tiers.add(_PriceTier(
          min: tier['minGuests']!,
          max: tier['maxGuests']!,
          price: tier['price'],
        ));
      }
    }
    _flat = existing?['rateMode'] == 'flat' ||
        (existing?['rateMode'] == null &&
            _tiers.length == 1 &&
            _tiers.first.minGuests.text == '1' &&
            _tiers.first.maxGuests.text == '100000');
    _flatPrice.text = _tiers.first.pricePerPlate.text;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _search.dispose();
    _flatPrice.dispose();
    _discount.dispose();
    for (final tier in _tiers) {
      tier.dispose();
    }
    super.dispose();
  }

  void _notice(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  List<Map<String, int>> _baseTiers() {
    final raw = _flat
        ? <Map<String, int>>[
            {
              'minGuests': 1,
              'maxGuests': CateringPriceMath.maxGuests,
              'price': int.tryParse(_flatPrice.text.trim()) ?? 0,
            },
          ]
        : _tiers.map((tier) => tier.value ?? <String, int>{}).toList();
    return CateringPriceMath.validateBaseTiers(raw);
  }

  int get _discountPct =>
      _offer ? (int.tryParse(_discount.text.trim()) ?? -1) : 0;

  List<Map<String, int>>? _pricedTiers() {
    try {
      return CateringPriceMath.offerTiers(_baseTiers(), _discountPct);
    } on FormatException {
      return null;
    }
  }

  bool _validate() {
    switch (_step) {
      case 0:
        return _eventCategory.isNotEmpty;
      case 1:
        final error = CateringTextField.validate(_name.text, _description.text);
        if (error != null) {
          _notice(error);
          return false;
        }
        return true;
      case 2:
        if (_dishIds.isEmpty) {
          _notice('Select at least one dish from the menu.');
          return false;
        }
        return true;
      case 3:
        if (_offer && (_discountPct < 1 || _discountPct > 90)) {
          _notice('Enter a discount between 1% and 90%.');
          return false;
        }
        try {
          _baseTiers();
          return true;
        } on FormatException catch (error) {
          _notice(error.message);
          return false;
        }
      default:
        return true;
    }
  }

  void _next() {
    if (_saving || !_validate()) return;
    if (_step == 4) {
      _finish();
    } else {
      setState(() => _step++);
    }
  }

  Future<void> _finish() async {
    final base = _baseTiers();
    final pct = _discountPct;
    final billed = CateringPriceMath.offerTiers(base, pct);
    final selected =
        _dishes.where((dish) => _dishIds.contains(dish['id'])).toList();
    final result = <String, dynamic>{
      ...?widget.package,
      'id': widget.package?['id'] ?? const Uuid().v4(),
      'kind': 'PACKAGE',
      'name': _name.text.trim(),
      'description': _description.text.trim(),
      'category': _eventCategory,
      'packageLevel': _level,
      'diet': _diet,
      'serveStyle': _serve,
      'dishIds': selected.map((d) => d['id'].toString()).toList(),
      'baseTiers': base,
      'discountPct': pct,
      'rateMode': _flat ? 'flat' : 'tiered',
      'tiers': billed,
      'active': _active,
      'paymentStages': widget.package?['paymentStages'] ?? '',
      'policy': widget.package?['policy'] ?? '',
    }
      // The server rebuilds both fields from the current dishIds.
      ..remove('menuItems')
      ..remove('includes');
    if (widget.onSave == null) {
      Navigator.of(context).pop(result);
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final saved = await widget.onSave!(result);
      if (!mounted) return;
      if (saved) {
        Navigator.of(context).pop();
      } else {
        setState(() => _saveError = 'Unable to save package. Please retry.');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _saveError = eventError(error));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const titles = [
      'Create Package',
      'Package Type & Name',
      'Add Menu Items',
      'Set Guest Count Pricing',
      'Preview Package'
    ];
    final large = MediaQuery.textScalerOf(context).scale(14) > 17;
    final narrow = MediaQuery.sizeOf(context).width < 370;
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        backgroundColor: context.gx.card,
        foregroundColor: context.gx.ink,
        centerTitle: true,
        title: Text(titles[_step],
            maxLines: 2,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 16, fontWeight: FontWeight.w800, height: 1.15)),
        toolbarHeight: large ? 88 : 56,
      ),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(children: [
              Row(spacing: 6, children: [
                for (int i = 0; i < titles.length; i++)
                  Expanded(
                      child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                        color: i <= _step
                            ? context.gxAccentInk
                            : context.gx.border,
                        borderRadius: BorderRadius.circular(8)),
                  )),
              ]),
              const SizedBox(height: 7),
              Text('Step ${_step + 1} of ${titles.length}',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.gxMutedInk)),
            ]),
          ),
          Expanded(
              child: ListView(
            key: ValueKey(_step),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (_step == 0) _categoryStep(),
              if (_step == 1) _identityStep(),
              if (_step == 2) _menuStep(),
              if (_step == 3) _pricingStep(),
              if (_step == 4) _previewStep(),
            ],
          )),
          if (_saveError != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(_saveError!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontWeight: FontWeight.w700,
                  )),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: context.gx.card,
              border: Border(top: BorderSide(color: context.gx.border)),
            ),
            child: Row(children: [
              if (_step > 0)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 50),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: _saving ? null : () => setState(() => _step--),
                  child: const Text('← Back'),
                ),
              if (_step > 0) const SizedBox(width: 10),
              Expanded(
                  child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(64, 50),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
                onPressed: _saving ? null : _next,
                child: _saving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(
                        _step == 4
                            ? 'Save Package'
                            : _step == 2 && !large && !narrow
                                ? 'Next: Set Guest Count Pricing →'
                                : 'Next →',
                        textAlign: TextAlign.center),
              )),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _heading(String title, {String? hint}) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: context.gx.ink,
                  fontSize: 16)),
          if (hint != null)
            Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(hint,
                    style: TextStyle(color: context.gxMutedInk, fontSize: 12))),
        ]),
      );

  Widget _categoryStep() {
    const categories = [
      (
        'Wedding & Related Functions',
        'Wedding, engagement, reception and anniversary',
        Icons.favorite_outline_rounded,
      ),
      (
        'Other Functions',
        'Birthday, baptism, housewarming, and more',
        Icons.event_outlined,
      ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading('Select Package Category *',
          hint: 'Choose the category that best describes this package.'),
      GxActionGrid(minTileWidth: 155, children: [
        for (final (name, sub, icon) in categories)
          Semantics(
            button: true,
            selected: _eventCategory == name,
            child: Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              color: _eventCategory == name
                  ? context.gxSuccessSurface
                  : context.gx.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: _eventCategory == name
                      ? context.gxAccentInk
                      : context.gx.border,
                  width: 1.5,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _eventCategory = name),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(icon, color: context.gxAccentInk, size: 28),
                          const Spacer(),
                          Icon(
                              _eventCategory == name
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              color: _eventCategory == name
                                  ? context.gxAccentInk
                                  : context.gxMutedInk),
                        ]),
                        const SizedBox(height: 10),
                        Text(name,
                            style: TextStyle(
                                fontSize: 15,
                                color: context.gx.ink,
                                fontWeight: FontWeight.w800)),
                        const SizedBox(height: 5),
                        Text(sub,
                            style: TextStyle(
                                color: context.gxMutedInk, fontSize: 13)),
                      ]),
                ),
              ),
            ),
          ),
      ]),
    ]);
  }

  Widget _identityStep() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            decoration: BoxDecoration(
                color: context.gxSuccessSurface,
                border: Border.all(color: context.gx.border),
                borderRadius: BorderRadius.circular(12)),
            child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(_eventCategory,
                      style: TextStyle(
                          fontWeight: FontWeight.w800, color: context.gx.ink)),
                  TextButton(
                      onPressed: () => setState(() => _step = 0),
                      child: const Text('Change')),
                ]),
          ),
          _heading('Package Type *'),
          Wrap(spacing: 8, children: [
            for (final level in const ['Basic', 'Standard', 'Premium'])
              ChoiceChip(
                label: Text(level),
                selected: _level == level,
                onSelected: (_) => setState(() => _level = level),
              ),
          ]),
          _heading('Food Preference *'),
          Wrap(spacing: 8, children: [
            ChoiceChip(
                label: const Text('🟢 Vegetarian only'),
                selected: _diet == 'veg',
                onSelected: (_) => setState(() {
                      _diet = 'veg';
                      _dishIds.retainAll(
                          _dishes.where(_allowed).map((d) => d['id']));
                    })),
            ChoiceChip(
                label: const Text('🟢🟠 Veg + Non-vegetarian'),
                selected: _diet == 'mixed',
                onSelected: (_) => setState(() => _diet = 'mixed')),
          ]),
          _heading('Serving Style *',
              hint:
                  'Choose how guests receive the food. Plate price stays the same.'),
          RadioGroup<String>(
            groupValue: _serve,
            onChanged: (v) {
              if (v != null) setState(() => _serve = v);
            },
            child: Column(
              children: [
                for (final option in const [
                  ('table', 'Traditional Table Service'),
                  ('buffet', 'Buffet Service'),
                  ('both', 'Both'),
                ])
                  RadioListTile<String>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: option.$1,
                    title: Text(option.$2),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          CateringTextField(
              controller: _name,
              onChanged: (_) => setState(() {}),
              label: 'Package Name *',
              hint: 'Wedding Feast'),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.gx.card2,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: context.gx.border),
            ),
            child: Text(
              'Customer preview: $_previewTitle',
              style:
                  TextStyle(color: context.gx.ink, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 14),
          CateringTextField(
              controller: _description,
              maxLines: 3,
              label: 'Description (optional)'),
        ],
      );

  Widget _menuStep() {
    final visible = _dishes.where(_allowed).toList();
    final selected = visible.where((d) => _dishIds.contains(d['id'])).toList();
    final veg = selected.where((d) => _allowedByDiet(d)).length;
    final nonVeg = selected.length - veg;
    final term = _search.text.trim().toLowerCase();
    final groups = <String, List<Map<String, dynamic>>>{};
    final matchingGroups = CateringMenuGroups.all
        .where((g) => g.title.toLowerCase().contains(term))
        .map((g) => g.id)
        .toSet();
    for (final dish in visible) {
      final id = CateringMenuGroups.classify(dish);
      if (matchingGroups.contains(id) ||
          dish['name'].toString().toLowerCase().contains(term)) {
        (groups[id] ??= []).add(dish);
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.gx.card,
          border: Border.all(color: context.gx.border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Your Selected Menu',
              style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: context.gx.ink,
                  fontSize: 16)),
          const SizedBox(height: 6),
          Text(
              [
                _diet == 'veg' ? 'Vegetarian only' : 'Veg + Non-vegetarian',
                _serve == 'buffet'
                    ? 'Buffet Service'
                    : _serve == 'table'
                        ? 'Table Service'
                        : 'Table and buffet service',
              ].join(' · '),
              style: TextStyle(fontSize: 13, color: context.gxMutedInk)),
          const SizedBox(height: 8),
          Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                    selected.length == 1
                        ? '1 Dish'
                        : '${selected.length} Dishes',
                    style: TextStyle(
                        fontSize: 14,
                        color: context.gxAccentInk,
                        fontWeight: FontWeight.w800)),
                Text('Veg: $veg · Non-veg: $nonVeg',
                    style: TextStyle(fontSize: 13, color: context.gxMutedInk)),
              ]),
        ]),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _search,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
            hintText: 'Search dishes or groups',
            prefixIcon: Icon(Icons.search, color: context.gxAccentInk),
            suffixIcon: term.isEmpty
                ? null
                : IconButton(
                    onPressed: () => setState(_search.clear),
                    icon: const Icon(Icons.close)),
            border:
                OutlineInputBorder(borderRadius: BorderRadius.circular(13))),
      ),
      const SizedBox(height: 10),
      for (final group in CateringMenuGroups.all)
        if (groups[group.id] case final dishes?) _groupCard(group, dishes),
      if (groups.isEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(term.isEmpty
              ? 'No dishes available for this food preference.'
              : 'No matching dishes.'),
        ),
    ]);
  }

  bool _allowedByDiet(Map<String, dynamic> dish) {
    final raw = (dish['diet'] ?? '').toString().toLowerCase();
    return !raw.contains('non') && !raw.contains('meat');
  }

  Future<void> _openModule(
      CateringMenuGroup group, List<Map<String, dynamic>> dishes) async {
    final picked = await Navigator.of(context).push<Set<String>>(
      ModuleRoute.business(
        builder: (_) => CateringModulePickerScreen(
          title: group.title,
          emoji: group.emoji,
          dishes: dishes,
          selectedIds: _dishIds,
        ),
      ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _dishIds
        ..clear()
        ..addAll(picked);
    });
  }

  Widget _groupCard(
      CateringMenuGroup group, List<Map<String, dynamic>> dishes) {
    final selected =
        dishes.where((dish) => _dishIds.contains(dish['id'])).length;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: context.gx.card,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: context.gx.border),
        borderRadius: BorderRadius.circular(15),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: dishes.isEmpty ? null : () => _openModule(group, dishes),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Container(
              height: 44,
              width: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: group.color, borderRadius: BorderRadius.circular(12)),
              child: ExcludeSemantics(
                  child: Text(group.emoji,
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(fontSize: 24))),
            ),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(group.title,
                    style: TextStyle(
                        fontSize: 14,
                        color: context.gx.ink,
                        fontWeight: FontWeight.w800)),
                Text(group.hint,
                    style: TextStyle(fontSize: 12, color: context.gxMutedInk)),
                const SizedBox(height: 4),
                Text('$selected / ${dishes.length} selected',
                    style: TextStyle(
                        color: context.gxAccentInk,
                        fontWeight: FontWeight.w700,
                        fontSize: 12)),
              ],
            )),
            Icon(Icons.chevron_right, color: context.gxMutedInk),
          ]),
        ),
      ),
    );
  }

  void _toggleRate(bool flat) {
    setState(() {
      if (flat && !_flat) {
        final tierPrice = _tiers.isEmpty ? '' : _tiers.first.pricePerPlate.text;
        if (_flatPrice.text.trim().isEmpty) _flatPrice.text = tierPrice;
      }
      _flat = flat;
    });
  }

  Widget _offerPriceRow(String range, int original, int discounted) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          Expanded(
              flex: 3,
              child: Text(range,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 12))),
          Expanded(
              flex: 3,
              child: Text('₹$original',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.w700))),
          Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (_offer)
                    Text('₹$original',
                        style: TextStyle(
                            decoration: TextDecoration.lineThrough,
                            color: context.gxMutedInk,
                            fontSize: 11)),
                  Text('₹$discounted',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color:
                              _offer ? context.gxSuccessInk : context.gx.ink)),
                ],
              )),
        ]),
      );

  Widget _pricePreview({bool compact = false}) {
    final priced = _pricedTiers();
    if (priced == null) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child:
            Text('Enter valid guest ranges, prices and discount to preview.'),
      );
    }
    final base = _baseTiers();
    final exampleGuests = _flat ? 100 : base.first['minGuests']!;
    final examplePrice =
        CateringPriceMath.estimateForGuests(priced, exampleGuests);
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: context.gx.card2,
        border: Border.all(color: context.gx.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text('Guest Pricing',
                  style: TextStyle(
                      color: context.gx.ink, fontWeight: FontWeight.w900))),
          if (_offer)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: context.gxSuccessSurface,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text('$_discountPct% off',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: context.gxAccentInk)),
            ),
        ]),
        const SizedBox(height: 10),
        const Row(children: [
          Expanded(
              flex: 3,
              child: Text('Guest Count',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
          Expanded(
              flex: 3,
              child: Text('Price / Plate',
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
          Expanded(
              flex: 4,
              child: Text('Offer Price',
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
        ]),
        const Divider(),
        for (var i = 0; i < priced.length; i++) ...[
          _offerPriceRow(
            _flat
                ? 'All guests'
                : '${base[i]['minGuests']}–${base[i]['maxGuests']}',
            base[i]['price']!,
            priced[i]['price']!,
          ),
          if (i < priced.length - 1) const Divider(height: 1),
        ],
        if (!compact && examplePrice != null) ...[
          const Divider(),
          Text(
              'Example: $exampleGuests guests × ₹${priced.first['price']} '
              '= ₹$examplePrice',
              style: TextStyle(
                  fontSize: 12,
                  color: context.gx.ink,
                  fontWeight: FontWeight.w800)),
        ],
      ]),
    );
  }

  Widget _pricingStep() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading('Set Guest Count Pricing',
          hint:
              'The base plate price stays as entered. Offer prices are calculated separately.'),
      RadioGroup<bool>(
        groupValue: _flat,
        onChanged: (v) {
          if (v != null) _toggleRate(v);
        },
        child: const Column(children: [
          RadioListTile<bool>(
            title: Text('Rate reduces as guest count increases'),
            subtitle: Text('Lower price for higher guest count.'),
            value: false,
          ),
          RadioListTile<bool>(
            title: Text('Same rate for all guests'),
            subtitle: Text('One price for any guest count.'),
            value: true,
          ),
        ]),
      ),
      Card(
        color: _offer ? context.gxSuccessSurface : context.gx.card,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: BorderSide(color: context.gx.border)),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Offer for customers',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: const Text('Plate price stays as you type it. '
                  'Customers see a lower price.'),
              value: _offer,
              onChanged: (v) => setState(() {
                _offer = v ?? false;
                if (_offer && _discount.text.trim().isEmpty) {
                  _discount.text = '10';
                }
              }),
            ),
            if (_offer) ...[
              Row(children: [
                IconButton(
                  tooltip: 'Decrease discount',
                  onPressed: () => setState(() {
                    final n = int.tryParse(_discount.text) ?? 1;
                    _discount.text = '${(n - 1).clamp(1, 90)}';
                  }),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Expanded(
                    child: TextField(
                  controller: _discount,
                  onChanged: (_) => setState(() {}),
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    labelText: 'Discount (%)',
                    border: OutlineInputBorder(),
                  ),
                )),
                IconButton(
                  tooltip: 'Increase discount',
                  onPressed: () => setState(() {
                    final n = int.tryParse(_discount.text) ?? 0;
                    _discount.text = '${(n + 1).clamp(1, 90)}';
                  }),
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.only(top: 7, bottom: 4),
                child: Text(
                    'Type 1 to 90% off. Each plate price updates on its own.',
                    style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
              ),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 13),
      if (_flat) ...[
        TextField(
          controller: _flatPrice,
          onChanged: (_) => setState(() {}),
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Price per plate (₹)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 7),
        Text('One rate for every guest count.',
            style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
      ] else ...[
        for (final (index, tier) in _tiers.indexed)
          Card(
            key: ObjectKey(tier),
            margin: const EdgeInsets.only(bottom: 9),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                Row(children: [
                  Expanded(
                      child: Text('Guest slab ${index + 1}',
                          style: const TextStyle(fontWeight: FontWeight.w800))),
                  if (_tiers.length > 1)
                    IconButton(
                      tooltip: 'Remove slab',
                      onPressed: () => setState(() {
                        _tiers.removeAt(index);
                        WidgetsBinding.instance
                            .addPostFrameCallback((_) => tier.dispose());
                      }),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                ]),
                GxActionGrid(
                    maxColumns: 3,
                    minTileWidth: 102,
                    gap: 14,
                    children: [
                      for (final (label, controller) in [
                        ('From', tier.minGuests),
                        ('To', tier.maxGuests),
                        ('₹ / plate', tier.pricePerPlate),
                      ])
                        TextField(
                          controller: controller,
                          onChanged: (_) => setState(() {}),
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: label,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                    ]),
              ]),
            ),
          ),
        TextButton.icon(
          onPressed: _tiers.length >= 20
              ? null
              : () => setState(() {
                    final last = int.tryParse(_tiers.last.maxGuests.text) ?? 0;
                    if (last >= CateringPriceMath.maxGuests) {
                      _notice('Maximum supported guest count reached.');
                      return;
                    }
                    final start = last + 1;
                    final previousPrice =
                        int.tryParse(_tiers.last.pricePerPlate.text) ?? 500;
                    _tiers.add(_PriceTier(
                      min: start,
                      max: (start + 24)
                          .clamp(start, CateringPriceMath.maxGuests)
                          .toInt(),
                      price: (previousPrice - 50)
                          .clamp(1, CateringPriceMath.maxPlatePrice)
                          .toInt(),
                    ));
                  }),
          icon: const Icon(Icons.add),
          label: const Text('Add Another Slab'),
        ),
      ],
      const SizedBox(height: 12),
      _pricePreview(),
    ]);
  }

  Widget _previewStep() {
    final selected =
        _dishes.where((dish) => _dishIds.contains(dish['id'])).toList();
    final count = selected.length;
    final veg = selected.where(_allowedByDiet).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.gxSuccessSurface,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: context.gx.border),
        ),
        child: Row(children: [
          Icon(Icons.restaurant_menu, size: 26, color: context.gxAccentInk),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_previewTitle,
                  style: TextStyle(
                      color: context.gx.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w900)),
              Text(_diet == 'veg' ? 'Vegetarian only' : 'Veg + Non-vegetarian'),
              Text(_serve == 'buffet'
                  ? 'Buffet Service'
                  : _serve == 'table'
                      ? 'Traditional Table Service'
                      : 'Both'),
              Text(_eventCategory,
                  style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
            ],
          )),
        ]),
      ),
      if (_description.text.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(_description.text.trim()),
        ),
      _heading('🍴  Menu Summary',
          hint: 'Total: $count dishes · $veg veg · ${count - veg} non-veg'),
      for (final group in CateringMenuGroups.all)
        if (selected
            .any((dish) => CateringMenuGroups.classify(dish) == group.id))
          Card(
            color: context.gx.card,
            margin: const EdgeInsets.only(bottom: 8),
            child: ExpansionTile(
              leading: Container(
                height: 40,
                width: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: group.color,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(group.emoji, style: const TextStyle(fontSize: 23)),
              ),
              title: Text(group.title,
                  style: TextStyle(
                      color: context.gx.ink, fontWeight: FontWeight.w800)),
              subtitle: Text(
                '${selected.where((dish) => CateringMenuGroups.classify(dish) == group.id).length} dishes',
                style: TextStyle(
                    color: context.gxAccentInk,
                    fontWeight: FontWeight.w800,
                    fontSize: 12),
              ),
              children: [
                for (final dish in selected.where(
                    (dish) => CateringMenuGroups.classify(dish) == group.id))
                  ListTile(
                    dense: true,
                    title: Text(dish['name'].toString()),
                    subtitle: Text(
                        _allowedByDiet(dish) ? 'Vegetarian' : 'Non-vegetarian'),
                  ),
              ],
            ),
          ),
      const SizedBox(height: 12),
      _pricePreview(compact: true),
      const SizedBox(height: 14),
      _heading('🚀  Publish Your Package'),
      RadioGroup<bool>(
        groupValue: _active,
        onChanged: (v) {
          if (v != null) setState(() => _active = v);
        },
        child: const Column(children: [
          RadioListTile<bool>(
            value: true,
            title: Text('Live', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('Visible to customers on Gixbee.'),
          ),
          RadioListTile<bool>(
            value: false,
            title: Text('Draft', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('Save privately and publish later.'),
          ),
        ]),
      ),
    ]);
  }
}
