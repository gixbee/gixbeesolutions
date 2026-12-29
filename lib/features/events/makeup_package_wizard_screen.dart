import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../repositories/events_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import 'makeup_package_catalog.dart';
import 'makeup_package_draft.dart';
import 'makeup_package_price.dart';

class MakeupPackageWizardScreen extends StatefulWidget {
  const MakeupPackageWizardScreen({
    super.key,
    required this.business,
    required this.onSave,
    this.canActivate,
    this.initial,
    this.items = const [],
  });

  final Business business;
  final Map<String, dynamic>? initial;
  final List<Map<String, dynamic>> items;
  final Future<void> Function(Map<String, dynamic>) onSave;
  final Future<bool> Function()? canActivate;

  @override
  State<MakeupPackageWizardScreen> createState() =>
      _MakeupPackageWizardScreenState();
}

class _MakeupPackageWizardScreenState extends State<MakeupPackageWizardScreen> {
  final _form = GlobalKey<FormState>();
  late final _draft =
      MakeupPackageDraft(initial: widget.initial, items: widget.items);
  late int _step = _draft.category.isEmpty ? 0 : 1;
  bool _busy = false, _published = false;
  String? _error;

  static const _genders = {'female': 'Female', 'male': 'Male'};
  static const _actions = [
    'Next',
    'Next: Extra add-ons',
    'Next: Package Price',
    'Preview',
    'Publish Package'
  ];

  String get _title => switch (_step) {
        0 || 1 => widget.initial == null ? 'Create Package' : 'Edit Package',
        2 => 'Extra add-ons',
        3 => 'Package Price',
        _ => 'Preview',
      };

  void _go(int step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _step = step;
    });
  }

  void _back() {
    if (_busy) return;
    if (_published || _step == 0) {
      Navigator.pop(context, _published);
    } else {
      _go(_step - 1);
    }
  }

  String? _validationError() {
    final level = _draft.current;
    if (_step == 0 && _draft.category.isEmpty) {
      return 'Select a package category.';
    }
    if (_step == 1) {
      if (_draft.gender.isEmpty) return 'Select a gender.';
      if (_draft.wedding && _draft.events.isEmpty) {
        return 'Select at least one event.';
      }
      if (level == null) return 'Select one Package Level.';
      if (level.name.trim().length < 2) {
        return 'Enter a package name (at least 2 characters).';
      }
      if (level.included.isEmpty && level.custom.isEmpty) {
        return 'Select at least one service.';
      }
    }
    if (_step == 2 &&
        level!.extras.any(
            (row) => MakeupPrice.validateAmount('${row['price']}') != null)) {
      return 'Enter one price for each extra add-on.';
    }
    return null;
  }

  void _next() {
    final error = _validationError();
    if (!_form.currentState!.validate() || error != null) {
      setState(() => _error = error);
      return;
    }
    if (_step == 4) {
      _save(active: true);
    } else {
      _go(_step + 1);
    }
  }

  Future<void> _save({required bool active}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final check = widget.canActivate;
      if (active && check != null && !await check()) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (!mounted) return;
      await widget.onSave(_draft.toEntry(active: active));
      if (!mounted) return;
      if (!active) {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        _published = true;
        _busy = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = eventError(error);
          _busy = false;
        });
      }
    }
  }

  Future<void> _selectGender(String next) async {
    if (next == _draft.gender) return;
    if (_draft.hasSelections) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Change gender?'),
          content: const Text(
              'Switching gender will reset selected events and services. Continue?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Continue')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() => _draft.changeGender(next));
  }

  Future<void> _addCustom(
      BuildContext context, String group, bool extra) async {
    final form = GlobalKey<FormState>();
    String label = '';
    int? amount;
    final added = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(extra ? 'Custom add-on' : 'Custom service'),
        content: Form(
            key: form,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                decoration: InputDecoration(
                    labelText: extra ? 'Add-on name' : 'Service name'),
                maxLength: 150,
                validator: (value) => (value?.trim().length ?? 0) < 2
                    ? 'Enter at least 2 characters.'
                    : null,
                onChanged: (value) => label = value,
              ),
              if (extra) _extraPrice(0, (value) => amount = value),
            ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(context, true);
              },
              child: const Text('Add')),
        ],
      ),
    );
    if (!mounted || added != true) return;
    setState(() => _draft.current!.add(group, label, amount: amount));
  }

  Widget _extraPrice(int amount, ValueChanged<int> onChanged) => TextFormField(
        initialValue: amount > 0 ? '$amount' : '',
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(8)
        ],
        decoration: const InputDecoration(labelText: 'Extra price (₹) *'),
        validator: MakeupPrice.validateAmount,
        onChanged: (value) => onChanged(int.tryParse(value) ?? 0),
      );

  @override
  Widget build(BuildContext context) => BusinessWorkspace(builder: _screen);

  Widget _screen(BuildContext context) {
    final title = Theme.of(context).textTheme.titleLarge;
    return PopScope<bool>(
      canPop: _step == 0 && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _busy ? () {} : _back),
          title: Text(_published ? 'Packages' : _title),
          bottom: _published
              ? null
              : PreferredSize(
                  preferredSize: const Size.fromHeight(4),
                  child: LinearProgressIndicator(value: (_step + 1) / 5),
                ),
        ),
        body: SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              key: ValueKey((_step, _published)),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.all(14),
              child: _published
                  ? Center(
                      child: Column(children: [
                      const SizedBox(height: 36),
                      Icon(Icons.check_circle_rounded,
                          color: businessAccent(context), size: 76),
                      const SizedBox(height: 16),
                      Text(
                          widget.initial == null
                              ? 'Package created!'
                              : 'Package updated!',
                          style: title),
                      const Text('Your makeup package is published.'),
                    ]))
                  : Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('Step ${_step + 1} of 5',
                              style: TextStyle(
                                  color: businessAccent(context),
                                  fontWeight: FontWeight.bold)),
                          const SizedBox(height: 10),
                          ...switch (_step) {
                            0 => _categories(context),
                            1 => _details(context),
                            2 => _extras(context),
                            3 => _pricing(context),
                            _ => _preview(context),
                          },
                        ],
                      )),
            )),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error))),
                if (_published)
                  FilledButton(
                      onPressed: _back, child: const Text('View packages'))
                else ...[
                  FilledButton(
                      onPressed: _busy ? null : _next,
                      child: _busy
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_actions[_step])),
                  if (_step == 4)
                    TextButton(
                        onPressed: _busy ? null : () => _save(active: false),
                        child: const Text('Save as Draft')),
                ],
              ]),
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String title, List<Widget> children) =>
      Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                ...children,
              ],
            )),
      );

  List<Widget> _categories(BuildContext context) => [
        Text('Choose package category',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        for (final cat in MakeupPackageCatalog.categories.entries)
          Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                leading: Icon(cat.key == 'wedding_related'
                    ? Icons.diamond_outlined
                    : Icons.content_cut_rounded),
                selected: cat.key == _draft.category,
                selectedTileColor:
                    Theme.of(context).colorScheme.primaryContainer,
                title: Text(cat.value,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(cat.key == 'wedding_related'
                    ? 'Bride / groom · wedding, engagement, reception'
                    : 'Hair, skin, beard, waxing and salon packages'),
                trailing: Icon(cat.key == _draft.category
                    ? Icons.check_circle
                    : Icons.radio_button_unchecked),
                onTap: () => setState(() => _draft.changeCategory(cat.key)),
              )),
      ];

  Widget _chips(Map<String, String> choices, Set<String> selected) =>
      Wrap(spacing: 8, children: [
        for (final choice in choices.entries)
          FilterChip(
            label: Text(choice.value),
            selected: selected.contains(choice.key),
            onSelected: (enabled) => setState(() {
              if (enabled) {
                selected.add(choice.key);
              } else {
                selected.remove(choice.key);
              }
            }),
          ),
      ]);

  List<Widget> _details(BuildContext context) {
    final level = _draft.current;
    return [
      _section(context, MakeupPackageCatalog.categories[_draft.category]!, [
        Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edit category'),
              onPressed: () => _go(0),
            )),
      ]),
      _section(context, 'Gender', [
        Wrap(spacing: 8, children: [
          for (final choice in _genders.entries)
            ChoiceChip(
                label: Text(choice.value),
                selected: choice.key == _draft.gender,
                onSelected: (_) => _selectGender(choice.key)),
        ]),
      ]),
      if (_draft.wedding && _draft.gender.isNotEmpty)
        _section(context, 'Events covered', [
          _chips(MakeupPackageCatalog.events[_draft.gender]!, _draft.events),
        ]),
      _section(context, 'Package Level', [
        Wrap(spacing: 8, children: [
          for (final choice in MakeupPackageCatalog.levels)
            ChoiceChip(
                label: Text(choice),
                selected: choice == _draft.level,
                onSelected: (_) => setState(() => _draft.changeLevel(choice))),
        ]),
      ]),
      if (level != null) ...[
        TextFormField(
          key: ValueKey(level),
          initialValue: level.name,
          maxLength: 150,
          decoration: const InputDecoration(labelText: 'Package name'),
          onChanged: (value) => level.name = value,
        ),
        ..._groups(context, extra: false),
      ] else
        Text(_draft.gender.isEmpty
            ? 'Select a gender to load package presets and services.'
            : 'Select one Package Level to choose services.'),
    ];
  }

  List<Widget> _extras(BuildContext context) => [
        Text(
            'Optional extras for ${_draft.level}. Set one price for each extra. These charges are separate from the package price.'),
        const SizedBox(height: 12),
        ..._groups(context, extra: true),
        _section(context, 'Extra charges',
            [_chips(MakeupPackageCatalog.flags, _draft.current!.flags)]),
      ];

  List<Widget> _groups(BuildContext context, {required bool extra}) {
    final level = _draft.current!;
    final groups = MakeupPackageCatalog.visibleServices(
        _draft.category, _draft.gender,
        extras: extra);
    return groups.entries.map((group) {
      final key = group.key;
      final services = group.value
          .where((service) => !extra || !level.included.contains(service.id));
      final added = (extra ? level.extras : level.custom)
          .where((item) => item['categoryId'] == key);
      final count = added.length +
          (extra
              ? 0
              : services.where((s) => level.included.contains(s.id)).length);
      return Card(
        key: ValueKey((level, key, extra)),
        margin: const EdgeInsets.only(bottom: 12),
        child: ExpansionTile(
          shape: const Border(),
          maintainState: true,
          initiallyExpanded: extra || key == groups.keys.first,
          title: Text(MakeupPackageCatalog.groups[key]!,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('$count selected'),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          children: [
            for (final service in services)
              _service(level, key, service, extra: extra),
            for (final row in added)
              if (!extra || row['serviceId'] == '')
                Column(key: ValueKey(row['id']), children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(row['label']),
                    trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: 'Remove',
                        onPressed: () => setState(() =>
                            (extra ? level.extras : level.custom).remove(row))),
                  ),
                  if (extra)
                    _extraPrice(row['price'], (value) => row['price'] = value),
                ]),
            if (key != 'priced_extras')
              TextButton.icon(
                onPressed: () => _addCustom(context, key, extra),
                icon: const Icon(Icons.add),
                label: Text(extra ? 'Add custom add-on' : 'Add custom service'),
              ),
          ],
        ),
      );
    }).toList();
  }

  Widget _service(
      MakeupPackageLevel level, String group, MakeupPackageService service,
      {required bool extra}) {
    final row = extra ? level.extraFor(service.id) : null;
    return Column(key: ValueKey(service.id), children: [
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(service.label),
        value: extra ? row != null : level.included.contains(service.id),
        onChanged: (value) => setState(() {
          if (!extra) {
            level.include(service.id, value == true);
          } else if (row != null) {
            level.extras.remove(row);
          } else {
            level.add(group, service.label,
                serviceId: service.id, amount: _draft.rate(service));
          }
        }),
      ),
      if (row != null)
        _extraPrice(row['price'], (value) => row['price'] = value),
    ]);
  }

  List<Widget> _pricing(BuildContext context) => [
        _section(context, '${_draft.level} package', [
          const Text(
              'Add a separate package card for each level (Basic, Standard, Premium).'),
          const SizedBox(height: 16),
          MakeupPriceFields(
              price: _draft.current!.price,
              amountLabel: '${_draft.level} package amount (₹) *'),
        ]),
      ];

  List<Widget> _preview(BuildContext context) {
    final level = _draft.current!;
    final events = MakeupPackageCatalog.events[_draft.gender]!;
    return [
      Text('Customer preview', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      _section(context, level.name.trim(), [
        Text(widget.business.name),
        const SizedBox(height: 8),
        Text(
            '${MakeupPackageCatalog.categories[_draft.category]} · ${_genders[_draft.gender]} · ${_draft.level}'),
        if (_draft.wedding)
          Text(_draft.events.map((id) => events[id]).join(', ')),
        const Divider(),
        MakeupPriceSummary(price: level.price),
      ]),
      _section(
          context,
          'Included in package (${level.included.length + level.custom.length})',
          [
            for (final group in _draft.includedGroups.entries) ...[
              Text(MakeupPackageCatalog.groups[group.key]!,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: businessAccent(context))),
              for (final label in group.value) Text('• $label'),
              const SizedBox(height: 8),
            ],
          ]),
      _section(context, 'Optional add-ons (${level.extras.length})', [
        if (level.extras.isEmpty) const Text('No extra add-ons.'),
        for (final row in level.extras)
          Text('• ${row['label']} — ${makeupMoney(row['price'])}'),
        if (level.flags.isNotEmpty) const Divider(),
        for (final flag in level.flags)
          Text(MakeupPackageCatalog.flags[flag] ?? flag),
      ]),
    ];
  }
}
