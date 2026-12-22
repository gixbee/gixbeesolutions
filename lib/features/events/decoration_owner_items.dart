import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/widgets/business_workspace.dart';
import '../../theme.dart';
import 'decoration_catalog.dart';
import 'decoration_price_math.dart';

typedef DecorationComponent = Map<String, dynamic>;

class DecorationOwnerItems extends StatefulWidget {
  const DecorationOwnerItems(
      {super.key,
      required this.modules,
      required this.items,
      required this.onChanged});
  final List<DecorationModule> modules;
  final List<DecorationComponent> items;
  final ValueChanged<List<DecorationComponent>> onChanged;

  @override
  State<DecorationOwnerItems> createState() => _DecorationOwnerItemsState();
}

class _DecorationOwnerItemsState extends State<DecorationOwnerItems> {
  String _query = '';
  bool _extras = false;

  Future<void> _edit({String? category, String? name, int? index}) async {
    final original = index == null ? null : widget.items[index];
    final result = await showModalBottomSheet<DecorationComponent>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ItemEditor(
        groups: widget.modules.map((m) => m.name).toList(),
        initial: original ??
            {
              'category': category ?? widget.modules.first.name,
              'extra': _extras,
              'name': name ?? ''
            },
        editing: original != null,
      ),
    );
    if (!mounted || result == null) return;
    final changed = List.of(widget.items);
    if (index == null) {
      changed.add(result);
    } else {
      changed[index] = result;
    }
    setState(() => _extras = result['extra'] == true);
    widget.onChanged(changed);
  }

  String _itemCount(DecorationModule module) {
    final picked =
        widget.items.where((item) => item['category'] == module.name);
    if (picked.isEmpty) return '${module.items.length} catalogue items';
    final extras = picked.where((item) => item['extra'] == true).length;
    return '${picked.length - extras} included · $extras extra';
  }

  @override
  Widget build(BuildContext context) {
    final modules = widget.modules.where((m) =>
        m.name.toLowerCase().contains(_query) ||
        m.items.any((i) => i.toLowerCase().contains(_query)));
    final extras = widget.items.where((i) => i['extra'] == true).length;
    final selected = widget.items.indexed.where((row) {
      final item = row.$2;
      return item['extra'] == _extras &&
          '${item['name']} ${item['category']}'.toLowerCase().contains(_query);
    });
    final groups = <String, List<DecorationModule>>{};
    for (final module in modules) {
      (groups[module.scope] ??= []).add(module);
    }
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Wrap(spacing: 8, children: [
            ChoiceChip(
                label: Text(
                    'Include in Package (${widget.items.length - extras})'),
                selected: !_extras,
                onSelected: (_) => setState(() => _extras = false)),
            ChoiceChip(
                label: Text('Extra Add-ons ($extras)'),
                selected: _extras,
                onSelected: (_) => setState(() => _extras = true)),
          ]),
          Text(_extras
              ? 'Optional extras are priced separately from the package.'
              : 'These items are covered by your package price.'),
          OutlinedButton.icon(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add Custom Item')),
          TextField(
              decoration: const InputDecoration(
                  hintText: 'Search categories or items',
                  prefixIcon: Icon(Icons.search)),
              onChanged: (v) =>
                  setState(() => _query = v.toLowerCase().trim())),
          for (final (index, item) in selected)
            DecorationComponentSummary(
              item: item,
              onEdit: () => _edit(index: index),
              onDelete: () =>
                  widget.onChanged(List.of(widget.items)..removeAt(index)),
            ),
          if (groups.isEmpty && selected.isEmpty)
            const Text('No matching items. Try a custom item.'),
          for (final group in groups.entries) ...[
            Text(
                switch (group.key) {
                  'community' => 'Community-specific categories',
                  'function' => 'Stage and themed categories',
                  _ => 'Shared decoration categories',
                },
                style: Theme.of(context).textTheme.titleMedium),
            for (final m in group.value)
              Card(
                key: ValueKey((m.id, _query)),
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  initiallyExpanded: _query.isNotEmpty,
                  leading: Text(m.emoji, style: const TextStyle(fontSize: 22)),
                  title: Text(m.name,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(_itemCount(m)),
                  children: [
                    for (final name in m.items)
                      if (m.name.toLowerCase().contains(_query) ||
                          name.toLowerCase().contains(_query))
                        _item(m, name),
                  ],
                ),
              ),
          ],
        ]);
  }

  Widget _item(DecorationModule group, String name) {
    final selected = widget.items
        .indexWhere((i) => i['category'] == group.name && i['name'] == name);
    return ListTile(
      title: Text(name),
      subtitle: selected < 0
          ? null
          : Text(widget.items[selected]['extra'] == true
              ? 'Extra add-on · Edit'
              : 'Included · Edit'),
      trailing: Icon(
          selected >= 0 ? Icons.check_circle : Icons.add_circle_outline,
          color: businessAccent(context)),
      onTap: () => _edit(
          name: name,
          category: group.name,
          index: selected >= 0 ? selected : null),
    );
  }
}

class DecorationComponentSummary extends StatelessWidget {
  const DecorationComponentSummary(
      {super.key, required this.item, this.onEdit, this.onDelete});
  final DecorationComponent item;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final extra = item['extra'] == true;
    final details = [
      item['category'],
      '${item['quantity']} × ${item['unit']}',
      extra ? 'Extra ₹${item['extraPrice']}' : 'Included',
      item['placement'],
      item['description'],
    ].whereType<String>().where((e) => e.isNotEmpty);
    return Container(
      decoration: BoxDecoration(
          color: context.gx.card2, borderRadius: BorderRadius.circular(16)),
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(item['name'], style: const TextStyle(fontWeight: FontWeight.w800)),
        Text(details.join(' · ')),
        if (onEdit != null)
          Wrap(children: [
            TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit')),
            TextButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove')),
          ]),
      ]),
    );
  }
}

class _ItemEditor extends StatefulWidget {
  const _ItemEditor(
      {required this.groups, required this.initial, required this.editing});
  final List<String> groups;
  final DecorationComponent initial;
  final bool editing;

  @override
  State<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends State<_ItemEditor> {
  final _form = GlobalKey<FormState>();
  late final DecorationComponent _draft = {
    'quantity': 1,
    'placement': '',
    'unit': DecorationCatalog.units.first,
    'description': '',
    'extra': false,
    'extraPrice': 0,
    ...widget.initial,
  };

  void _save() {
    if (!_form.currentState!.validate()) return;
    if (_draft['extra'] != true) _draft['extraPrice'] = 0;
    Navigator.pop(context, _draft);
  }

  Widget _text(String key, String label,
          {bool required = false, bool notes = false}) =>
      TextFormField(
        key: ValueKey(key),
        initialValue: _draft[key],
        maxLength: notes ? 3000 : 150,
        maxLines: notes ? 3 : 1,
        decoration: InputDecoration(labelText: label),
        onChanged: (v) => _draft[key] = v.trim(),
        validator: (v) =>
            required && (v ?? '').trim().isEmpty ? 'Enter an item name' : null,
      );

  Widget _number(String key, String label, int max) => TextFormField(
        key: ValueKey(key),
        initialValue: _draft[key] == 0 ? '' : _draft[key].toString(),
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label),
        onChanged: (v) => _draft[key] = int.tryParse(v) ?? 0,
        validator: (v) {
          final value = int.tryParse(v ?? '') ?? 0;
          return value >= 1 && value <= max ? null : 'Enter 1 to $max';
        },
      );

  Widget _select(String key, String label, List<String> choices) =>
      DropdownButtonFormField<String>(
        initialValue: _draft[key],
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final v in choices)
            DropdownMenuItem(
                value: v,
                child: Text(v, maxLines: 2, overflow: TextOverflow.ellipsis))
        ],
        onChanged: (v) {
          if (v != null) _draft[key] = v;
        },
      );

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Form(
            key: _form,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text('Configure item',
                            style: Theme.of(context).textTheme.titleLarge)),
                    CloseButton(onPressed: () => Navigator.pop(context)),
                  ]),
                  _text('name', 'Item name *', required: true),
                  _select('category', 'Category', widget.groups),
                  _text('placement', 'Location / placement'),
                  _number('quantity', 'Quantity', 100000),
                  _select('unit', 'Pricing unit', DecorationCatalog.units),
                  Wrap(spacing: 8, children: [
                    for (final extra in [false, true])
                      ChoiceChip(
                        label: Text(
                            extra ? 'Extra add-on' : 'Included in package'),
                        selected: _draft['extra'] == extra,
                        onSelected: (_) =>
                            setState(() => _draft['extra'] = extra),
                      )
                  ]),
                  if (_draft['extra'] == true)
                    _number('extraPrice', 'Extra price (₹) *',
                        DecorationPriceMath.maxPrice),
                  _text('description', 'Additional instructions (optional)',
                      notes: true),
                  FilledButton(
                      onPressed: _save,
                      child: Text(widget.editing ? 'Save item' : 'Add item')),
                ]),
          ),
        ),
      );
}
