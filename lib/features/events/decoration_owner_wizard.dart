import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/media/profile_photo.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../theme.dart';
import 'decoration_catalog.dart';
import 'decoration_owner_items.dart';
import 'decoration_price_math.dart';

/// Packages and standalone services share uploads, pricing, preview and the
/// catalogue's revision-checked save. Extra items never change the base price.
class DecorationOwnerWizard extends ConsumerStatefulWidget {
  const DecorationOwnerWizard({
    super.key,
    required this.package,
    required this.item,
    required this.onSave,
  });

  final bool package;
  final Map<String, dynamic>? item;
  final Future<bool> Function(Map<String, dynamic>) onSave;

  @override
  ConsumerState<DecorationOwnerWizard> createState() =>
      _DecorationOwnerWizardState();
}

class _DecorationOwnerWizardState extends ConsumerState<DecorationOwnerWizard> {
  final _form = GlobalKey<FormState>();
  final _currency =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
  final _photos = <String>[];
  final _items = <Map<String, dynamic>>[];
  late final String _id;
  late String _category, _level, _community, _occasion, _categoryId;
  late String _name, _description, _otherCommunity, _otherOccasion;
  late String _amount, _percent, _gst, _unit, _setup, _transport;
  late bool _discount;
  int _step = 0;
  bool _busy = false;
  bool _published = false;
  String? _error;
  String _query = '';

  bool get _package => widget.package;
  bool get _wedding => _category == 'wedding';
  List<String> get _titles => _package
      ? [
          widget.item == null ? 'Create Package' : 'Edit Package',
          'Package Details',
          'Add Items',
          'Package Price',
          'Preview'
        ]
      : [
          widget.item == null ? 'Add Service' : 'Edit Service',
          'Service details',
          'Preview',
          'Publish'
        ];
  bool get _last => _step == _titles.length - 1;
  DecorationModule get _service =>
      DecorationCatalog.services.firstWhere((e) => e.id == _categoryId);
  String get _title => _package ? _name.trim() : _service.name;
  List<DecorationModule> get _modules => DecorationCatalog.modulesFor(
      packageCategory: _category,
      community: _community,
      otherFunctionType: _occasion);
  int get _price => int.tryParse(_amount) ?? 0;
  int get _discountPct => _discount ? int.tryParse(_percent) ?? 0 : 0;
  int get _offer => DecorationPriceMath.isValid(_price, _discountPct)
      ? DecorationPriceMath.offerPrice(_price, _discountPct)
      : 0;

  @override
  void initState() {
    super.initState();
    final row = widget.item ?? const <String, dynamic>{};
    _id = row['id'] ?? const Uuid().v4();
    _category = row['packageCategory'] ?? 'wedding';
    _level = row['level'] ?? 'Standard';
    _community = row['community'] ?? 'Hindu';
    _occasion = row['otherFunctionType'] ?? '';
    _otherCommunity = row['otherCommunity'] ?? '';
    _otherOccasion = row['otherFunctionName'] ?? '';
    _categoryId = row['categoryId'] ?? DecorationCatalog.services.first.id;
    _name = row['name'] ?? '';
    _description = row['description'] ?? '';
    _amount = row['listPrice']?.toString() ?? '';
    _percent = row['discountPct']?.toString() ?? '';
    _discount = (int.tryParse(_percent) ?? 0) > 0;
    if (!_discount) _percent = '';
    _gst = row['gstTreatment'] ?? 'Included';
    _unit = row['priceUnit'] ?? 'Per Event';
    _setup = row['setup'] ?? 'Included';
    _transport = row['transport'] ?? 'Extra';
    _photos.addAll((row['photos'] as List? ?? []).whereType<String>());
    for (final item in (row['components'] as List? ?? []).whereType<Map>()) {
      _items.add(Map<String, dynamic>.from(item));
    }
  }

  void _go(int step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = step;
      _error = null;
      _query = '';
    });
  }

  Future<void> _next() async {
    if (_busy) return;
    if (!_form.currentState!.validate()) {
      setState(() => _error = 'Check the highlighted fields to continue.');
      return;
    }
    if (_package && _step == 1) {
      if (_wedding && !DecorationCatalog.communities.contains(_community)) {
        setState(() => _error = 'Select a community.');
        return;
      }
      if (!_wedding && _occasion.isEmpty) {
        setState(() => _error = 'Select a function type.');
        return;
      }
      final groups = _modules.map((m) => m.name).toSet();
      final invalid =
          _items.where((item) => !groups.contains(item['category'])).toList();
      if (invalid.isNotEmpty) {
        final remove = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Update package items?'),
            content: Text(
                'Changing this function or community will remove ${invalid.length} items from categories that no longer apply.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Go back')),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Remove items')),
            ],
          ),
        );
        if (!mounted || remove != true) return;
        _items.removeWhere(invalid.contains);
      }
    }
    if (_package && _step == 2 && _items.isEmpty) {
      setState(() => _error = 'Add at least one decoration item.');
      return;
    }
    if (!_package && _step == 1 && _photos.length != 3) {
      setState(() => _error = 'Add all 3 service photos.');
      return;
    }
    if (_step == (_package ? 3 : 1) && _offer < 1) {
      setState(() => _error = 'Discounted price must be at least ₹1.');
      return;
    }
    _go(_step + 1);
  }

  Future<void> _save({required bool draft}) async {
    if (_busy || _published) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final entry = <String, dynamic>{
      ...?widget.item,
      'id': _id,
      'decorationVersion': 1,
      'kind': _package ? 'PACKAGE' : 'ITEM',
      'name': _title,
      'description': _description.trim(),
      'category':
          _package ? DecorationCatalog.categories[_category] : _service.name,
      'active': !draft,
      'addon': false,
      'photos': List.of(_photos),
      'gstTreatment': _gst,
      'listPrice': _price,
      'discountPct': _discountPct,
      'price': _offer,
      if (_package) ...{
        'packageCategory': _category,
        'level': _level,
        'community': _wedding ? _community : '',
        'otherCommunity':
            _wedding && _community == 'Others' ? _otherCommunity.trim() : '',
        'otherFunctionType': _wedding ? '' : _occasion,
        'otherFunctionName':
            !_wedding && _occasion == 'other' ? _otherOccasion.trim() : '',
        'components': List.of(_items),
      } else ...{
        'categoryId': _categoryId,
        'priceUnit': _unit,
        'setup': _setup,
        'transport': _transport,
      }
    };
    try {
      final saved = await widget.onSave(entry);
      if (!mounted) return;
      if (!saved) {
        _error =
            'Could not save the listing. Check your changes and try again.';
      } else if (draft) {
        Navigator.pop(context);
      } else {
        _published = true;
      }
    } catch (e) {
      _error = eventError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _upload() async {
    if (_busy || _photos.length >= (_package ? 6 : 3)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final image = await ImagePicker()
          .pickImage(source: ImageSource.gallery, maxWidth: 1600);
      if (image == null || !mounted) return;
      final repo = ref.read(businessRepositoryProvider);
      final url = await repo.uploadImage(await image.readAsBytes(), image.name);
      if (mounted) _photos.add(url);
    } catch (e) {
      _error = eventError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canExit = !_busy && (_step == 0 || _published);
    return PopScope<void>(
      canPop: canExit,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy && _step > 0) _go(_step - 1);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(
              onPressed: _busy
                  ? null
                  : () {
                      if (canExit) {
                        Navigator.pop(context);
                      } else {
                        _go(_step - 1);
                      }
                    }),
          title: Text(_published ? 'Packages & Services' : _titles[_step]),
        ),
        body: SafeArea(
          child: Center(
              child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_published) ...[
                    Padding(
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
                        child: Text('Step ${_step + 1} of ${_titles.length}',
                            style: TextStyle(
                                color: businessAccent(context),
                                fontWeight: FontWeight.w700))),
                    LinearProgressIndicator(
                        value: (_step + 1) / _titles.length),
                  ],
                  Expanded(
                      child: SingleChildScrollView(
                    key: ValueKey((_step, _published)),
                    primary: false,
                    padding: const EdgeInsets.all(16),
                    child: AbsorbPointer(
                        absorbing: _busy,
                        child: Form(
                          key: _form,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 14,
                              children: _published ? _success() : _body()),
                        )),
                  )),
                  if (_error != null)
                    Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(_error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error))),
                  _footer(),
                ]),
          )),
        ),
      ),
    );
  }

  Widget _footer() {
    final label = _published
        ? (_package ? 'View packages' : 'View services')
        : _last
            ? (_package ? 'Publish Package' : 'Publish service')
            : _step == _titles.length - 2
                ? (_package ? 'Preview' : 'Next: Publish')
                : _package && _step == 2
                    ? 'Next: Set pricing'
                    : !_package && _step == 1
                        ? 'Next: Preview'
                        : 'Next';
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_busy) const LinearProgressIndicator(),
            FilledButton(
                onPressed: _busy
                    ? null
                    : _published
                        ? () => Navigator.pop(context)
                        : _last
                            ? () => _save(draft: false)
                            : _next,
                child: Text(label, textAlign: TextAlign.center)),
            if (!_published && _last)
              TextButton(
                  onPressed: _busy ? null : () => _save(draft: true),
                  child: const Text('Save as Draft')),
          ],
        ));
  }

  List<Widget> _body() {
    if (_step == 0) return _pickCategory();
    if (_step == 1) return _details();
    if (_package && _step == 2) {
      return [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_title),
          subtitle: Text(_packageSummary),
          trailing:
              TextButton(onPressed: () => _go(1), child: const Text('Change')),
        ),
        DecorationOwnerItems(
          modules: _modules,
          items: _items,
          onChanged: (items) => setState(() {
            _error = null;
            _items
              ..clear()
              ..addAll(items);
          }),
        )
      ];
    }
    if (_package && _step == 3) return _pricing();
    if (!_package && _last) {
      return [
        _heading('Setup and transport'),
        const Text('Review any extra charges before publishing.'),
        _dropdown('Setup charges', _setup, DecorationCatalog.charges,
            (v) => _setup = v),
        _dropdown('Transport', _transport, DecorationCatalog.charges,
            (v) => _transport = v),
        _priceSummary(),
      ];
    }
    return _preview();
  }

  Widget _heading(String title) => Text(title,
      style: Theme.of(context)
          .textTheme
          .titleMedium
          ?.copyWith(fontWeight: FontWeight.w800));

  Widget _card(String title, String subtitle, String emoji, bool selected,
      VoidCallback onTap) {
    final green = businessAccent(context);
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: selected ? context.gx.card2 : context.gx.card,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
              color: selected ? green : context.gx.border,
              width: selected ? 2 : 1)),
      child: ListTile(
        selected: selected,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: Text(emoji, style: const TextStyle(fontSize: 26)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(subtitle),
        trailing: Icon(selected ? Icons.check_circle : Icons.radio_button_off,
            color: selected ? green : context.gxMutedInk),
        onTap: onTap,
      ),
    );
  }

  List<Widget> _pickCategory() {
    if (_package) {
      return [
        _heading('Select package category *'),
        const Text('Choose the category that best describes this package.'),
        for (final item in DecorationCatalog.categories.entries)
          _card(
              item.value,
              item.key == 'wedding'
                  ? 'Wedding, engagement and reception'
                  : 'Birthdays, baptisms, housewarmings and more',
              item.key == 'wedding' ? '💍' : '📅',
              _category == item.key,
              () => setState(() => _category = item.key)),
      ];
    }
    final services = DecorationCatalog.services
        .where((s) => '${s.name} ${s.subtitle}'.toLowerCase().contains(_query));
    return [
      _heading('Choose the service type'),
      const Text('One price per booking. No wedding community required.'),
      TextField(
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search), hintText: 'Search services'),
          onChanged: (v) => setState(() => _query = v.toLowerCase().trim())),
      if (services.isEmpty) const Text('No matching services.'),
      for (final s in services)
        _card(s.name, s.subtitle, s.emoji, _categoryId == s.id,
            () => setState(() => _categoryId = s.id)),
    ];
  }

  Widget _choices(String title, Map<String, String> labels, String selected,
          ValueChanged<String> choose) =>
      Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            _heading(title),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final entry in labels.entries)
                ChoiceChip(
                    label: Text(entry.value),
                    selected: selected == entry.key,
                    onSelected: (_) => setState(() {
                          choose(entry.key);
                          _error = null;
                        })),
            ]),
          ]);

  Widget _field(String label, String initial, ValueChanged<String> set,
          {bool optional = false}) =>
      TextFormField(
        key: ValueKey(label),
        initialValue: initial,
        decoration: InputDecoration(labelText: label),
        maxLength: optional ? 3000 : 150,
        maxLines: optional ? 3 : 1,
        onChanged: set,
        validator: (v) =>
            !optional && (v ?? '').trim().isEmpty ? 'Required' : null,
      );

  List<Widget> _details() => [
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Text(_package ? (_wedding ? '💍' : '📅') : _service.emoji,
                style: const TextStyle(fontSize: 26)),
            title: Text(_package
                ? DecorationCatalog.categories[_category]!
                : _service.name),
            trailing: TextButton(
                onPressed: () => _go(0), child: const Text('Change'))),
        if (_package) ...[
          _choices(
              'Package level *',
              {for (final v in DecorationCatalog.levels) v: v},
              _level,
              (v) => _level = v),
          if (_wedding) ...[
            _choices(
                'Community (select one) *',
                {for (final v in DecorationCatalog.communities) v: v},
                _community,
                (v) => _community = v),
            if (_community == 'Others')
              _field('Specify other community *', _otherCommunity,
                  (v) => _otherCommunity = v),
          ] else ...[
            _choices('Function type (select one) *',
                DecorationCatalog.functions, _occasion, (v) => _occasion = v),
            if (_occasion == 'other')
              _field('Specify function type *', _otherOccasion,
                  (v) => _otherOccasion = v),
          ],
          _field('Package name *', _name, (v) => _name = v),
        ],
        _field('Description (optional)', _description, (v) => _description = v,
            optional: true),
        _heading(_package ? 'Package images' : 'Service photos *'),
        Text(_package
            ? 'The first photo is the cover. Add up to six photos.'
            : 'Add 3 sample photos for this service.'),
        _gallery(edit: true),
        if (!_package) ..._pricing(),
      ];

  Widget _gallery({bool edit = false}) =>
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (i, url) in _photos.indexed)
          SizedBox.square(
              dimension: 100,
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(resolveProfileImageUrl(url)!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              const Icon(Icons.broken_image_outlined)),
                      if (edit) ...[
                        Positioned(
                            top: 0,
                            right: 0,
                            child: IconButton.filledTonal(
                                tooltip: 'Remove photo ${i + 1}',
                                icon: const Icon(Icons.close),
                                onPressed: () =>
                                    setState(() => _photos.removeAt(i)))),
                        if (i > 0)
                          Positioned(
                              bottom: 0,
                              left: 0,
                              child: IconButton.filledTonal(
                                  tooltip: 'Use as cover',
                                  icon: const Icon(Icons.star_outline),
                                  onPressed: () => setState(() =>
                                      _photos.insert(0, _photos.removeAt(i))))),
                      ],
                    ],
                  ))),
        if (edit && _photos.length < (_package ? 6 : 3))
          OutlinedButton.icon(
              icon: const Icon(Icons.add_a_photo_outlined),
              onPressed: _upload,
              label: Text(_package && _photos.isEmpty
                  ? 'Upload cover photo'
                  : 'Add photo')),
      ]);

  Widget _dropdown(String label, String value, List<String> options,
          ValueChanged<String> choose) =>
      DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final v in options) DropdownMenuItem(value: v, child: Text(v))
        ],
        onChanged: (v) {
          if (v != null) setState(() => choose(v));
        },
      );

  List<Widget> _pricing() => [
        _heading(_package ? 'Price for $_level' : 'Price for this service'),
        if (_package)
          const Text(
              'Create separate packages for Basic, Standard and Premium.'),
        TextFormField(
          initialValue: _amount,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
              labelText: _package ? 'Package amount (₹) *' : 'Amount (₹) *'),
          onChanged: (v) => setState(() => _amount = v),
          validator: (_) => _price > 0 && _price <= DecorationPriceMath.maxPrice
              ? null
              : 'Enter ₹1 to ₹1,00,00,000',
        ),
        if (!_package)
          _dropdown(
              'Price unit', _unit, DecorationCatalog.units, (v) => _unit = v),
        SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Discount for customers'),
            value: _discount,
            onChanged: (v) => setState(() => _discount = v)),
        if (_discount)
          TextFormField(
            initialValue: _percent,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Discount % (1–90)'),
            onChanged: (v) => setState(() => _percent = v),
            validator: (_) => _discountPct >= 1 && _discountPct <= 90
                ? null
                : 'Enter 1 to 90%',
          ),
        _choices(
            'How GST shows for customers',
            {for (final v in DecorationCatalog.gstTreatments) v: _gstLabel(v)},
            _gst,
            (v) => _gst = v),
        if (_offer > 0) _priceSummary(),
      ];

  String _gstLabel(String v) => switch (v) {
        'Additional' => 'GST additional (as applicable)',
        'Not Applicable' => 'GST not applicable',
        _ => 'GST included in price',
      };

  Widget _priceSummary() => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: context.gx.card2, borderRadius: BorderRadius.circular(14)),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              if (_discount)
                Text('${_currency.format(_price)}  ·  $_discountPct% off'),
              Text(
                  _package
                      ? _currency.format(_offer)
                      : '${_currency.format(_offer)} · $_unit',
                  style: TextStyle(
                      color: businessAccent(context),
                      fontWeight: FontWeight.w900,
                      fontSize: 22)),
              Text(_gstLabel(_gst)),
            ]),
      );

  String get _packageSummary {
    final audience = _wedding
        ? (_community == 'Others' ? _otherCommunity.trim() : _community)
        : (_occasion == 'other'
            ? _otherOccasion.trim()
            : DecorationCatalog.functions[_occasion]);
    return '$_level · ${DecorationCatalog.categories[_category]} · $audience';
  }

  List<Widget> _preview() {
    return [
      if (_photos.isNotEmpty) _gallery(),
      _heading(_title),
      if (_package) Text(_packageSummary),
      if (_description.trim().isNotEmpty) Text(_description.trim()),
      _priceSummary(),
      if (_package) ...[
        for (final extra in [false, true])
          if (_items.any((i) => i['extra'] == extra)) ...[
            _heading(extra ? 'Optional extras' : 'Included in package'),
            for (final item in _items.where((i) => i['extra'] == extra))
              DecorationComponentSummary(item: item),
          ],
      ],
    ];
  }

  List<Widget> _success() => [
        Icon(Icons.check_circle_rounded,
            size: 66, color: businessAccent(context)),
        Text(_package ? 'Package published' : 'Service live',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall),
        _heading(_title),
        _priceSummary(),
        if (!_package) Text('Setup: $_setup · Transport: $_transport'),
      ];
}
